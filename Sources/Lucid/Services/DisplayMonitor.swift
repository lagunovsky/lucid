import Foundation
import CoreGraphics

@MainActor
class DisplayMonitor: ObservableObject {
    static let shared = DisplayMonitor()

    @Published private(set) var hasExternalDisplay: Bool = false
    @Published private(set) var displayCount: Int = 1

    private var timer: Timer?
    private let pollInterval: TimeInterval = 2.0

    private init() {
        update()
        startPolling()
    }

    private func startPolling() {
        timer = Timer.scheduledTimer(withTimeInterval: pollInterval, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.update()
            }
        }
    }

    func update() {
        let maxDisplays = 16
        var displayIDs = [CGDirectDisplayID](repeating: 0, count: maxDisplays)
        var displayCountResult: UInt32 = 0

        let result = CGGetActiveDisplayList(UInt32(maxDisplays), &displayIDs, &displayCountResult)

        guard result == .success else {
            hasExternalDisplay = false
            displayCount = 1
            return
        }

        displayCount = Int(displayCountResult)

        // Check if any display is external (not built-in)
        var foundExternal = false
        let count = min(Int(displayCountResult), maxDisplays)
        for i in 0..<count {
            if CGDisplayIsBuiltin(displayIDs[i]) == 0 {
                foundExternal = true
                break
            }
        }
        hasExternalDisplay = foundExternal
    }

    deinit {
        timer?.invalidate()
    }
}
