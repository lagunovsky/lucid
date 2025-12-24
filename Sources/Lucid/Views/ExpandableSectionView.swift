import AppKit

protocol ExpandableSectionDelegate: AnyObject {
    func sectionWillToggle(section: ExpandableSectionView, expanding: Bool)
}

class ExpandableSectionView: NSView {
    private let title: String
    private let icon: String
    private let contentView: NSView
    private let animationDuration: TimeInterval

    weak var delegate: ExpandableSectionDelegate?

    private(set) var isExpanded = false
    private var contentHeightConstraint: NSLayoutConstraint!
    private var chevronImageView: NSImageView!
    private var chevronTrailingConstraint: NSLayoutConstraint!
    private var contentContainer: NSView!
    private var headerContainer: NSView!
    private var headerBackground: NSView!
    private var trackingArea: NSTrackingArea?

    var expandedHeight: CGFloat = 0 {
        didSet {
            if isExpanded {
                contentHeightConstraint.constant = expandedHeight
            }
        }
    }

    weak var bottomDivider: NSView?

    var currentHeight: CGFloat {
        return isExpanded ? expandedHeight : 0
    }

    init(title: String, icon: String, contentView: NSView, animationDuration: TimeInterval = 0.25) {
        self.title = title
        self.icon = icon
        self.contentView = contentView
        self.animationDuration = animationDuration
        super.init(frame: .zero)
        setupUI()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setupUI() {
        translatesAutoresizingMaskIntoConstraints = false

        // Header container
        headerContainer = NSView()
        headerContainer.translatesAutoresizingMaskIntoConstraints = false

        // Header background for hover
        headerBackground = NSView()
        headerBackground.wantsLayer = true
        headerBackground.layer?.cornerRadius = 6
        headerBackground.translatesAutoresizingMaskIntoConstraints = false
        headerContainer.addSubview(headerBackground)

        // Icon
        let iconView = NSImageView()
        iconView.image = NSImage(systemSymbolName: icon, accessibilityDescription: nil)
        iconView.contentTintColor = .secondaryLabelColor
        iconView.translatesAutoresizingMaskIntoConstraints = false

        // Title
        let titleLabel = NSTextField(labelWithString: title)
        titleLabel.font = .systemFont(ofSize: 13)
        titleLabel.lineBreakMode = .byClipping
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.setContentCompressionResistancePriority(.required, for: .horizontal)

        // Chevron
        chevronImageView = NSImageView()
        let chevronConfig = NSImage.SymbolConfiguration(pointSize: 12, weight: .medium)
        chevronImageView.image = NSImage(systemSymbolName: "chevron.right", accessibilityDescription: nil)?
            .withSymbolConfiguration(chevronConfig)
        chevronImageView.contentTintColor = .tertiaryLabelColor
        chevronImageView.translatesAutoresizingMaskIntoConstraints = false
        chevronImageView.setContentHuggingPriority(.required, for: .horizontal)
        chevronImageView.setContentCompressionResistancePriority(.required, for: .horizontal)

        headerContainer.addSubview(iconView)
        headerContainer.addSubview(titleLabel)
        headerContainer.addSubview(chevronImageView)

        // Click gesture on header
        let clickGesture = NSClickGestureRecognizer(target: self, action: #selector(toggle))
        headerContainer.addGestureRecognizer(clickGesture)

        // Content container with clipping
        contentContainer = NSView()
        contentContainer.translatesAutoresizingMaskIntoConstraints = false
        contentContainer.wantsLayer = true
        contentContainer.layer?.masksToBounds = true
        contentContainer.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.1).cgColor

        // Top border
        let topBorder = NSView()
        topBorder.wantsLayer = true
        topBorder.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.15).cgColor
        topBorder.translatesAutoresizingMaskIntoConstraints = false
        contentContainer.addSubview(topBorder)

        // Bottom border
        let bottomBorder = NSView()
        bottomBorder.wantsLayer = true
        bottomBorder.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.15).cgColor
        bottomBorder.translatesAutoresizingMaskIntoConstraints = false
        contentContainer.addSubview(bottomBorder)

