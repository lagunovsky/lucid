import AppKit
import Foundation
import Combine
import IOKit.pwr_mgt
import os.log

@MainActor
class SleepManager: ObservableObject {
    static let shared = SleepManager()

    private let logger = Logger(subsystem: "com.lagunovsky.lucid", category: "SleepManager")
    private let helperClient = HelperClient.shared
    private let powerMonitor = PowerMonitor.shared
    private let displayMonitor = DisplayMonitor.shared
    private let lidMonitor = LidMonitor.shared
    private let appState = AppState.shared

    private var cancellables = Set<AnyCancellable>()
    private var durationTimer: Timer?
    private var policyTimer: Timer?
    private var workspaceObservers: [NSObjectProtocol] = []
    private var thermalObserver: NSObjectProtocol?

    /// Whether the display is currently supposed to be asleep, as decided by `reconcileDisplaySleep()`.
    private var displayShouldSleep = false

    /// "Prevent sleep at launch" is waiting for the helper connection to come up.
    private var pendingLaunchActivation = false

    private var lidOpenedAt: Date?

    // Overheat protection. Times are system uptime, which a clock change doesn't move.
    // A load spike heats the Mac up until the fans catch up, so only sustained heat counts,
    // and a short dip while macOS throttles doesn't restart the count.
    private var seriousSince: TimeInterval?
    private var criticalSince: TimeInterval?
    private var coolingSince: TimeInterval?
    private let seriousLimit: TimeInterval = 10 * 60
    private let criticalLimit: TimeInterval = 2 * 60
    private let cooldownPeriod: TimeInterval = 2 * 60

    /// Reused for every wake, as IOPMAssertionDeclareUserActivity allows.
    private var userActivityAssertion: IOPMAssertionID = 0

    private init() {
        setupBindings()
        setupMonitorCallbacks()
        setupWakeObserver()
        setupThermalObserver()
        startPolicyTimer()
    }

    deinit {
        policyTimer?.invalidate()
        durationTimer?.invalidate()
        for observer in workspaceObservers {
            NSWorkspace.shared.notificationCenter.removeObserver(observer)
        }
        if let thermalObserver {
            NotificationCenter.default.removeObserver(thermalObserver)
        }
    }

    private func setupBindings() {
        powerMonitor.$batteryLevel
            .sink { [weak self] value in self?.appState.batteryLevel = value }
            .store(in: &cancellables)

        powerMonitor.$isOnACPower
            .sink { [weak self] value in self?.appState.isOnACPower = value }
            .store(in: &cancellables)

        powerMonitor.$isCharging
            .sink { [weak self] value in self?.appState.isCharging = value }
            .store(in: &cancellables)

        displayMonitor.$hasExternalDisplay
            .sink { [weak self] value in
                self?.appState.hasExternalDisplay = value
                self?.reconcileDisplaySleep()
            }
            .store(in: &cancellables)

        lidMonitor.$isLidClosed
            .sink { [weak self] value in
                guard let self else { return }
                if self.appState.isLidClosed && !value {
                    self.lidOpenedAt = Date()
                }
                self.appState.isLidClosed = value
                self.reconcileDisplaySleep()
                self.evaluateSleepPolicy()
            }
            .store(in: &cancellables)

        helperClient.$isConnected
            .sink { [weak self] connected in
                guard let self else { return }
                self.appState.isHelperConnected = connected
                guard connected else { return }
                if self.pendingLaunchActivation {
                    self.pendingLaunchActivation = false
                    if !self.appState.isActive {
                        self.activateSleepPrevention()
                    }
                } else if self.appState.isActive {
                    // The helper restores sleep whenever it loses its client or restarts,
                    // so an activation the app still holds has to be sent again.
                    self.reapplySleepPrevention()
                }
            }
            .store(in: &cancellables)

        // Uninstalled or switched off in System Settings: launchd stopped the helper,
        // which restored sleep on its way out.
        helperClient.$helperState
            .sink { [weak self] state in
                guard let self, state != .ready, self.appState.isActive else { return }
                self.markInactive()
            }
            .store(in: &cancellables)
    }

    private func setupMonitorCallbacks() {
        powerMonitor.onPowerSourceChanged = { [weak self] isOnACPower in
            Task { @MainActor in
                if isOnACPower {
                    self?.handlePowerConnected()
                } else {
                    self?.handlePowerDisconnected()
                }
            }
        }
    }

