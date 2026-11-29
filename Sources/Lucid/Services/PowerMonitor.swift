import Foundation
import IOKit.ps
import os.log

private func powerSourceCallback(_ context: UnsafeMutableRawPointer?) {
    guard let context else { return }
    let monitor = Unmanaged<PowerMonitor>.fromOpaque(context).takeUnretainedValue()
    Task { @MainActor in
        monitor.update()
    }
}

@MainActor
class PowerMonitor: ObservableObject {
    static let shared = PowerMonitor()

    @Published private(set) var batteryLevel: Int = 100
    @Published private(set) var isOnACPower: Bool = true
    @Published private(set) var isCharging: Bool = false

    private let logger = Logger(subsystem: "com.lagunovsky.lucid", category: "PowerMonitor")
    private var runLoopSource: CFRunLoopSource?

    var onPowerSourceChanged: ((Bool) -> Void)?

    private init() {
        update()
        registerForNotifications()
    }

    deinit {
        if let source = runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
        }
    }

    /// Fires on any power source change: plug/unplug, charging state, battery percentage.
    private func registerForNotifications() {
        let context = Unmanaged.passUnretained(self).toOpaque()
        guard let source = IOPSNotificationCreateRunLoopSource(powerSourceCallback, context)?.takeRetainedValue() else {
            logger.error("Failed to create power source notification")
            return
        }
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        runLoopSource = source
    }

    func update() {
        let previousACPower = isOnACPower

        guard let snapshot = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let sources = IOPSCopyPowerSourcesList(snapshot)?.takeRetainedValue() as? [CFTypeRef],
              !sources.isEmpty else {
            // Desktop Mac without battery
            batteryLevel = 100
            isOnACPower = true
            isCharging = false
            return
        }

        // What the Mac is running on right now: AC, internal battery or a UPS
        let providing = IOPSGetProvidingPowerSourceType(snapshot)?.takeUnretainedValue() as String?
        isOnACPower = providing.map { $0 == kIOPSACPowerValue } ?? true

        let descriptions = sources.compactMap {
            IOPSGetPowerSourceDescription(snapshot, $0)?.takeUnretainedValue() as? [String: Any]
        }
        // The internal battery is what the thresholds are about; a UPS only counts without one
        let battery = descriptions.first { $0[kIOPSTypeKey] as? String == kIOPSInternalBatteryType }
            ?? descriptions.first

        if let battery {
            if let current = battery[kIOPSCurrentCapacityKey] as? Int,
               let max = battery[kIOPSMaxCapacityKey] as? Int, max > 0 {
                batteryLevel = current * 100 / max
            }
            isCharging = battery[kIOPSIsChargingKey] as? Bool ?? false
        }

        if previousACPower != isOnACPower {
            onPowerSourceChanged?(isOnACPower)
        }
    }
}