        contentView.translatesAutoresizingMaskIntoConstraints = false
        contentContainer.addSubview(contentView)

        NSLayoutConstraint.activate([
            topBorder.topAnchor.constraint(equalTo: contentContainer.topAnchor),
            topBorder.leadingAnchor.constraint(equalTo: contentContainer.leadingAnchor),
            topBorder.trailingAnchor.constraint(equalTo: contentContainer.trailingAnchor),
            topBorder.heightAnchor.constraint(equalToConstant: 1),

            bottomBorder.bottomAnchor.constraint(equalTo: contentContainer.bottomAnchor),
            bottomBorder.leadingAnchor.constraint(equalTo: contentContainer.leadingAnchor),
            bottomBorder.trailingAnchor.constraint(equalTo: contentContainer.trailingAnchor),
            bottomBorder.heightAnchor.constraint(equalToConstant: 1),
        ])

        addSubview(headerContainer)
        addSubview(contentContainer)

        contentHeightConstraint = contentContainer.heightAnchor.constraint(equalToConstant: 0)
        chevronTrailingConstraint = chevronImageView.trailingAnchor.constraint(equalTo: headerContainer.trailingAnchor, constant: -17)

        NSLayoutConstraint.activate([
            chevronTrailingConstraint,
            // Header
            headerContainer.topAnchor.constraint(equalTo: topAnchor),
            headerContainer.leadingAnchor.constraint(equalTo: leadingAnchor),
            headerContainer.trailingAnchor.constraint(equalTo: trailingAnchor),
            headerContainer.heightAnchor.constraint(equalToConstant: 32),

            headerBackground.leadingAnchor.constraint(equalTo: headerContainer.leadingAnchor, constant: 4),
            headerBackground.trailingAnchor.constraint(equalTo: headerContainer.trailingAnchor, constant: -4),
            headerBackground.topAnchor.constraint(equalTo: headerContainer.topAnchor, constant: 2),
            headerBackground.bottomAnchor.constraint(equalTo: headerContainer.bottomAnchor, constant: -2),

            iconView.leadingAnchor.constraint(equalTo: headerContainer.leadingAnchor, constant: 12),
            iconView.centerYAnchor.constraint(equalTo: headerContainer.centerYAnchor),
            iconView.widthAnchor.constraint(equalToConstant: 16),
            iconView.heightAnchor.constraint(equalToConstant: 16),

            titleLabel.leadingAnchor.constraint(equalTo: iconView.trailingAnchor, constant: 8),
            titleLabel.centerYAnchor.constraint(equalTo: headerContainer.centerYAnchor),
            titleLabel.trailingAnchor.constraint(equalTo: chevronImageView.leadingAnchor, constant: -8),

            chevronImageView.centerYAnchor.constraint(equalTo: headerContainer.centerYAnchor),

            // Content container
            contentContainer.topAnchor.constraint(equalTo: headerContainer.bottomAnchor),
            contentContainer.leadingAnchor.constraint(equalTo: leadingAnchor),
            contentContainer.trailingAnchor.constraint(equalTo: trailingAnchor),
            contentContainer.bottomAnchor.constraint(equalTo: bottomAnchor),
            contentHeightConstraint,

            // Content view pinned to top
            contentView.topAnchor.constraint(equalTo: contentContainer.topAnchor),
            contentView.leadingAnchor.constraint(equalTo: contentContainer.leadingAnchor),
            contentView.trailingAnchor.constraint(equalTo: contentContainer.trailingAnchor)
        ])
    }

    @objc private func toggle() {
        isExpanded.toggle()
        delegate?.sectionWillToggle(section: self, expanding: isExpanded)
    }

    func setExpanded(_ expanded: Bool, animated: Bool = false) {
        let newHeight = expanded ? expandedHeight : 0
        let dividerAlpha: CGFloat = expanded ? 0 : 1

        if animated {
            contentHeightConstraint.animator().constant = newHeight
            bottomDivider?.animator().alphaValue = dividerAlpha
        } else {
            contentHeightConstraint.constant = newHeight
            bottomDivider?.alphaValue = dividerAlpha
        }
    }

    func setInitialExpanded(_ expanded: Bool) {
        isExpanded = expanded
        setExpanded(expanded, animated: false)
        updateChevronIcon(expanded: expanded)
    }

    private func updateChevronIcon(expanded: Bool) {
        let symbolName = expanded ? "chevron.down" : "chevron.right"
        let pointSize: CGFloat = expanded ? 13 : 12
        let trailingOffset: CGFloat = expanded ? -14 : -17
        let config = NSImage.SymbolConfiguration(pointSize: pointSize, weight: .medium)
        chevronImageView.image = NSImage(systemSymbolName: symbolName, accessibilityDescription: nil)?
            .withSymbolConfiguration(config)
        chevronTrailingConstraint.constant = trailingOffset
    }

    func animateExpansion(expanding: Bool) {
        // Use animator() to animate constraint change
        contentHeightConstraint.animator().constant = expanding ? expandedHeight : 0
    }

    private weak var pendingChevron: NSImageView?

    func rotateChevron(expanded: Bool) {
        // Remove any pending chevron from previous animation
        pendingChevron?.removeFromSuperview()

        let symbolName = expanded ? "chevron.down" : "chevron.right"
        let pointSize: CGFloat = expanded ? 13 : 12
        let trailingOffset: CGFloat = expanded ? -14 : -17
        let config = NSImage.SymbolConfiguration(pointSize: pointSize, weight: .medium)

        // Create temporary chevron for cross-fade
        let newChevron = NSImageView()
        newChevron.image = NSImage(systemSymbolName: symbolName, accessibilityDescription: nil)?
            .withSymbolConfiguration(config)
        newChevron.contentTintColor = .tertiaryLabelColor
        newChevron.translatesAutoresizingMaskIntoConstraints = false
        newChevron.alphaValue = 0
        headerContainer.addSubview(newChevron)
        pendingChevron = newChevron

        NSLayoutConstraint.activate([
            newChevron.centerYAnchor.constraint(equalTo: headerContainer.centerYAnchor),
            newChevron.trailingAnchor.constraint(equalTo: headerContainer.trailingAnchor, constant: trailingOffset)
        ])

        // Cross-fade animation
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.15
            context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            chevronImageView.animator().alphaValue = 0
            newChevron.animator().alphaValue = 1
        } completionHandler: { [weak self] in
            self?.chevronImageView.image = newChevron.image
            self?.chevronImageView.alphaValue = 1
            self?.chevronTrailingConstraint.constant = trailingOffset
            newChevron.removeFromSuperview()
            self?.pendingChevron = nil
        }
    }

    func measureContentHeight() {
        contentView.layoutSubtreeIfNeeded()
        let size = contentView.fittingSize
        if size.height > 0 {
            expandedHeight = size.height
        }
    }

    // MARK: - Hover

    override func updateTrackingAreas() {
        super.updateTrackingAreas()

        if let trackingArea = trackingArea {
            removeTrackingArea(trackingArea)
        }

        let newTrackingArea = NSTrackingArea(
            rect: headerContainer.frame,
            options: [.mouseEnteredAndExited, .activeInActiveApp],
            owner: self,
            userInfo: nil
        )
        trackingArea = newTrackingArea
        addTrackingArea(newTrackingArea)
    }

    override func mouseEntered(with event: NSEvent) {
        let location = convert(event.locationInWindow, from: nil)
        guard headerContainer.frame.contains(location) else { return }

        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.15
            headerBackground.animator().layer?.backgroundColor = NSColor.white.withAlphaComponent(0.1).cgColor
        }
    }

    override func mouseExited(with event: NSEvent) {
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.15
            headerBackground.animator().layer?.backgroundColor = NSColor.clear.cgColor
        }
    }
}
