import AppKit
import SwiftUI
import Combine

class PanelContentViewController: NSViewController, ExpandableSectionDelegate {
    private var cancellables = Set<AnyCancellable>()
    private var appState: AppState { AppState.shared }
    private var sleepManager: SleepManager { SleepManager.shared }
    private var helperClient: HelperClient { HelperClient.shared }

    private let containerWidth: CGFloat = 250
    private let animationDuration: TimeInterval = 0.2

    weak var panel: PopoverPanel?
    var showAdvancedOptions: Bool = false {
        didSet {
            updateFooter()
            updateHelperStatusRow()
        }
    }

    private var footerStack: NSStackView!
    private var uninstallRow: HoverRowView?
    private var installRow: HoverRowView?
    private var statusStack: NSStackView!
    private var helperStatusRow: NSView?

    private lazy var mainStack: NSStackView = {
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .width
        stack.spacing = 0
        stack.translatesAutoresizingMaskIntoConstraints = false
        return stack
    }()

    private var durationSection: ExpandableSectionView!
    private var settingsSection: ExpandableSectionView!

    private var headerSubtitle: NSTextField!
    private var headerToggle: NSSwitch!

    private let durationContentHeight: CGFloat = 80
    private let settingsContentHeight: CGFloat = 234

    override func loadView() {
        let container = NSView()
        container.wantsLayer = true
        self.view = container
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        setupUI()
        setupBindings()
        updateHeaderState()
    }

    private func setupUI() {
        let visualEffect = NSVisualEffectView()
        visualEffect.material = .popover
        visualEffect.state = .active
        visualEffect.wantsLayer = true
        visualEffect.translatesAutoresizingMaskIntoConstraints = false

        // Native rounded corners with subtle border
        visualEffect.layer?.cornerRadius = 6
        visualEffect.layer?.cornerCurve = .continuous
        visualEffect.layer?.masksToBounds = true
        visualEffect.layer?.borderWidth = 0.5
        visualEffect.layer?.borderColor = NSColor.white.withAlphaComponent(0.2).cgColor

        view.addSubview(visualEffect)
        visualEffect.addSubview(mainStack)

        NSLayoutConstraint.activate([
            visualEffect.topAnchor.constraint(equalTo: view.topAnchor),
            visualEffect.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            visualEffect.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            visualEffect.bottomAnchor.constraint(equalTo: view.bottomAnchor),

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

        let durationContent = createDurationContent()
        durationSection = ExpandableSectionView(
            title: "Duration",
            icon: "clock",
            contentView: durationContent,
            animationDuration: animationDuration
        )
        durationSection.expandedHeight = durationContentHeight
        durationSection.delegate = self
        durationSection.setInitialExpanded(appState.durationSectionExpanded)
        mainStack.addArrangedSubview(durationSection)
        durationSection.widthAnchor.constraint(equalToConstant: containerWidth).isActive = true

        let settingsContent = createSettingsContent()
        settingsSection = ExpandableSectionView(
            title: "Settings",
            icon: "gearshape",
            contentView: settingsContent,
            animationDuration: animationDuration
        )
        settingsSection.expandedHeight = settingsContentHeight
        settingsSection.delegate = self
        settingsSection.setInitialExpanded(appState.settingsSectionExpanded)
        mainStack.addArrangedSubview(settingsSection)
        settingsSection.widthAnchor.constraint(equalToConstant: containerWidth).isActive = true

        let footerDivider = createDivider()
        settingsSection.bottomDivider = footerDivider
        if appState.settingsSectionExpanded {
            footerDivider.alphaValue = 0
        }
        mainStack.addArrangedSubview(footerDivider)
        mainStack.addArrangedSubview(createFooterSection())
    }

    private func setupBindings() {
        appState.$isActive
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.updateHeaderState() }
            .store(in: &cancellables)

        appState.$activationEndTime
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.updateHeaderState() }
            .store(in: &cancellables)

        appState.$batteryLevel
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.updateStatusRows() }
            .store(in: &cancellables)

        // Timer to update remaining time every 30 seconds
        Timer.publish(every: 30, on: .main, in: .common)
            .autoconnect()
            .sink { [weak self] _ in self?.updateHeaderState() }
            .store(in: &cancellables)

