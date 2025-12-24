import Foundation
import IOKit

@MainActor
class LidMonitor: ObservableObject {
    static let shared = LidMonitor()

    @Published private(set) var isLidClosed: Bool = false

    private var timer: Timer?
    private var currentInterval: TimeInterval = 0

    private let fastInterval: TimeInterval = 1.0
    private let slowInterval: TimeInterval = 10.0

    var onLidStateChanged: ((Bool) -> Void)?

    private init() {
        update()
    }

    deinit {
        timer?.invalidate()
    }

    /// Update polling based on current state
    /// - Parameters:
    ///   - isActive: sleep prevention is active
    ///   - hasExternalDisplay: external display is connected
    func updatePolling(isActive: Bool, hasExternalDisplay: Bool) {
        if hasExternalDisplay {
            // External display connected - lid closing handled by system
            stopPolling()
        } else if isActive {
            // No external display, sleep prevention active - need fast polling
            startPolling(interval: fastInterval)
        } else {
            // No external display, inactive - slow polling for state tracking
            startPolling(interval: slowInterval)
        }
    }

    private func startPolling(interval: TimeInterval) {
        // Skip if already polling at this interval
        if timer != nil && currentInterval == interval {
            return
        }

        stopPolling()
        currentInterval = interval

        let timer = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.update()
            }
        }
        timer.tolerance = interval * 0.25
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func stopPolling() {
        timer?.invalidate()
        timer = nil
        currentInterval = 0
    }

    func update() {
        let previousState = isLidClosed
        isLidClosed = getClamshellState()

        if previousState != isLidClosed {
            onLidStateChanged?(isLidClosed)
        }
    }

    private func getClamshellState() -> Bool {
        let service = IOServiceGetMatchingService(
            kIOMainPortDefault,
            IOServiceMatching("IOPMrootDomain")
        )

        guard service != IO_OBJECT_NULL else {
            return false
        }

        defer {
            IOObjectRelease(service)
        }

        guard let property = IORegistryEntryCreateCFProperty(
            service,
            "AppleClamshellState" as CFString,
            kCFAllocatorDefault,
            0
        )?.takeRetainedValue() else {
            return false
        }

        return (property as? Bool) ?? false
    }
}
