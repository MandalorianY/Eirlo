import AppKit
#if EIRLO_DASHBOARD_PROCESS
import SwiftUI
#endif

enum FanSpeedScope {
    case fan(Fan)
    case all([Fan], range: ClosedRange<Int>)

    var title: String {
        switch self {
        case .fan(let fan): fan.displayName
        case .all(let fans, _): fans.count == 2 ? String(localized: "Both fans") : String(localized: "All fans")
        }
    }

    var menuTitle: String? {
        guard case .fan(let fan) = self else { return nil }
        switch fan.name {
        case "Fan": return nil
        case "Left fan": return String(localized: "Left")
        case "Right fan": return String(localized: "Right")
        default: return fan.displayName
        }
    }

    var sliderLabel: String {
        switch self {
        case .fan(let fan): String(localized: "\(fan.displayName) target speed")
        case .all(let fans, _):
            fans.count == 2 ? String(localized: "Target speed for both fans") : String(localized: "Target speed for all fans")
        }
    }

    var fans: [Fan] {
        switch self {
        case .fan(let fan): [fan]
        case .all(let fans, _): fans
        }
    }

    var range: ClosedRange<Int> {
        switch self {
        case .fan(let fan): fan.minimumRPM...fan.maximumRPM
        case .all(_, let range): range
        }
    }

    var currentRPM: Int {
        let fans = self.fans
        let sum = fans.reduce(0.0) { $0 + Double($1.currentRPM) }
        return Int((sum / Double(max(1, fans.count))).rounded())
    }

    var speedFraction: Double {
        let fans = self.fans
        return fans.reduce(0.0) { $0 + $1.speedFraction } / Double(max(1, fans.count))
    }

    var currentSpeedLabel: String {
        switch self {
        case .fan(let fan): String(localized: "Current \(fan.currentRPM.formatted()) RPM")
        case .all: String(localized: "Current average \(currentRPM.formatted()) RPM")
        }
    }

    var menuSliderIdentifier: String {
        switch self {
        case .fan(let fan): "menubar.fan.\(fan.id).speed"
        case .all: "menubar.fans.speed"
        }
    }

    @MainActor
    func target(in controller: DashboardController) -> (rpm: Int, status: String?, queued: Bool) {
        let fans = self.fans
        let requests = fans.map { controller.requestedFanSetting(for: $0.id) }
        let targets = zip(fans, requests).map { fan, request in
            request ?? DashboardController.RequestedFanSetting(mode: fan.mode, targetRPM: fan.targetRPM)
        }
        let commonTarget = targets.first.flatMap { first in
            targets.allSatisfy { $0 == first } ? first.targetRPM : nil
        }
        let status: String? = if targets.allSatisfy({ $0.mode == .automatic }) {
            fans.allSatisfy { $0.mode == .automatic } ? String(localized: "System controlled") : String(localized: "Returning control to macOS…")
        } else if commonTarget == nil {
            String(localized: "Different settings")
        } else {
            nil
        }
        return (
            clamped(commonTarget ?? currentRPM),
            status,
            controller.isRestoringFanControl && requests.contains { $0 != nil }
        )
    }

    func clamped(_ rpm: Int) -> Int {
        min(max(rpm, range.lowerBound), range.upperBound)
    }

    @MainActor
    func requestFixedRPM(_ rpm: Int, using controller: DashboardController) {
        switch self {
        case .fan(let fan): controller.requestFixedRPM(rpm, for: fan.id)
        case .all: controller.requestFixedRPMForAllFans(rpm)
        }
    }
}

#if EIRLO_DASHBOARD_PROCESS
struct FanSpeedGauge: View {
    static let diameter: CGFloat = 60
    let speedFraction: Double

    var body: some View {
        Gauge(value: speedFraction) {
            Image(systemName: "fan.fill")
        }
        .gaugeStyle(.accessoryCircularCapacity)
        .tint(.cyan)
        .frame(width: Self.diameter, height: Self.diameter)
        .transaction { $0.disablesAnimations = true }
        .accessibilityHidden(true)
    }
}

