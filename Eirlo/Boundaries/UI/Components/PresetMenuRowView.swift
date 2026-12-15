import AppKit

@MainActor
final class PresetMenuRowView: NSView {
    private static let rowSize = NSSize(width: 170, height: 24)

    private let selectionView = NSVisualEffectView()
    private let checkmarkView = NSImageView()
    private let iconView = NSImageView()
    private let titleField: NSTextField
    private let onClick: () -> Void
    private var isHighlighted = false
    var isEnabled = true {
        didSet {
            guard oldValue != isEnabled else { return }
            setAccessibilityEnabled(isEnabled)
            if !isEnabled { setHighlighted(false) }
            alphaValue = isEnabled ? 1 : 0.45
        }
    }

    init(
        title: String,
        accessibilityIdentifier: String,
        systemImageName: String,
        isSelected: Bool,
        onClick: @escaping () -> Void
    ) {
        titleField = NSTextField(labelWithString: title)
        self.onClick = onClick
        super.init(frame: NSRect(origin: .zero, size: Self.rowSize))

        configureSelectionView()
        configureImageView(
            checkmarkView,
            image: isSelected
                ? NSImage(systemSymbolName: "checkmark", accessibilityDescription: nil)
                : nil
        )
        configureImageView(
            iconView,
            image: NSImage(systemSymbolName: systemImageName, accessibilityDescription: nil)
        )
        titleField.font = .menuFont(ofSize: 0)
        titleField.lineBreakMode = .byTruncatingTail
        addSubview(titleField)

        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityEnabled(isEnabled)
        setAccessibilityLabel(title)
        setAccessibilityIdentifier(accessibilityIdentifier)
        setAccessibilityValue(isSelected ? String(localized: "Selected") : nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var acceptsFirstResponder: Bool { isEnabled }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        bounds.contains(point) ? self : nil
    }

    override func mouseDown(with event: NSEvent) {
        guard isEnabled else { return }
        guard event.type == .leftMouseDown, let window else {
            super.mouseDown(with: event)
            return
        }

        let initialPoint = convert(event.locationInWindow, from: nil)
        guard bounds.contains(initialPoint) else { return }

        var shouldActivate = false
        window.trackEvents(
            matching: [.leftMouseDragged, .leftMouseUp],
            timeout: NSEvent.foreverDuration,
            mode: .eventTracking
        ) { [weak self] trackedEvent, stop in
            guard let self, let trackedEvent else {
                stop.pointee = true
                return
            }
            guard trackedEvent.type == .leftMouseUp else { return }
            let releasePoint = self.convert(trackedEvent.locationInWindow, from: nil)
            shouldActivate = self.bounds.contains(releasePoint)
            stop.pointee = true
        }

        if shouldActivate && isEnabled {
            onClick()
        }
    }

    override func accessibilityPerformPress() -> Bool {
        guard isEnabled else { return false }
        onClick()
        return true
    }

    override func layout() {
        super.layout()
        selectionView.frame = bounds.insetBy(dx: 4, dy: 1)
        selectionView.layer?.cornerRadius = 5
        checkmarkView.frame = NSRect(x: 9, y: 5, width: 14, height: 14)
        iconView.frame = NSRect(x: 31, y: 4, width: 16, height: 16)
        titleField.frame = NSRect(x: 55, y: 3, width: bounds.width - 63, height: 18)
    }

    func setHighlighted(_ highlighted: Bool) {
        guard !highlighted || isEnabled else { return }
        guard isHighlighted != highlighted else { return }
        isHighlighted = highlighted
        selectionView.isHidden = !highlighted
        let color: NSColor = highlighted ? .selectedMenuItemTextColor : .labelColor
        titleField.textColor = color
        checkmarkView.contentTintColor = color
        iconView.contentTintColor = color
    }

    func updateSelection(_ isSelected: Bool) {
        checkmarkView.image = isSelected
            ? NSImage(systemSymbolName: "checkmark", accessibilityDescription: nil)
            : nil
        setAccessibilityValue(isSelected ? String(localized: "Selected") : nil)
    }

    func updateTitle(_ title: String) {
        titleField.stringValue = title
        setAccessibilityLabel(title)
    }

    private func configureSelectionView() {
        selectionView.material = .selection
        selectionView.blendingMode = .withinWindow
        selectionView.state = .active
        selectionView.isEmphasized = true
        selectionView.isHidden = true
        selectionView.wantsLayer = true
        selectionView.layer?.masksToBounds = true
        addSubview(selectionView)
    }

    private func configureImageView(_ imageView: NSImageView, image: NSImage?) {
        image?.isTemplate = true
        imageView.image = image
        imageView.imageScaling = .scaleProportionallyDown
        imageView.contentTintColor = .labelColor
        addSubview(imageView)
    }
}
