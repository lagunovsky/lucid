import Foundation
import IOKit

@MainActor
class LidMonitor: ObservableObject {
    static let shared = LidMonitor()

    @Published private(set) var isLidClosed: Bool = false

    private var timer: Timer?
    private let pollInterval: TimeInterval = 2.0

    var onLidStateChanged: ((Bool) -> Void)?

    private init() {
        update()
        startPolling()
    }

    deinit {
        timer?.invalidate()
    }

    private func startPolling() {
        let timer = Timer(timeInterval: pollInterval, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.update()
            }
        }
        timer.tolerance = 0.5 // Allow system to optimize power usage
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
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
