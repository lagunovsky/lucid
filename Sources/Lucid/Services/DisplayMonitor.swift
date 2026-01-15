import Foundation
import CoreGraphics

private func displayCallback(
    _ displayID: CGDirectDisplayID,
    _ flags: CGDisplayChangeSummaryFlags,
    _ userInfo: UnsafeMutableRawPointer?
) {
    guard let userInfo = userInfo else { return }
    let monitor = Unmanaged<DisplayMonitor>.fromOpaque(userInfo).takeUnretainedValue()
    Task { @MainActor in
        monitor.update()
    }
}

@MainActor
class DisplayMonitor: ObservableObject {
    static let shared = DisplayMonitor()

    @Published private(set) var hasExternalDisplay: Bool = false
    @Published private(set) var displayCount: Int = 1

    private var callbackContext: UnsafeMutableRawPointer?

    private init() {
        update()
        registerDisplayCallback()
    }

    private func registerDisplayCallback() {
        callbackContext = Unmanaged.passUnretained(self).toOpaque()
        CGDisplayRegisterReconfigurationCallback(displayCallback, callbackContext)
    }

    deinit {
        if let context = callbackContext {
            CGDisplayRemoveReconfigurationCallback(displayCallback, context)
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
}
