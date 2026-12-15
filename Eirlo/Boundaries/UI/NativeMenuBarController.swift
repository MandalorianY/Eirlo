import AppKit
import OSLog

@MainActor
final class NativeMenuBarController: NSObject, NSMenuDelegate {
    private let controller: DashboardController
    private let applicationSettings: ApplicationSettingsController
    private let openDashboardAction: () -> Void
    private let statusItem: NSStatusItem
    private let menu = NSMenu()
    private let presetMenuController: NativePresetMenuController
    private let contentItem = NSMenuItem()
    private var temperaturePresentation: MenuBarTemperaturePresentation?
    private weak var menuContent: MenuBarView?
    private var isLiveTemperatureMonitoring = false
    private var isMenuOpen = false
    private var showsIndividualFans = false

    init(
        controller: DashboardController,
        applicationSettings: ApplicationSettingsController,
        openDashboard: @escaping () -> Void
    ) {
        self.controller = controller
        presetMenuController = NativePresetMenuController(controller: controller)
        self.applicationSettings = applicationSettings
        self.openDashboardAction = openDashboard
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        super.init()
        configureStatusItem()

        let startingMenu = NSMenu()
        startingMenu.addItem(withTitle: String(localized: "Starting Eirlo…"), action: nil, keyEquivalent: "")
        startingMenu.addItem(.separator())
        startingMenu.addItem(makeQuitItem())
        statusItem.menu = startingMenu
    }

