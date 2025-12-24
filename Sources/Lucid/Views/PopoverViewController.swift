import AppKit
import SwiftUI
import Combine

class PopoverViewController: NSViewController, ExpandableSectionDelegate {
    private var cancellables = Set<AnyCancellable>()
    private var appState: AppState { AppState.shared }
    private var sleepManager: SleepManager { SleepManager.shared }

    private let containerWidth: CGFloat = 300
    private let animationDuration: TimeInterval = 0.25

    private lazy var mainStack: NSStackView = {
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.spacing = 0
        stack.translatesAutoresizingMaskIntoConstraints = false
        stack.setHuggingPriority(.required, for: .vertical)
        return stack
    }()

    private var durationSection: ExpandableSectionView!
    private var settingsSection: ExpandableSectionView!

    private var headerIcon: NSView!
    private var headerSubtitle: NSTextField!
    private var headerToggle: NSSwitch!

    // Fixed heights
    private let durationContentHeight: CGFloat = 90
    private let settingsContentHeight: CGFloat = 220

    override func loadView() {
        let container = NSView()
        container.translatesAutoresizingMaskIntoConstraints = false
        self.view = container
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        setupUI()
        setupBindings()
        updateHeaderState()
    }

    private func setupUI() {
        // Visual effect background
        let visualEffect = NSVisualEffectView()
        visualEffect.material = .popover
        visualEffect.state = .active
        visualEffect.wantsLayer = true
        visualEffect.layer?.cornerRadius = 10
        visualEffect.layer?.masksToBounds = true
        visualEffect.translatesAutoresizingMaskIntoConstraints = false

        view.addSubview(visualEffect)
        visualEffect.addSubview(mainStack)

        NSLayoutConstraint.activate([
            visualEffect.topAnchor.constraint(equalTo: view.topAnchor),
            visualEffect.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            visualEffect.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            visualEffect.bottomAnchor.constraint(equalTo: view.bottomAnchor),

            // Stack pinned to TOP only
            mainStack.topAnchor.constraint(equalTo: visualEffect.topAnchor),
            mainStack.leadingAnchor.constraint(equalTo: visualEffect.leadingAnchor),
            mainStack.trailingAnchor.constraint(equalTo: visualEffect.trailingAnchor),
            mainStack.widthAnchor.constraint(equalToConstant: containerWidth)
        ])

        // Build UI
        mainStack.addArrangedSubview(createHeaderSection())
        mainStack.addArrangedSubview(createDivider())
        mainStack.addArrangedSubview(createStatusSection())
        mainStack.addArrangedSubview(createDivider())

        // Duration section
        let durationContent = createDurationContent()
        durationSection = ExpandableSectionView(
            title: "Duration",
            icon: "clock",
            contentView: durationContent,
            animationDuration: animationDuration
        )
        durationSection.expandedHeight = durationContentHeight
        durationSection.delegate = self
        mainStack.addArrangedSubview(durationSection)

        mainStack.addArrangedSubview(createDivider())

        // Settings section
        let settingsContent = createSettingsContent()
        settingsSection = ExpandableSectionView(
            title: "Settings",
            icon: "gearshape",
            contentView: settingsContent,
            animationDuration: animationDuration
        )
        settingsSection.expandedHeight = settingsContentHeight
        settingsSection.delegate = self
        mainStack.addArrangedSubview(settingsSection)

        mainStack.addArrangedSubview(createDivider())
        mainStack.addArrangedSubview(createFooterSection())

        updatePreferredContentSize()
    }

    private func setupBindings() {
        appState.$isActive
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.updateHeaderState()
            }
            .store(in: &cancellables)

