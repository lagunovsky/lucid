import AppKit
import Sparkle

/// Sparkle checks the appcast attached to the latest GitHub release once a day.
@MainActor
final class Updater: NSObject, SPUStandardUserDriverDelegate {
    static let shared = Updater()

    private var controller: SPUStandardUpdaterController!

    private override init() {
        super.init()
        controller = SPUStandardUpdaterController(
            startingUpdater: true,
            updaterDelegate: nil,
            userDriverDelegate: self
        )
    }

    func checkForUpdates() {
        NSApp.activate(ignoringOtherApps: true)
        controller.checkForUpdates(nil)
    }

    /// A menu bar app has no Dock icon to badge, so scheduled update alerts must not steal focus.
    nonisolated var supportsGentleScheduledUpdateReminders: Bool { true }
}