    private func setupWakeObserver() {
        let center = NSWorkspace.shared.notificationCenter
        workspaceObservers.append(center.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.handleSystemWake()
            }
        })
        // Input from a Bluetooth keyboard or mouse can light the screen up under a closed lid.
        workspaceObservers.append(center.addObserver(
            forName: NSWorkspace.screensDidWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.handleScreensWake()
            }
        })
        workspaceObservers.append(center.addObserver(
            forName: NSWorkspace.screensDidSleepNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.handleScreensSleep()
            }
        })
    }

    /// macOS reports how hard it is struggling with heat, the same way on every Mac model.
    private func setupThermalObserver() {
        thermalObserver = NotificationCenter.default.addObserver(
            forName: ProcessInfo.thermalStateDidChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.evaluateSleepPolicy()
            }
        }
    }

    /// The display is on again after a wake, so the previous decision no longer holds.
    /// Re-read every monitor and decide from scratch — the lid may have stayed closed the whole time.
    private func handleSystemWake() {
        displayShouldSleep = false
        lidMonitor.update()
        powerMonitor.update()
        displayMonitor.update()
        reconcileDisplaySleep()
    }

    private func handleScreensWake() {
        displayShouldSleep = false
        reconcileDisplaySleep()
    }

    /// Plugging in the charger wakes the screen under a closed lid for the chime, and powerd turns
    /// it off once that wake ends, even if the lid has been opened in the meantime.
    private func handleScreensSleep() {
        guard appState.isActive, !appState.isLidClosed,
              let openedAt = lidOpenedAt, Date().timeIntervalSince(openedAt) < 5 else { return }
        lidOpenedAt = nil
        wakeDisplay()
    }

    private func wakeDisplay() {
        let result = IOPMAssertionDeclareUserActivity(
            "Lucid: lid opened" as CFString,
            kIOPMUserActiveLocal,
            &userActivityAssertion
        )
        if result == kIOReturnSuccess {
            logger.notice("Display went to sleep right after the lid opened, woke it")
        } else {
            logger.error("Failed to wake display: \(result)")
        }
    }

    private func startPolicyTimer() {
        policyTimer = Timer.scheduledTimer(withTimeInterval: 30.0, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.evaluateSleepPolicy()
                self?.checkDurationExpiry()
            }
        }
    }

    // MARK: - Public Methods

    func activateSleepPrevention() {
        Task {
            let success = await helperClient.setSleepPrevention(enabled: true)
            if success {
                appState.isActive = true
                setDurationTimer()
                reconcileDisplaySleep()
                logger.notice("Sleep prevention activated")
            } else {
                logger.error("Failed to activate sleep prevention")
                // The switch flips itself on click; make observers redraw from the unchanged state.
                appState.objectWillChange.send()
            }
        }
    }

    /// `sleepIfLidClosed`: for automatic stops (timer, battery, heat, charger unplugged). macOS
    /// decides on clamshell sleep only when the lid closes, so turning prevention off under an
    /// already closed lid would leave the Mac running.
    func deactivateSleepPrevention(sleepIfLidClosed: Bool = false) {
        Task {
            let success = await helperClient.setSleepPrevention(enabled: false)
            if success {
                markInactive()
                logger.notice("Sleep prevention deactivated")
                if sleepIfLidClosed && isRunningHeadless {
                    await sleepSystemOnceAllowed()
                }
            } else {
                logger.error("Failed to deactivate sleep prevention")
                appState.objectWillChange.send()
            }
        }
    }

    /// The lid is closed and no external display keeps the Mac in clamshell mode.
    private var isRunningHeadless: Bool {
        appState.isLidClosed && !appState.hasExternalDisplay
    }

    private func sleepSystemOnceAllowed() async {
        // powerd hands the cleared setting to the kernel asynchronously, and until then the
        // kernel refuses to sleep, and slower still on a Mac that is throttling for heat.
        for _ in 0..<20 where Self.isSleepDisabledInKernel() {
            try? await Task.sleep(nanoseconds: 250_000_000)
        }
        guard !appState.isActive, isRunningHeadless else { return }

        let powerManagement = IOPMFindPowerManagement(kIOMainPortDefault)
        defer { IOServiceClose(powerManagement) }
        let result = IOPMSleepSystem(powerManagement)
        if result == kIOReturnSuccess {
            logger.notice("Lid is closed, putting the Mac to sleep")
        } else {
            logger.error("Failed to put the Mac to sleep: \(result)")
        }
    }

    private static func isSleepDisabledInKernel() -> Bool {
        let rootDomain = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPMrootDomain"))
        guard rootDomain != IO_OBJECT_NULL else { return false }
        defer { IOObjectRelease(rootDomain) }
        let value = IORegistryEntryCreateCFProperty(rootDomain, "SleepDisabled" as CFString, kCFAllocatorDefault, 0)?
            .takeRetainedValue()
        return value as? Bool ?? false
    }

    private func reapplySleepPrevention() {
        Task {
            if await helperClient.setSleepPrevention(enabled: true) {
                logger.notice("Sleep prevention re-applied after helper reconnect")
                // Turned off while the request was in flight
                if !appState.isActive {
                    _ = await helperClient.setSleepPrevention(enabled: false)
                }
            } else {
                logger.error("Failed to re-apply sleep prevention, marking inactive")
                markInactive()
            }
        }
    }

    private func markInactive() {
        appState.isActive = false
        appState.activationEndTime = nil
        durationTimer?.invalidate()
        durationTimer = nil
        reconcileDisplaySleep()
    }

    func toggleSleepPrevention() {
        if appState.isActive {
            deactivateSleepPrevention()
        } else {
            activateSleepPrevention()
        }
    }

    func setDuration(_ duration: Duration) {
        appState.selectedDuration = duration
        if appState.isActive {
            setDurationTimer()
        }
    }

    // MARK: - Private Methods

    /// Single place that decides whether the display should be off, derived from current state
    /// rather than from the event that happened to arrive. Called on every input change, so a
    /// lost or duplicated event cannot leave the display in the wrong state.
    private func reconcileDisplaySleep() {
        let shouldSleep = appState.isActive && isRunningHeadless

        guard shouldSleep != displayShouldSleep else { return }
        displayShouldSleep = shouldSleep

        guard shouldSleep else { return }

        Task {
            let success = await helperClient.sleepDisplayNow()
            if success {
                logger.notice("Display put to sleep (lid closed, no external display)")
            } else {
                logger.error("Failed to put display to sleep")
                // Let the next state change try again
                displayShouldSleep = false
            }
        }
    }

    private func setDurationTimer() {
        durationTimer?.invalidate()
        durationTimer = nil

        if let seconds = appState.selectedDuration.seconds {
            appState.activationEndTime = Date().addingTimeInterval(seconds)
            durationTimer = Timer.scheduledTimer(withTimeInterval: seconds, repeats: false) { [weak self] _ in
                Task { @MainActor in
                    self?.deactivateSleepPrevention(sleepIfLidClosed: true)
                }
            }
        } else {
            appState.activationEndTime = nil
        }
    }

    private func checkDurationExpiry() {
        guard appState.isActive,
              let endTime = appState.activationEndTime,
              Date() >= endTime else {
            return
        }

        deactivateSleepPrevention(sleepIfLidClosed: true)
    }

    /// With an external display someone is working at the Mac and macOS keeps it awake in
    /// clamshell mode anyway, so only a Mac running headless with the lid shut is watched.
    private func updateOverheatTracking() {
        guard appState.isActive, isRunningHeadless else {
            seriousSince = nil
            criticalSince = nil
            coolingSince = nil
            return
        }

        let now = ProcessInfo.processInfo.systemUptime
        let state = ProcessInfo.processInfo.thermalState
        if state == .serious || state == .critical {
            coolingSince = nil
            if seriousSince == nil {
                seriousSince = now
                logger.notice("Running hot with the lid closed (thermal state \(state.rawValue))")
            }
        } else if seriousSince != nil {
            let coolingStart = coolingSince ?? now
            coolingSince = coolingStart
            if now - coolingStart >= cooldownPeriod {
                seriousSince = nil
                coolingSince = nil
                logger.notice("Cooled down with the lid closed")
            }
        }
        criticalSince = state == .critical ? (criticalSince ?? now) : nil
    }

    private var isOverheating: Bool {
        let now = ProcessInfo.processInfo.systemUptime
        if let seriousSince, now - seriousSince >= seriousLimit { return true }
        if let criticalSince, now - criticalSince >= criticalLimit { return true }
        return false
    }

    private func evaluateSleepPolicy() {
        updateOverheatTracking()
        guard appState.isActive else { return }

        let battery = appState.batteryLevel
        let critical = appState.criticalThreshold
        let low = appState.lowThreshold
        let isCharging = appState.isCharging
        let isOnAC = appState.isOnACPower

        // Priority 1: Critical threshold - allow sleep even when charging
        if battery <= critical {
            logger.warning("Battery critical (\(battery)%), deactivating sleep prevention")
            deactivateSleepPrevention(sleepIfLidClosed: true)
            return
        }

        // Priority 2: Low threshold - allow sleep if not on AC power
        if !isOnAC && !isCharging && battery <= low {
            logger.warning("Battery low (\(battery)%) and not charging, deactivating sleep prevention")
            deactivateSleepPrevention(sleepIfLidClosed: true)
            return
        }

        // Priority 3: sustained overheating with the lid closed
        if appState.overheatProtection && isOverheating {
            logger.warning("Overheating with the lid closed, deactivating sleep prevention")
            deactivateSleepPrevention(sleepIfLidClosed: true)
        }
    }

    private func handlePowerConnected() {
        guard appState.activateOnPowerConnect else { return }

        if !appState.isActive {
            activateSleepPrevention()
        }
    }

    private func handlePowerDisconnected() {
        guard appState.deactivateOnDisconnect else { return }

        if appState.isActive {
            deactivateSleepPrevention(sleepIfLidClosed: true)
        }
    }

    // MARK: - Lifecycle

    /// The app always starts inactive: the helper keeps prevention only for connected clients,
    /// so there is no earlier activation to pick up.
    func applicationDidFinishLaunching() {
        guard appState.activateAtLaunch else { return }
        if helperClient.isConnected {
            activateSleepPrevention()
        } else {
            // Activate once the connection is up; it is still being established at launch.
            pendingLaunchActivation = true
        }
    }

    func applicationWillTerminate() {
        helperClient.setSleepPreventionSync(enabled: false)
    }
}