        appState.$batteryLevel
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.updateStatusRows()
            }
            .store(in: &cancellables)
    }

    // MARK: - ExpandableSectionDelegate

    func sectionWillToggle(section: ExpandableSectionView, expanding: Bool) {
        guard let window = view.window else { return }

        // Set constraint immediately (no animation)
        section.setExpanded(expanding)

        // Calculate new height
        let baseHeight: CGFloat = 52 + 1 + 112 + 1 + 32 + 1 + 32 + 1 + 36
        let newHeight = baseHeight + durationSection.currentHeight + settingsSection.currentHeight

        // New frame - keep maxY (top edge) fixed, grow downward
        var newFrame = window.frame
        let topY = newFrame.maxY
        newFrame.size.height = newHeight
        newFrame.origin.y = topY - newHeight

        // Animate only the window frame and chevron
        NSAnimationContext.runAnimationGroup { context in
            context.duration = animationDuration
            context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            context.allowsImplicitAnimation = true

            window.animator().setFrame(newFrame, display: true)
            section.rotateChevron(expanded: expanding)
        }
    }

    private func updatePreferredContentSize() {
        let baseHeight: CGFloat = 52 + 1 + 112 + 1 + 32 + 1 + 32 + 1 + 36 // header + dividers + status + sections headers + footer
        let expandedHeight = durationSection.currentHeight + settingsSection.currentHeight
        let totalHeight = baseHeight + expandedHeight

        preferredContentSize = NSSize(width: containerWidth, height: totalHeight)
    }

    // MARK: - Header

    private func createHeaderSection() -> NSView {
        let container = NSView()
        container.translatesAutoresizingMaskIntoConstraints = false

        // Icon background
        let iconBg = NSView()
        iconBg.wantsLayer = true
        iconBg.layer?.cornerRadius = 16
        iconBg.translatesAutoresizingMaskIntoConstraints = false
        headerIcon = iconBg

        // Icon image
        let iconImage = NSImageView()
        iconImage.image = NSImage(systemSymbolName: "infinity", accessibilityDescription: nil)
        iconImage.contentTintColor = .white
        iconImage.translatesAutoresizingMaskIntoConstraints = false
        iconBg.addSubview(iconImage)

        // Title
        let titleLabel = NSTextField(labelWithString: "Lucid")
        titleLabel.font = .systemFont(ofSize: 13, weight: .semibold)
        titleLabel.translatesAutoresizingMaskIntoConstraints = false

        // Subtitle
        headerSubtitle = NSTextField(labelWithString: "Sleep Allowed")
        headerSubtitle.font = .systemFont(ofSize: 11)
        headerSubtitle.textColor = .secondaryLabelColor
        headerSubtitle.translatesAutoresizingMaskIntoConstraints = false

        // Toggle
        headerToggle = NSSwitch()
        headerToggle.controlSize = .small
        headerToggle.target = self
        headerToggle.action = #selector(toggleSleep)
        headerToggle.translatesAutoresizingMaskIntoConstraints = false

        container.addSubview(iconBg)
        container.addSubview(titleLabel)
        container.addSubview(headerSubtitle)
        container.addSubview(headerToggle)

        NSLayoutConstraint.activate([
            container.heightAnchor.constraint(equalToConstant: 52),

            iconBg.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 12),
            iconBg.centerYAnchor.constraint(equalTo: container.centerYAnchor),
            iconBg.widthAnchor.constraint(equalToConstant: 32),
            iconBg.heightAnchor.constraint(equalToConstant: 32),

            iconImage.centerXAnchor.constraint(equalTo: iconBg.centerXAnchor),
            iconImage.centerYAnchor.constraint(equalTo: iconBg.centerYAnchor),
            iconImage.widthAnchor.constraint(equalToConstant: 16),
            iconImage.heightAnchor.constraint(equalToConstant: 16),

            titleLabel.leadingAnchor.constraint(equalTo: iconBg.trailingAnchor, constant: 10),
            titleLabel.topAnchor.constraint(equalTo: iconBg.topAnchor, constant: 2),

            headerSubtitle.leadingAnchor.constraint(equalTo: titleLabel.leadingAnchor),
            headerSubtitle.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 1),

            headerToggle.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -12),
            headerToggle.centerYAnchor.constraint(equalTo: container.centerYAnchor)
        ])

        return container
    }

    private func updateHeaderState() {
        let isActive = appState.isActive
        headerToggle?.state = isActive ? .on : .off
        headerSubtitle?.stringValue = isActive ? "Preventing Sleep" : "Sleep Allowed"
        headerIcon?.layer?.backgroundColor = (isActive ? NSColor.controlAccentColor : NSColor.secondaryLabelColor.withAlphaComponent(0.3)).cgColor
    }

    @objc private func toggleSleep() {
        sleepManager.toggleSleepPrevention()
    }

    // MARK: - Status Section

    private var statusLabels: [String: NSTextField] = [:]

    private func createStatusSection() -> NSView {
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.spacing = 0
        stack.translatesAutoresizingMaskIntoConstraints = false

        let rows: [(String, String, String)] = [
            ("battery", "battery.100", "Battery"),
            ("power", "powerplug", "Power"),
            ("display", "display", "Display"),
            ("lid", "laptopcomputer", "Lid")
        ]

        for (key, icon, label) in rows {
            let row = createInfoRow(key: key, icon: icon, label: label)
            stack.addArrangedSubview(row)
        }

        return stack
    }

    private func createInfoRow(key: String, icon: String, label: String) -> NSView {
        let container = NSView()
        container.translatesAutoresizingMaskIntoConstraints = false

        let iconView = NSImageView()
        iconView.image = NSImage(systemSymbolName: icon, accessibilityDescription: nil)
        iconView.contentTintColor = .secondaryLabelColor
        iconView.translatesAutoresizingMaskIntoConstraints = false

        let labelField = NSTextField(labelWithString: label)
        labelField.font = .systemFont(ofSize: 13)
        labelField.translatesAutoresizingMaskIntoConstraints = false

        let valueField = NSTextField(labelWithString: "—")
        valueField.font = .systemFont(ofSize: 13)
        valueField.textColor = .secondaryLabelColor
        valueField.alignment = .right
        valueField.translatesAutoresizingMaskIntoConstraints = false
        statusLabels[key] = valueField

        container.addSubview(iconView)
        container.addSubview(labelField)
        container.addSubview(valueField)

        NSLayoutConstraint.activate([
            container.heightAnchor.constraint(equalToConstant: 28),

            iconView.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 12),
            iconView.centerYAnchor.constraint(equalTo: container.centerYAnchor),
            iconView.widthAnchor.constraint(equalToConstant: 16),

            labelField.leadingAnchor.constraint(equalTo: iconView.trailingAnchor, constant: 8),
            labelField.centerYAnchor.constraint(equalTo: container.centerYAnchor),

            valueField.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -12),
            valueField.centerYAnchor.constraint(equalTo: container.centerYAnchor),
            valueField.leadingAnchor.constraint(greaterThanOrEqualTo: labelField.trailingAnchor, constant: 8)
        ])

        updateStatusRows()
        return container
    }

    private func updateStatusRows() {
        statusLabels["battery"]?.stringValue = "\(appState.batteryLevel)%\(appState.isCharging ? " charging" : "")"
        statusLabels["power"]?.stringValue = appState.powerSourceText
        statusLabels["display"]?.stringValue = appState.displayText
        statusLabels["lid"]?.stringValue = appState.lidText
    }

    // MARK: - Duration Content

    private func createDurationContent() -> NSView {
        let hostingView = NSHostingView(rootView: DurationContentView())
        hostingView.translatesAutoresizingMaskIntoConstraints = false
        return hostingView
    }

    // MARK: - Settings Content

    private func createSettingsContent() -> NSView {
        let hostingView = NSHostingView(rootView: SettingsContentView())
        hostingView.translatesAutoresizingMaskIntoConstraints = false
        return hostingView
    }

    // MARK: - Footer

    private func createFooterSection() -> NSView {
        let container = NSView()
        container.translatesAutoresizingMaskIntoConstraints = false

        let aboutButton = NSButton(title: "About", target: self, action: #selector(showAbout))
        aboutButton.bezelStyle = .inline
        aboutButton.isBordered = false
        aboutButton.contentTintColor = .secondaryLabelColor
        aboutButton.translatesAutoresizingMaskIntoConstraints = false

        let quitButton = NSButton(title: "Quit", target: self, action: #selector(quit))
        quitButton.bezelStyle = .inline
        quitButton.isBordered = false
        quitButton.contentTintColor = .secondaryLabelColor
        quitButton.translatesAutoresizingMaskIntoConstraints = false

        container.addSubview(aboutButton)
        container.addSubview(quitButton)

        NSLayoutConstraint.activate([
            container.heightAnchor.constraint(equalToConstant: 36),

            aboutButton.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 12),
            aboutButton.centerYAnchor.constraint(equalTo: container.centerYAnchor),

            quitButton.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -12),
            quitButton.centerYAnchor.constraint(equalTo: container.centerYAnchor)
        ])

        return container
    }

    @objc private func showAbout() {
        NSApplication.shared.orderFrontStandardAboutPanel(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    @objc private func quit() {
        NSApplication.shared.terminate(nil)
    }

    // MARK: - Divider

    private func createDivider() -> NSView {
        let container = NSView()
        container.translatesAutoresizingMaskIntoConstraints = false

        let line = NSView()
        line.wantsLayer = true
        line.layer?.backgroundColor = NSColor.separatorColor.cgColor
        line.translatesAutoresizingMaskIntoConstraints = false

        container.addSubview(line)

        NSLayoutConstraint.activate([
            container.heightAnchor.constraint(equalToConstant: 1),
            line.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 12),
            line.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -12),
            line.heightAnchor.constraint(equalToConstant: 1),
            line.centerYAnchor.constraint(equalTo: container.centerYAnchor)
        ])

        return container
    }
}
