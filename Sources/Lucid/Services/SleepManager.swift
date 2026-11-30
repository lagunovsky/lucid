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

    /// Whether the display is currently supposed to be asleep, as decided by `reconcileDisplaySleep()`.
    private var displayShouldSleep = false

    /// "Prevent sleep at launch" is waiting for the helper connection to come up.
    private var pendingLaunchActivation = false

    private var lidOpenedAt: Date?

    /// Reused for every wake, as IOPMAssertionDeclareUserActivity allows.
    private var userActivityAssertion: IOPMAssertionID = 0

    private init() {
        setupBindings()
        setupMonitorCallbacks()
        setupWakeObserver()
        startPolicyTimer()
    }

    deinit {
        policyTimer?.invalidate()
        durationTimer?.invalidate()
        for observer in workspaceObservers {
            NSWorkspace.shared.notificationCenter.removeObserver(observer)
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

    func deactivateSleepPrevention() {
        Task {
            let success = await helperClient.setSleepPrevention(enabled: false)
            if success {
                markInactive()
                logger.notice("Sleep prevention deactivated")
            } else {
                logger.error("Failed to deactivate sleep prevention")
                appState.objectWillChange.send()
            }
        }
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
        let shouldSleep = appState.isActive
            && appState.isLidClosed
            && !appState.hasExternalDisplay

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
                    self?.deactivateSleepPrevention()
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

        deactivateSleepPrevention()
    }

    func evaluateSleepPolicy() {
        guard appState.isActive else { return }

        let battery = appState.batteryLevel
        let critical = appState.criticalThreshold
        let low = appState.lowThreshold
        let isCharging = appState.isCharging
        let isOnAC = appState.isOnACPower

        // Priority 1: Critical threshold - allow sleep even when charging
        if battery <= critical {
            logger.warning("Battery critical (\(battery)%), deactivating sleep prevention")
            deactivateSleepPrevention()
            return
        }

        // Priority 2: Low threshold - allow sleep if not on AC power
        if !isOnAC && !isCharging && battery <= low {
            logger.warning("Battery low (\(battery)%) and not charging, deactivating sleep prevention")
            deactivateSleepPrevention()
            return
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
            deactivateSleepPrevention()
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