        // Update footer when helper install state changes
        helperClient.$isHelperInstalled
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.updateFooter() }
            .store(in: &cancellables)
    }

    // MARK: - Height Calculation

    func calculateHeight() -> CGFloat {
        var footerRows = 2  // About + Quit
        if !helperClient.isHelperInstalled {
            footerRows += 1  // Install Helper
        } else if showAdvancedOptions {
            footerRows += 1  // Uninstall Helper
        }
        let footerHeight: CGFloat = CGFloat(footerRows * 28)
        let statusHeight: CGFloat = showAdvancedOptions ? 140 : 112  // 4 or 5 rows × 28
        let baseHeight: CGFloat = 52 + 1 + statusHeight + 1 + 32 + 32 + 1 + footerHeight + 2
        return baseHeight + durationSection.currentHeight + settingsSection.currentHeight
    }

    // MARK: - ExpandableSectionDelegate

    func sectionWillToggle(section: ExpandableSectionView, expanding: Bool) {
        // Save state
        if section === durationSection {
            appState.durationSectionExpanded = expanding
        } else if section === settingsSection {
            appState.settingsSectionExpanded = expanding
        }

        // Calculate target height
        let currentHeight = section.currentHeight
        let targetSectionHeight = expanding ? section.expandedHeight : 0
        let heightDelta = targetSectionHeight - currentHeight
        let newPanelHeight = calculateHeight() + heightDelta

        // Single animation context for everything
        NSAnimationContext.runAnimationGroup { context in
            context.duration = animationDuration
            context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            context.allowsImplicitAnimation = true

            // Animate section constraint
            section.setExpanded(expanding, animated: true)

            // Animate panel height
            if let panel = panel {
                var newFrame = panel.frame
                let topY = newFrame.maxY
                newFrame.size.height = newPanelHeight
                newFrame.origin.y = topY - newPanelHeight
                panel.animator().setFrame(newFrame, display: false)
            }

            // Animate chevron
            section.rotateChevron(expanded: expanding)
        }
    }

    // MARK: - Header

    private func createHeaderSection() -> NSView {
        let container = NSView()
        container.translatesAutoresizingMaskIntoConstraints = false

        let titleLabel = NSTextField(labelWithString: "Lucid")
        titleLabel.font = .systemFont(ofSize: 13, weight: .semibold)
        titleLabel.translatesAutoresizingMaskIntoConstraints = false

        headerSubtitle = NSTextField(labelWithString: "Sleep Allowed")
        headerSubtitle.font = .systemFont(ofSize: 11)
        headerSubtitle.textColor = .secondaryLabelColor
        headerSubtitle.translatesAutoresizingMaskIntoConstraints = false

        headerToggle = NSSwitch()
        headerToggle.controlSize = .small
        headerToggle.target = self
        headerToggle.action = #selector(toggleSleep)
        headerToggle.translatesAutoresizingMaskIntoConstraints = false

        container.addSubview(titleLabel)
        container.addSubview(headerSubtitle)
        container.addSubview(headerToggle)

        NSLayoutConstraint.activate([
            container.heightAnchor.constraint(equalToConstant: 52),

            titleLabel.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 12),
            titleLabel.topAnchor.constraint(equalTo: container.topAnchor, constant: 12),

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

        if isActive, let remaining = appState.remainingTimeText {
            headerSubtitle?.stringValue = "Preventing Sleep · \(remaining)"
        } else {
            headerSubtitle?.stringValue = isActive ? "Preventing Sleep" : "Sleep Allowed"
        }
    }

    @objc private func toggleSleep() {
        sleepManager.toggleSleepPrevention()
    }

    // MARK: - Status Section

    private var statusLabels: [String: NSTextField] = [:]

    private func createStatusSection() -> NSView {
        statusStack = NSStackView()
        statusStack.orientation = .vertical
        statusStack.spacing = 0
        statusStack.translatesAutoresizingMaskIntoConstraints = false

        let rows: [(String, String, String, CGFloat)] = [
            ("battery", "battery.100", "Battery", 1),
            ("power", "powerplug", "Power", 0),
            ("display", "display", "Display", 0),
            ("lid", "laptopcomputer", "Lid", 1)
        ]

        for (key, icon, label, offset) in rows {
            let row = createInfoRow(key: key, icon: icon, label: label, iconOffset: offset)
            statusStack.addArrangedSubview(row)
        }

        return statusStack
    }

    private func createInfoRow(key: String, icon: String, label: String, iconOffset: CGFloat = 0) -> NSView {
        let container = NSView()
        container.translatesAutoresizingMaskIntoConstraints = false

        let iconView = NSImageView()
        let config = NSImage.SymbolConfiguration(textStyle: .body, scale: .medium)
        iconView.image = NSImage(systemSymbolName: icon, accessibilityDescription: nil)?.withSymbolConfiguration(config)
        iconView.contentTintColor = .secondaryLabelColor
        iconView.symbolConfiguration = config
        iconView.translatesAutoresizingMaskIntoConstraints = false
        let iconYOffset = iconOffset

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
            iconView.centerYAnchor.constraint(equalTo: container.centerYAnchor, constant: iconYOffset),
            iconView.widthAnchor.constraint(equalToConstant: 16),
            iconView.heightAnchor.constraint(equalToConstant: 16),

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
        statusLabels["helper"]?.stringValue = appState.isHelperConnected ? "Connected" : "Disconnected"
    }

    private func updateHelperStatusRow() {
        guard statusStack != nil else { return }

        // Remove existing helper row
        if let row = helperStatusRow {
            statusStack.removeArrangedSubview(row)
            row.removeFromSuperview()
            helperStatusRow = nil
        }

        // Add helper row if advanced options shown
        if showAdvancedOptions {
            let row = createInfoRow(key: "helper", icon: "link", label: "Helper")
            helperStatusRow = row
            statusStack.addArrangedSubview(row)
        }

        // Update panel height
        if let panel = panel {
            let newHeight = calculateHeight()
            var newFrame = panel.frame
            let topY = newFrame.maxY
            newFrame.size.height = newHeight
            newFrame.origin.y = topY - newHeight
            panel.setFrame(newFrame, display: true)
        }
    }

    // MARK: - Content

    private func createDurationContent() -> NSView {
        let hostingView = NSHostingView(rootView: DurationContentView())
        hostingView.translatesAutoresizingMaskIntoConstraints = false
        return hostingView
    }

    private func createSettingsContent() -> NSView {
        let hostingView = NSHostingView(rootView: SettingsContentView())
        hostingView.translatesAutoresizingMaskIntoConstraints = false
        return hostingView
    }

    // MARK: - Footer

    private func createFooterSection() -> NSView {
        footerStack = NSStackView()
        footerStack.orientation = .vertical
        footerStack.spacing = 0
        footerStack.edgeInsets = NSEdgeInsets(top: 0, left: 0, bottom: 2, right: 0)
        footerStack.translatesAutoresizingMaskIntoConstraints = false

        let aboutRow = HoverRowView(title: "About", action: { [weak self] in self?.showAbout() })
        let quitRow = HoverRowView(title: "Quit", action: { NSApplication.shared.terminate(nil) })

        footerStack.addArrangedSubview(aboutRow)
        footerStack.addArrangedSubview(quitRow)

        // Add install row if helper not installed
        if !helperClient.isHelperInstalled {
            let row = HoverRowView(
                title: "Install Helper…",
                icon: "exclamationmark.triangle.fill",
                iconColor: .systemYellow,
                action: { [weak self] in
                    self?.panel?.close()
                    self?.helperClient.installHelper()
                }
            )
            installRow = row
            footerStack.insertArrangedSubview(row, at: 0)
        }

        return footerStack
    }

    private func updateFooter() {
        guard footerStack != nil else { return }

        // Remove existing uninstall row if present
        if let row = uninstallRow {
            footerStack.removeArrangedSubview(row)
            row.removeFromSuperview()
            uninstallRow = nil
        }

        // Remove existing install row if present
        if let row = installRow {
            footerStack.removeArrangedSubview(row)
            row.removeFromSuperview()
            installRow = nil
        }

        // Add install row if helper not installed
        if !helperClient.isHelperInstalled {
            let row = HoverRowView(
                title: "Install Helper…",
                icon: "exclamationmark.triangle.fill",
                iconColor: .systemYellow,
                action: { [weak self] in
                    self?.panel?.close()
                    self?.helperClient.installHelper()
                }
            )
            installRow = row
            footerStack.insertArrangedSubview(row, at: 0)
        }
        // Add uninstall row if helper is installed and advanced options shown
        else if showAdvancedOptions {
            let row = HoverRowView(title: "Uninstall Helper…", action: { [weak self] in
                self?.helperClient.uninstallHelper()
                self?.panel?.close()
            })
            uninstallRow = row
            footerStack.insertArrangedSubview(row, at: 0)
        }

        // Update panel height
        if let panel = panel {
            let newHeight = calculateHeight()
            var newFrame = panel.frame
            let topY = newFrame.maxY
            newFrame.size.height = newHeight
            newFrame.origin.y = topY - newHeight
            panel.setFrame(newFrame, display: true)
        }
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