struct FanSpeedSlider: View {
    @Environment(DashboardController.self) private var controller
    let scope: FanSpeedScope
    let accessibilityIdentifier: String

    @State private var dragRPM: Double?
    @FocusState private var isFocused: Bool

    var body: some View {
        let target = scope.target(in: controller)
        let displayedRPM = dragRPM ?? Double(target.rpm)
        let status = dragRPM == nil ? target.status : nil
        let usesManualTint = dragRPM != nil || (status == nil && controller.selectedPresetID == nil)

        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Spacer()
                if target.queued {
                    Text("Change queued")
                        .foregroundStyle(.secondary)
                }
                Text(status ?? String(localized: "\(Int(displayedRPM).formatted()) RPM"))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            .font(.caption)

            Slider(
                value: Binding(
                    get: { dragRPM ?? Double(target.rpm) },
                    set: { value in
                        let value = Double(scope.clamped(Int(value.rounded())))
                        guard value != (dragRPM ?? Double(target.rpm)) else { return }
                        if dragRPM != nil {
                            dragRPM = value
                        } else {
                            scope.requestFixedRPM(Int(value), using: controller)
                        }
                    }
                ),
                in: Double(scope.range.lowerBound)...Double(scope.range.upperBound)
            ) { editing in
                if editing {
                    dragRPM = displayedRPM
                    isFocused = true
                    controller.beginPersonalisedAdjustment()
                } else {
                    commitDrag()
                }
            }
            // Explicit blue avoids the cyan substitution in vibrant menus.
            .tint(usesManualTint ? Color(red: 0, green: 0.478, blue: 1) : .gray)
            .environment(\.appearsActive, true)
            .focusable(interactions: .edit)
            .focused($isFocused)
            // The native focus ring can stay at the old thumb position when telemetry moves it.
            .focusEffectDisabled()
            .onKeyPress(keys: [.leftArrow, .rightArrow]) { press in
                let step = press.key == .rightArrow ? 1 : -1
                let rpm = scope.clamped(Int(displayedRPM) + step)
                if rpm != Int(displayedRPM) {
                    scope.requestFixedRPM(rpm, using: controller)
                }
                return .handled
            }
            .disabled(!controller.controlAccess.isEnabled)
            .accessibilityLabel(scope.sliderLabel)
            .accessibilityHint("Adjusting the target sets a fixed speed and switches to Personalised control")
            .accessibilityIdentifier(accessibilityIdentifier)
            .onDisappear(perform: commitDrag)

            HStack {
                Text(scope.range.lowerBound.formatted())
                Spacer()
                Text(scope.range.upperBound.formatted())
            }
            .font(.caption2.monospacedDigit())
            .foregroundStyle(.secondary)
        }
    }

    private func commitDrag() {
        guard let dragRPM else { return }
        self.dragRPM = nil
        scope.requestFixedRPM(Int(dragRPM), using: controller)
    }
}

#endif

@MainActor
final class NativeFanSpeedSlider: NSSlider {
    var beginAdjustment: (() -> Void)?
    var previewRPM: ((Int) -> Void)?
    var commitRPM: ((Int) -> Void)?

    private(set) var isTrackingMouse = false

    var usesManualTint: Bool {
        get { (cell as? FanSpeedSliderCell)?.usesManualTint == true }
        set {
            guard let cell = cell as? FanSpeedSliderCell, newValue != cell.usesManualTint else { return }
            cell.usesManualTint = newValue
            needsDisplay = true
        }
    }

    init() {
        super.init(frame: .zero)
        cell = FanSpeedSliderCell()
        isContinuous = true
        focusRingType = .none
        target = self
        action = #selector(sliderDidChange(_:))
        setAccessibilityHelp(String(localized: "Adjusting the target sets a fixed speed and switches to Personalised control"))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        guard isEnabled else { return }
        window?.makeFirstResponder(self)
        isTrackingMouse = true
        beginAdjustment?()
        previewRPM?(roundedRPM)
        needsDisplay = true
        super.mouseDown(with: event)
        isTrackingMouse = false
        needsDisplay = true
        let rpm = roundedRPM
        doubleValue = Double(rpm)
        commitRPM?(rpm)
    }

