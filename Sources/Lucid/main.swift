import AppKit

// Plain AppKit entry point: a SwiftUI App needs at least one scene, and macOS can restore
// or open that scene's window on its own, which a menu bar app has no use for.
MainActor.assumeIsolated {
    let delegate = AppDelegate()
    NSApplication.shared.delegate = delegate
    withExtendedLifetime(delegate) {
        NSApplication.shared.run()
    }
}
