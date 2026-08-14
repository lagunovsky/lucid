import AppKit
import Foundation
import Combine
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
    private var wakeObserver: NSObjectProtocol?

    /// Whether the display is currently supposed to be asleep, as decided by `reconcileDisplaySleep()`.
    private var displayShouldSleep = false

    private init() {
        setupBindings()
        setupMonitorCallbacks()
        setupWakeObserver()
        startPolicyTimer()
    }

    deinit {
        policyTimer?.invalidate()
        durationTimer?.invalidate()
        if let observer = wakeObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(observer)
        }
    }

    private func setupBindings() {
        // Sync monitor states to AppState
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
                self?.appState.isLidClosed = value
                self?.reconcileDisplaySleep()
            }
            .store(in: &cancellables)

        helperClient.$isConnected
            .sink { [weak self] value in self?.appState.isHelperConnected = value }
            .store(in: &cancellables)

    }

    private func setupMonitorCallbacks() {
        // Handle power source changes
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
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.handleSystemWake()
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

    private func startPolicyTimer() {
        // Check policy every 30 seconds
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
                logger.info("Sleep prevention activated")
            } else {
                logger.error("Failed to activate sleep prevention")
            }
        }
    }

    func deactivateSleepPrevention() {
        Task {
            let success = await helperClient.setSleepPrevention(enabled: false)
            if success {
                appState.isActive = false
                appState.activationEndTime = nil
                durationTimer?.invalidate()
                durationTimer = nil
                reconcileDisplaySleep()
                logger.info("Sleep prevention deactivated")
            } else {
                logger.error("Failed to deactivate sleep prevention")
            }
        }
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
                logger.info("Display put to sleep (lid closed, no external display)")
            } else {
                logger.error("Failed to put display to sleep")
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

        // Priority 1: Critical threshold - force sleep regardless of charging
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

        // Otherwise continue preventing sleep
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

    func applicationDidFinishLaunching() {
        // Sync UI with actual system state, then apply launch settings
        Task {
            let isPreventingSleep = await helperClient.getSleepPreventionStatus()
            await MainActor.run {
                if appState.activateAtLaunch {
                    // User wants to activate at launch
                    if !isPreventingSleep {
                        activateSleepPrevention()
                    } else {
                        appState.isActive = true
                    }
                } else {
                    // Sync with actual state
                    appState.isActive = isPreventingSleep

                    // Clear stale end time if not preventing sleep
                    if !isPreventingSleep {
                        appState.activationEndTime = nil
                    }
                }

                reconcileDisplaySleep()
            }
        }
    }

    func applicationWillTerminate() {
        // Restore sleep on quit (sync to ensure completion before exit)
        helperClient.setSleepPreventionSync(enabled: false)
    }
}