    override func keyDown(with event: NSEvent) {
        switch event.charactersIgnoringModifiers?.unicodeScalars.first?.value {
        case UInt32(NSLeftArrowFunctionKey): _ = adjust(by: -1)
        case UInt32(NSRightArrowFunctionKey): _ = adjust(by: 1)
        default: super.keyDown(with: event)
        }
    }

    override func accessibilityPerformIncrement() -> Bool { adjust(by: 1) }

    override func accessibilityPerformDecrement() -> Bool { adjust(by: -1) }

    private var roundedRPM: Int { Int(doubleValue.rounded()) }

    @objc private func sliderDidChange(_ sender: NSSlider) {
        if isTrackingMouse {
            // AppKit normally invalidates only the standard thumb's drawing area.
            needsDisplay = true
            previewRPM?(roundedRPM)
        } else {
            commitRPM?(roundedRPM)
        }
    }

    private func adjust(by step: Int) -> Bool {
        guard isEnabled else { return false }
        let oldRPM = roundedRPM
        let rpm = min(Int(maxValue), max(Int(minValue), oldRPM + step))
        if oldRPM != rpm {
            doubleValue = Double(rpm)
            commitRPM?(rpm)
        }
        return true
    }
}

@MainActor
private final class FanSpeedSliderCell: NSSliderCell {
    var usesManualTint = false

    override func drawBar(inside rect: NSRect, flipped: Bool) {
        let track = NSRect(x: rect.minX, y: rect.midY - 3, width: rect.width, height: 6)
        NSColor.labelColor.withAlphaComponent(0.13).setFill()
        NSBezierPath(roundedRect: track, xRadius: 3, yRadius: 3).fill()

        let fraction = maxValue > minValue ? (doubleValue - minValue) / (maxValue - minValue) : 0
        let fillWidth = track.width * min(1, max(0, fraction))
        guard fillWidth > 0 else { return }
        let filledTrack = NSRect(x: track.minX, y: track.minY, width: fillWidth, height: track.height)
        let tint = usesManualTint
            ? NSColor(srgbRed: 0, green: 0.478, blue: 1, alpha: 1)
            : NSColor.labelColor.withAlphaComponent(0.4)
        tint.withAlphaComponent(isEnabled ? tint.alphaComponent : 0.18).setFill()
        NSBezierPath(roundedRect: filledTrack, xRadius: 3, yRadius: 3).fill()
    }

    override func drawKnob(_ rect: NSRect) {
        let isPressed = (controlView as? NativeFanSpeedSlider)?.isTrackingMouse == true
        let width: CGFloat = isPressed ? 26 : 20
        let height: CGFloat = isPressed ? 21 : 16
        let knob = NSRect(x: rect.midX - width / 2, y: rect.midY - height / 2, width: width, height: height)
        let capsule = NSBezierPath(roundedRect: knob, xRadius: height / 2, yRadius: height / 2)

        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        let shadow = NSShadow()
        shadow.shadowOffset = NSSize(width: 0, height: isPressed ? -3 : -1)
        shadow.shadowBlurRadius = isPressed ? 7 : 4
        shadow.shadowColor = NSColor.black.withAlphaComponent(isPressed ? 0.23 : 0.16)
        shadow.set()

        if isPressed {
            // Keep the track visible through the thumb while the pointer is held down.
            NSColor.controlBackgroundColor.withAlphaComponent(0.14).setFill()
            capsule.fill()
            NSColor.labelColor.withAlphaComponent(0.28).setStroke()
            capsule.lineWidth = 0.75
            capsule.stroke()

            let inset = knob.insetBy(dx: 0.75, dy: 0.75)
            let rim = NSBezierPath(roundedRect: inset, xRadius: inset.height / 2, yRadius: inset.height / 2)
            NSColor.white.withAlphaComponent(0.65).setStroke()
            rim.lineWidth = 0.65
            rim.stroke()
        } else {
            NSColor.white.withAlphaComponent(isEnabled ? 1 : 0.6).setFill()
            capsule.fill()
        }
    }
}
