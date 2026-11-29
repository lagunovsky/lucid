import AppKit
import SwiftUI
import Combine

@MainActor
class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem!
    private var panel: PopoverPanel!
    private var panelController: PanelContentViewController!
    private var dotOverlayView: NSImageView?
    private var appState: AppState { AppState.shared }
    private var sleepManager: SleepManager { SleepManager.shared }
    private var cancellables = Set<AnyCancellable>()

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard ensureSingleInstance() else {
            NSApp.terminate(nil)
            return
        }

        setupStatusItem()
        setupPopover()
        setupBindings()
        sleepManager.applicationDidFinishLaunching()
    }

    private func ensureSingleInstance() -> Bool {
        let others = NSRunningApplication.runningApplications(
            withBundleIdentifier: Bundle.main.bundleIdentifier!
        ).filter { $0 != .current }

        if let existing = others.first {
            existing.activate()
            return false
        }
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        sleepManager.applicationWillTerminate()
    }

    private func setupStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)

        if let button = statusItem.button {
            updateStatusIcon()
            button.action = #selector(handleClick)
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }
    }

    private func setupBindings() {
        appState.$isActive
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.updateStatusIcon()
            }
            .store(in: &cancellables)

        HelperClient.shared.$helperState
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.updateStatusIcon()
            }
            .store(in: &cancellables)
    }

    private func setupPopover() {
        panel = PopoverPanel()
        panelController = PanelContentViewController()
        panelController.panel = panel
        panel.contentViewController = panelController

        panel.onClose = { [weak self] in
            self?.panelController.showAdvancedOptions = false
        }

        // Set initial height
        let initialHeight = panelController.calculateHeight()
        panel.setContentSize(NSSize(width: 250, height: initialHeight))
    }

    func updateStatusIcon() {
        guard let button = statusItem.button else { return }

        let needsHelper = HelperClient.shared.needsInstall
        let config = NSImage.SymbolConfiguration(pointSize: 14, weight: .medium)

        if let infinityImage = NSImage(systemSymbolName: "infinity", accessibilityDescription: "Lucid")?
            .withSymbolConfiguration(config) {

            // Remove previous dot overlay if exists
            dotOverlayView?.removeFromSuperview()
            dotOverlayView = nil

            infinityImage.isTemplate = true
            button.image = infinityImage
            button.appearsDisabled = !appState.isActive

            if needsHelper {
                // Add red dot overlay
                let iconSize = infinityImage.size
                let dotSize: CGFloat = 5

                let dotImage = NSImage(size: iconSize, flipped: false) { _ in
                    NSColor.systemRed.setFill()
                    let dotRect = NSRect(
                        x: iconSize.width - dotSize + 2,
                        y: iconSize.height - dotSize + 2,
                        width: dotSize - 2,
                        height: dotSize - 2
                    )
                    NSBezierPath(ovalIn: dotRect).fill()
                    return true
                }

                let dotView = NSImageView(image: dotImage)
                dotView.frame = button.bounds
                dotView.autoresizingMask = [.width, .height]
                button.addSubview(dotView)
                dotOverlayView = dotView
            }
        }
    }

    @objc private func handleClick() {
        guard let event = NSApp.currentEvent else { return }

        if event.type == .rightMouseUp {
            sleepManager.toggleSleepPrevention()
        } else {
            let showAdvanced = event.modifierFlags.contains(.option)
            togglePopover(showAdvanced: showAdvanced)
        }
    }

    private func togglePopover(showAdvanced: Bool = false) {
        guard let button = statusItem.button else { return }

        if panel.isVisible {
            panel.close()
        } else {
            // The user may have allowed or removed the helper in System Settings meanwhile
            HelperClient.shared.refreshStatus()
            panelController.showAdvancedOptions = showAdvanced
            let height = panelController.calculateHeight()
            panel.setContentSize(NSSize(width: 250, height: height))
            panel.show(relativeTo: button)
        }
    }
}
