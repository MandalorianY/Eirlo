import AppKit
import Observation

@MainActor
final class MenuBarView: NSView {
    static let width: CGFloat = 340
    private static let padding: CGFloat = 16

    private let controller: DashboardController
    private let fanScopeChanged: (Bool) -> Void
    private var showsIndividualFans: Bool
    private var observationRevision = 0

    private let content = makeMenuStack([], spacing: 16)
    private let temperatureGrid = makeMenuStack([], spacing: 10)
    private let fanSection = makeMenuStack([], spacing: 10)
    private let fanRows = makeMenuStack([], spacing: 16)
    private let emptyFanSection = makeMenuStack([], orientation: .horizontal, spacing: 8)
    private let unavailable = NSTextField(labelWithString: "")
    private let emptyProgress = MenuFanProgressView()
    private let disclosure = NSButton()
    private let setup = NSButton()
    private let helperMessage = NSTextField(wrappingLabelWithString: HardwareControlAccess.localHelperMessage)
    private let warning = NSTextField(wrappingLabelWithString: "")
    private var fanIDs: [String] = []
    private var temperatureCards: [MenuBarTemperatureCard] = []

    init(
        controller: DashboardController,
        showsIndividualFans: Bool,
        fanScopeChanged: @escaping (Bool) -> Void
    ) {
        self.controller = controller
        self.showsIndividualFans = showsIndividualFans
        self.fanScopeChanged = fanScopeChanged
        super.init(frame: NSRect(x: 0, y: 0, width: Self.width, height: 0))

        addSubview(content)
        content.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            content.topAnchor.constraint(equalTo: topAnchor, constant: Self.padding),
            content.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Self.padding),
            content.widthAnchor.constraint(equalToConstant: Self.width - 2 * Self.padding)
        ])

        [temperatureGrid, fanSection, setup, helperMessage, warning].forEach {
            addMenuRow($0, to: content)
        }
        [fanRows, emptyFanSection, disclosure].forEach { addMenuRow($0, to: fanSection) }
        [unavailable, NSView(), emptyProgress].forEach(emptyFanSection.addArrangedSubview)

        unavailable.font = .systemFont(ofSize: NSFont.systemFontSize)
        unavailable.textColor = .secondaryLabelColor
        disclosure.isBordered = false
        disclosure.alignment = .left
        disclosure.font = .systemFont(ofSize: NSFont.systemFontSize)
        disclosure.contentTintColor = .secondaryLabelColor
        disclosure.imagePosition = .imageLeading
        disclosure.title = String(localized: "Individual fan controls")
        disclosure.setAccessibilityLabel(disclosure.title)
        disclosure.target = self
        disclosure.action = #selector(toggleFanScope)
        disclosure.setAccessibilityIdentifier("menubar.fans.individual")
        disclosure.heightAnchor.constraint(equalToConstant: 24).isActive = true

        setup.bezelStyle = .rounded
        setup.bezelColor = .systemCyan
        setup.target = self
        setup.action = #selector(requestControlAccess)
        setup.setAccessibilityIdentifier("menubar.enableControl")
        setup.image = NSImage(systemSymbolName: "lock.open.fill", accessibilityDescription: nil)
        setup.imagePosition = .imageLeading

        helperMessage.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        helperMessage.textColor = .secondaryLabelColor
        warning.font = helperMessage.font
        warning.textColor = .systemOrange

        refresh()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    func refresh() {
        observationRevision += 1
        let revision = observationRevision
        withObservationTracking {
            update()
        } onChange: { [weak self] in
            Task { @MainActor in
                guard let self, self.observationRevision == revision else { return }
                self.refresh()
            }
        }
    }

    private func update() {
        let preferences = AppPreferences.store
        let sources = preferences.string(forKey: AppPreferenceKey.menuTemperatureSources)
            .map(MenuTemperaturePreferences.sources(from:)) ?? MenuTemperaturePreferences.defaultSources
        if temperatureCards.count != sources.count {
            temperatureGrid.arrangedSubviews.forEach { $0.removeFromSuperview() }
            temperatureCards = sources.map { _ in MenuBarTemperatureCard() }
            for index in stride(from: 0, to: sources.count, by: 2) {
                let other = index + 1 < sources.count ? temperatureCards[index + 1] : NSView()
                let row = makeMenuStack([temperatureCards[index], other], orientation: .horizontal, spacing: 10)
                row.distribution = .fillEqually
                addMenuRow(row, to: temperatureGrid)
            }
        }
        let unit = TemperatureUnit.saved
        for (card, source) in zip(temperatureCards, sources) {
            card.update(
                name: controller.menuTemperatureTitle(for: source),
                reading: controller.menuTemperaturePresentation(for: source),
                unit: unit
            )
        }

        updateFans()
        let access = controller.controlAccess
        setup.title = access.setupActionTitle
        setup.isHidden = !controller.telemetry.hasFans || !access.offersSetup
        setup.isEnabled = !controller.isPreparingFanControl
        helperMessage.isHidden = !controller.telemetry.hasFans || access != .localHelperUnavailable
        warning.stringValue = controller.criticalWarningMessage ?? ""
        warning.isHidden = warning.stringValue.isEmpty

        let height = ceil(content.fittingSize.height) + 2 * Self.padding
        if frame.height != height {
            setFrameSize(NSSize(width: Self.width, height: height))
        }
    }

    private func updateFans() {
        let fans = controller.telemetry.fans
        let sharedRange = Fan.sharedRPMRange(for: fans).flatMap { $0.lowerBound < $0.upperBound ? $0 : nil }
        let scopes: [FanSpeedScope]
        if let sharedRange, !showsIndividualFans {
            scopes = [.all(fans, range: sharedRange)]
        } else {
            scopes = fans.map(FanSpeedScope.fan)
        }
        let ids = scopes.map(\.menuSliderIdentifier)
        if ids != fanIDs {
            fanIDs = ids
            fanRows.arrangedSubviews.forEach { $0.removeFromSuperview() }
            for scope in scopes {
                addMenuRow(MenuFanRowView(scope: scope, controller: controller), to: fanRows)
            }
        }
        let progress = controller.fanControlProgressTitle
        for (index, pair) in zip(fanRows.arrangedSubviews, scopes).enumerated() {
            (pair.0 as? MenuFanRowView)?.update(scope: pair.1, progressTitle: index == 0 ? progress : nil)
        }

        disclosure.isHidden = sharedRange == nil
        disclosure.isEnabled = !controller.isPreparingFanControl
        disclosure.image = NSImage(
            systemSymbolName: showsIndividualFans ? "chevron.down" : "chevron.right",
            accessibilityDescription: nil
        )
        disclosure.setAccessibilityValue(showsIndividualFans ? String(localized: "Expanded") : String(localized: "Collapsed"))
        fanRows.isHidden = fans.isEmpty
        unavailable.stringValue = controller.issue == .fanTelemetryUnavailable
            ? String(localized: "Fan readings are unavailable") : String(localized: "No fans detected")
        unavailable.isHidden = controller.isPreparingFanControl
        emptyProgress.update(title: fans.isEmpty ? progress : nil)
        emptyFanSection.isHidden = !fans.isEmpty || (unavailable.isHidden && progress == nil)
    }

    @objc private func toggleFanScope() {
        showsIndividualFans.toggle()
        fanScopeChanged(showsIndividualFans)
        refresh()
    }

    @objc private func requestControlAccess() {
        Task { await controller.requestControlAccess() }
    }
}
