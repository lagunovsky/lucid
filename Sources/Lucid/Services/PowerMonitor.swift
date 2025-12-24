import Foundation
import IOKit.ps

@MainActor
class PowerMonitor: ObservableObject {
    static let shared = PowerMonitor()

    @Published private(set) var batteryLevel: Int = 100
    @Published private(set) var isOnACPower: Bool = true
    @Published private(set) var isCharging: Bool = false

    private var timer: Timer?
    private let pollInterval: TimeInterval = 10.0

    var onPowerSourceChanged: ((Bool) -> Void)?

    private init() {
        update()
        startPolling()
    }

    deinit {
        timer?.invalidate()
    }

    private func startPolling() {
        timer = Timer.scheduledTimer(withTimeInterval: pollInterval, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.update()
            }
        }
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

        for source in sources {
            guard let info = IOPSGetPowerSourceDescription(snapshot, source)?.takeUnretainedValue() as? [String: Any] else {
                continue
            }

            // Battery level
            if let capacity = info[kIOPSCurrentCapacityKey] as? Int {
                batteryLevel = capacity
            }

            // Power source state
            if let state = info[kIOPSPowerSourceStateKey] as? String {
                isOnACPower = (state == kIOPSACPowerValue)
            }

            // Charging state
            if let charging = info[kIOPSIsChargingKey] as? Bool {
                isCharging = charging
            }
        }

        // Notify if power source changed
        if previousACPower != isOnACPower {
            onPowerSourceChanged?(isOnACPower)
        }
    }
}
