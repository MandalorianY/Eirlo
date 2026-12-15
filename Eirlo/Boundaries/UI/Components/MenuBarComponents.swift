import AppKit

@MainActor
final class MenuFanRowView: NSStackView {
    private let controller: DashboardController
    private var scope: FanSpeedScope

    private let title = NSTextField(labelWithString: "")
    private let current = NSTextField(labelWithString: "")
    private let gauge = MenuFanGauge()
    private let progress = MenuFanProgressView()
    private let target = NSTextField(labelWithString: "")
    private let queued = NSTextField(labelWithString: String(localized: "Change queued"))
    private let minimum = NSTextField(labelWithString: "")
    private let maximum = NSTextField(labelWithString: "")
    private let slider = NativeFanSpeedSlider()

    init(scope: FanSpeedScope, controller: DashboardController) {
        self.scope = scope
        self.controller = controller
        super.init(frame: .zero)
        orientation = .vertical
        alignment = .leading
        spacing = 6

        title.font = .systemFont(ofSize: NSFont.systemFontSize, weight: .semibold)
        target.alignment = .right
        for field in [current, target, queued, minimum, maximum] {
            field.textColor = .secondaryLabelColor
            field.font = .monospacedDigitSystemFont(ofSize: NSFont.smallSystemFontSize, weight: .regular)
        }

        // The title already exposes the speed to VoiceOver.
        current.setAccessibilityElement(false)
        let readings = makeMenuStack([title, current], spacing: 3)
        let header = makeMenuStack([gauge, readings, NSView(), progress], orientation: .horizontal, spacing: 12)
        let caption = NSTextField(labelWithString: String(localized: "Target"))
        caption.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        let readout = makeMenuStack([caption, NSView(), queued, target], orientation: .horizontal, spacing: 6)
        let endpoints = makeMenuStack([minimum, NSView(), maximum], orientation: .horizontal, spacing: 0)
        [header, readout, slider, endpoints].forEach { addMenuRow($0, to: self) }
        setCustomSpacing(8, after: header)
        slider.heightAnchor.constraint(equalToConstant: 22).isActive = true
        slider.setAccessibilityIdentifier(scope.menuSliderIdentifier)

        slider.beginAdjustment = { [weak controller] in controller?.beginPersonalisedAdjustment() }
        slider.previewRPM = { [weak self] rpm in
            guard let self else { return }
            target.stringValue = String(localized: "\(rpm.formatted()) RPM")
            slider.usesManualTint = true
        }
        slider.commitRPM = { [weak self] rpm in
            guard let self else { return }
            self.scope.requestFixedRPM(rpm, using: controller)
            updateTarget()
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func update(scope: FanSpeedScope, progressTitle: String?) {
        self.scope = scope
        title.stringValue = scope.title
        title.setAccessibilityValue(scope.currentSpeedLabel)
        current.stringValue = scope.currentSpeedLabel
        current.isHidden = progressTitle != nil
        gauge.fraction = scope.speedFraction
        progress.update(title: progressTitle)
        slider.isEnabled = !controller.isPreparingFanControl && controller.controlAccess.isEnabled
        slider.setAccessibilityLabel(scope.sliderLabel)
        let range = scope.range
        minimum.stringValue = range.lowerBound.formatted()
        maximum.stringValue = range.upperBound.formatted()
        updateTarget()
    }

    private func updateTarget() {
        let setting = scope.target(in: controller)
        queued.isHidden = !setting.queued
        guard !slider.isTrackingMouse else { return }
        slider.minValue = Double(scope.range.lowerBound)
        slider.maxValue = Double(scope.range.upperBound)
        slider.doubleValue = Double(setting.rpm)
        slider.usesManualTint = setting.status == nil && controller.selectedPresetID == nil
        target.stringValue = setting.status ?? String(localized: "\(setting.rpm.formatted()) RPM")
    }
}

@MainActor
private final class MenuFanGauge: NSView {
    private static let size: CGFloat = 60

    var fraction: Double = 0 {
        didSet { if fraction != oldValue { needsDisplay = true } }
    }

    init() {
        super.init(frame: .zero)
        widthAnchor.constraint(equalToConstant: Self.size).isActive = true
        heightAnchor.constraint(equalToConstant: Self.size).isActive = true
        let image = NSImage(systemSymbolName: "fan.fill", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 31, weight: .regular))
        let icon = NSImageView(frame: NSRect(x: 13, y: 13, width: 34, height: 34))
        icon.image = image
        icon.contentTintColor = .labelColor
        icon.setAccessibilityElement(false)
        addSubview(icon)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func draw(_ dirtyRect: NSRect) {
        let center = NSPoint(x: bounds.midX, y: bounds.midY)
        let radius = min(bounds.midX, bounds.midY) - 3.5
        let ring = NSBezierPath(ovalIn: bounds.insetBy(dx: 3.5, dy: 3.5))
        ring.lineWidth = 5.5
        NSColor.systemCyan.withAlphaComponent(0.3).setStroke()
        ring.stroke()
        guard fraction > 0 else { return }
        NSColor.systemCyan.setStroke()
        guard fraction < 1 else {
            ring.stroke()
            return
        }

        let angle = 90 - fraction * 360
        let progress = NSBezierPath()
        progress.appendArc(withCenter: center, radius: radius, startAngle: 90, endAngle: angle, clockwise: true)
        progress.lineWidth = ring.lineWidth
        progress.lineCapStyle = .round
        progress.stroke()
        if let context = NSGraphicsContext.current?.cgContext {
            // Cast the tip's shadow forward, including where it overlaps the start of the ring.
            let radians = angle * .pi / 180
            let tipLength = ring.lineWidth * 2 / radius
            context.saveGState()
            context.addArc(center: center, radius: radius, startAngle: radians,
                           endAngle: radians - tipLength, clockwise: true)
            context.setLineWidth(ring.lineWidth)
            context.replacePathWithStrokedPath()
            context.clip()
            context.setShadow(offset: CGSize(width: sin(radians), height: -cos(radians)),
                              blur: 1.5, color: NSColor.black.withAlphaComponent(0.22).cgColor)
            context.setLineCap(.round)
            context.addArc(center: center, radius: radius, startAngle: min(.pi / 2, radians + tipLength),
                           endAngle: radians, clockwise: true)
            context.strokePath()
            context.restoreGState()
        }
    }
}

@MainActor
final class MenuFanProgressView: NSStackView {
    private let label = NSTextField(labelWithString: "")
    private let indicator = NSProgressIndicator()
    private var title: String?

    init() {
        super.init(frame: .zero)
        orientation = .horizontal
        alignment = .centerY
        spacing = 8
        label.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        label.textColor = .secondaryLabelColor
        label.setAccessibilityElement(false)
        indicator.style = .spinning
        indicator.isIndeterminate = true
        indicator.isDisplayedWhenStopped = false
        indicator.controlSize = .regular
        indicator.widthAnchor.constraint(equalToConstant: 36).isActive = true
        indicator.heightAnchor.constraint(equalToConstant: 36).isActive = true
        addArrangedSubview(label)
        addArrangedSubview(indicator)
        isHidden = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func update(title: String?) {
        guard self.title != title else { return }
        self.title = title
        isHidden = title == nil
        if let title {
            label.stringValue = title
            indicator.setAccessibilityLabel(title)
            indicator.startAnimation(nil)
        } else {
            indicator.stopAnimation(nil)
        }
    }
}

@MainActor
final class MenuBarTemperatureCard: NSView {
    private let name = NSTextField(labelWithString: "")
    private let value = NSTextField(labelWithString: "")
    private let stale = NSImageView()

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 13
        layer?.cornerCurve = .continuous
        heightAnchor.constraint(equalToConstant: 71).isActive = true
        name.font = .systemFont(ofSize: 10, weight: .bold)
        name.textColor = MenuTemperatureStyle.secondaryText
        name.lineBreakMode = .byTruncatingTail
        stale.image = NSImage(systemSymbolName: "clock", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 10, weight: .regular))
        stale.contentTintColor = MenuTemperatureStyle.secondaryText
        stale.toolTip = String(localized: "Showing the last valid temperature")
        let font = NSFont.systemFont(ofSize: 27, weight: .semibold)
        value.font = font.fontDescriptor.withDesign(.rounded).flatMap { NSFont(descriptor: $0, size: 27) } ?? font
        let header = makeMenuStack([name, stale], orientation: .horizontal, spacing: 4)
        let content = makeMenuStack([header, value], spacing: 2)
        addSubview(content)
        content.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            content.topAnchor.constraint(equalTo: topAnchor, constant: 12),
            content.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            content.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -12),
            header.widthAnchor.constraint(lessThanOrEqualTo: content.widthAnchor)
        ])
        setAccessibilityElement(true)
        setAccessibilityRole(.staticText)
        setAccessibilityChildren([])
        updateBackground()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateBackground()
    }

    func update(name: String, reading: MenuTemperaturePresentation, unit: TemperatureUnit) {
        self.name.stringValue = name
        setAccessibilityLabel(name)
        stale.isHidden = !reading.isStale
        if let temperature = reading.temperature {
            value.stringValue = unit.formatted(temperature)
            value.textColor = MenuTemperatureStyle.readingColor(reading.isStale ? nil : temperature)
            let readingLabel = unit.accessibilityValue(temperature)
            setAccessibilityValue(reading.isStale ? String(localized: "\(readingLabel), last known reading") : readingLabel)
        } else {
            value.stringValue = "—"
            value.textColor = MenuTemperatureStyle.secondaryText
            setAccessibilityValue(String(localized: "Temperature unavailable"))
        }
    }

    private func updateBackground() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = MenuTemperatureStyle.background.cgColor
        }
    }
}

@MainActor
func makeMenuStack(
    _ views: [NSView],
    orientation: NSUserInterfaceLayoutOrientation = .vertical,
    spacing: CGFloat
) -> NSStackView {
    let stack = NSStackView(views: views)
    stack.orientation = orientation
    stack.alignment = orientation == .vertical ? .leading : .centerY
    stack.spacing = spacing
    return stack
}

@MainActor
func addMenuRow(_ row: NSView, to stack: NSStackView) {
    stack.addArrangedSubview(row)
    row.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
}