    func showTelemetry() {
        guard statusItem.menu !== menu else { return }
        presetMenuController.item.isHidden = true
        configureMenu()
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(preferencesDidChange(_:)),
            name: UserDefaults.didChangeNotification,
            object: nil
        )
        applyLiveTemperaturePreference()
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(telemetryDidPublish(_:)),
            name: .menuBarTemperatureDidChange,
            object: controller
        )
    }

    func showPresets() {
        presetMenuController.item.isHidden = false
    }

    func invalidate() {
        NotificationCenter.default.removeObserver(self)
        presetMenuController.invalidate()
        if isLiveTemperatureMonitoring {
            controller.monitorMenuBarTemperature(nil)
            isLiveTemperatureMonitoring = false
        }
        controller.interfaceDidDisappear("menu-bar")
        statusItem.menu = nil
        NSStatusBar.system.removeStatusItem(statusItem)
    }

    func menuWillOpen(_ menu: NSMenu) {
        guard menu === self.menu else { return }
        isMenuOpen = true
        controller.interfaceDidAppear("menu-bar")
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        guard menu === self.menu else { return }
        refreshCheckForUpdatesItem()
        let properties = menu.propertiesToUpdate
        // Shortcut matching only needs the native command items.
        if properties.contains(.propertyItemKeyEquivalent), !properties.contains(.propertyItemImage) {
            return
        }
        if menuContent == nil {
            configureMenuContent()
        }
        presetMenuController.refresh()
        // AppKit also validates closed menus for keyboard equivalents.
        releaseClosedMenuContent()
    }

    func menuDidClose(_ menu: NSMenu) {
        guard menu === self.menu else { return }
        isMenuOpen = false
        controller.interfaceDidDisappear("menu-bar")
        releaseClosedMenuContent()
    }

    private func releaseClosedMenuContent() {
        Task { @MainActor [weak self] in
            guard let self, !isMenuOpen else { return }
            contentItem.view = nil
            menuContent = nil
            if !controller.isInterfaceVisible { await controller.releaseUIResources() }
        }
    }

    func menu(_ menu: NSMenu, willHighlight item: NSMenuItem?) {
        guard menu === self.menu,
              item === presetMenuController.item else { return }
        presetMenuController.refresh()
    }

    private func configureStatusItem() {
        guard let button = statusItem.button else { return }
        let image = NSImage(systemSymbolName: "fan.fill", accessibilityDescription: "Eirlo")
        image?.isTemplate = true
        button.image = image
        button.imagePosition = .imageLeading
        button.setAccessibilityLabel("Eirlo")
    }

    private func applyLiveTemperaturePreference() {
        let shouldShowTemperature = AppPreferences.store.bool(
            forKey: AppPreferenceKey.showsLiveMenuBarTemperature
        )

        isLiveTemperatureMonitoring = shouldShowTemperature
        controller.monitorMenuBarTemperature(
            shouldShowTemperature ? thermalSourceForLiveMenuBar() : nil
        )

        updateStatusItem(showsTemperature: shouldShowTemperature)
    }

    private func updateStatusItem(showsTemperature: Bool) {
        guard let button = statusItem.button else { return }
        let presentation: MenuBarTemperaturePresentation = showsTemperature
            ? .visible(temperature: controller.menuBarTemperature, unit: .saved)
            : .init(title: "", color: nil, accessibilityValue: nil)
        guard presentation != temperaturePresentation else { return }
        temperaturePresentation = presentation

        if let color = presentation.color {
            setStatusItemTitle(presentation.title, color: color, on: button)
        } else {
            button.title = presentation.title
        }
        button.setAccessibilityValue(presentation.accessibilityValue)
    }

    private func setStatusItemTitle(_ title: String, color: NSColor, on button: NSStatusBarButton) {
        button.title = title
        let attributedTitle = NSMutableAttributedString(attributedString: button.attributedTitle)
        attributedTitle.addAttribute(
            .foregroundColor,
            value: color,
            range: NSRange(location: 0, length: attributedTitle.length)
        )
        button.attributedTitle = attributedTitle
    }

    private func thermalSourceForLiveMenuBar() -> ThermalSource {
        guard
            let storedID = AppPreferences.store.string(forKey: AppPreferenceKey.menuBarTemperatureSource),
            let source = ThermalSource(storedID: storedID)
        else { return .smart }
        return source
    }

    @objc nonisolated private func preferencesDidChange(_ notification: Notification) {
        Task { @MainActor [weak self] in
            self?.applyLiveTemperaturePreference()
            self?.menuContent?.refresh()
        }
    }

    @objc private func telemetryDidPublish(_ notification: Notification) {
        guard isLiveTemperatureMonitoring else { return }
        updateStatusItem(showsTemperature: true)
    }

    private func configureMenu() {
        menu.delegate = self
        // AppKit would otherwise re-enable the updater just because it has a target.
        menu.autoenablesItems = false
        menu.minimumWidth = MenuBarView.width

        menu.addItem(contentItem)

        menu.addItem(.separator())
        menu.addItem(presetMenuController.item)
        menu.addItem(makeDashboardItem())
        menu.addItem(makeCheckForUpdatesItem())
        menu.addItem(.separator())
        menu.addItem(makeQuitItem())
        statusItem.menu = menu
    }

    private func configureMenuContent() {
        let content = MenuBarView(
            controller: controller,
            showsIndividualFans: showsIndividualFans,
            fanScopeChanged: { [weak self] isExpanded in
                self?.showsIndividualFans = isExpanded
            }
        )
        menuContent = content
        contentItem.view = content
    }

    private func makeDashboardItem() -> NSMenuItem {
        let item = NSMenuItem(
            title: String(localized: "Open Dashboard"),
            action: #selector(openDashboard(_:)),
            keyEquivalent: "d"
        )
        item.target = self
        item.keyEquivalentModifierMask = [.command]
        item.identifier = NSUserInterfaceItemIdentifier("menubar.openDashboard")
        item.image = menuImage(systemName: "chart.xyaxis.line")
        return item
    }

    private func makeCheckForUpdatesItem() -> NSMenuItem {
        let item = NSMenuItem(
            title: String(localized: "Check for Updates…"),
            action: #selector(checkForUpdates(_:)),
            keyEquivalent: ""
        )
        item.target = self
        item.identifier = NSUserInterfaceItemIdentifier("menubar.checkForUpdates")
        item.image = menuImage(systemName: "arrow.triangle.2.circlepath")
        item.isEnabled = applicationSettings.canCheckForUpdates
        return item
    }

    private func refreshCheckForUpdatesItem() {
        menu.items.first(where: {
            $0.identifier == NSUserInterfaceItemIdentifier("menubar.checkForUpdates")
        })?.isEnabled = applicationSettings.canCheckForUpdates
    }

    private func makeQuitItem() -> NSMenuItem {
        let item = NSMenuItem(
            title: String(localized: "Quit Eirlo"),
            action: #selector(quit(_:)),
            keyEquivalent: "q"
        )
        item.target = self
        item.keyEquivalentModifierMask = [.command]
        item.identifier = NSUserInterfaceItemIdentifier("menubar.quit")
        item.image = menuImage(systemName: "xmark.rectangle")
        return item
    }

    private func menuImage(systemName: String) -> NSImage? {
        guard let image = NSImage(systemSymbolName: systemName, accessibilityDescription: nil) else {
            return nil
        }
        image.isTemplate = true
        image.size = NSSize(width: 16, height: 16)
        return image
    }

    @objc private func openDashboard(_ sender: NSMenuItem) {
        // Present the window after AppKit finishes tracking the status menu.
        DispatchQueue.main.async { [weak self] in
            self?.openDashboardAction()
        }
    }

    @objc private func checkForUpdates(_ sender: NSMenuItem) {
        applicationSettings.checkForUpdates()
    }

    @objc private func quit(_ sender: NSMenuItem) {
        NSApplication.shared.terminate(nil)
    }
}

struct MenuBarTemperaturePresentation: Equatable {
    let title: String
    let color: NSColor?
    let accessibilityValue: String?

    static func visible(temperature: Double?, unit: TemperatureUnit) -> Self {
        guard let temperature else {
            return Self(title: "—", color: .secondaryLabelColor, accessibilityValue: String(localized: "Temperature unavailable"))
        }
        return Self(
            title: unit.formatted(temperature),
            color: EirloTheme.nativeTemperatureColor(temperature),
            accessibilityValue: unit.accessibilityValue(temperature)
        )
    }
}
