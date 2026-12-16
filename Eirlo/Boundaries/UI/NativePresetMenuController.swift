import AppKit

@MainActor
final class NativePresetMenuController: NSObject, NSMenuDelegate {
    private struct PresetMenuEntry: Equatable {
        let id: UUID
        let name: String
        let symbol: String
    }

    let item = NSMenuItem(title: String(localized: "Profile"), action: nil, keyEquivalent: "")
    private let controller: DashboardController
    private let presetMenu = NSMenu(title: String(localized: "Profile"))
    private var renderedPresetMenuEntries: [PresetMenuEntry] = []

    init(controller: DashboardController) {
        self.controller = controller
        super.init()
        item.identifier = NSUserInterfaceItemIdentifier("menubar.preset")
        item.image = menuImage(systemName: "slider.horizontal.3")
        presetMenu.autoenablesItems = false
        presetMenu.delegate = self
        item.submenu = presetMenu
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(controlSelectionDidChange(_:)),
            name: .dashboardControlSelectionDidChange,
            object: controller
        )
    }

    func invalidate() {
        NotificationCenter.default.removeObserver(self)
    }

    func refresh() {
        if item.submenu == nil {
            item.submenu = presetMenu
        }
        rebuildPresetMenuIfNeeded()
    }

    func menu(_ menu: NSMenu, willHighlight item: NSMenuItem?) {
        for candidate in menu.items {
            (candidate.view as? PresetMenuRowView)?.setHighlighted(candidate === item)
        }
    }

    private func rebuildPresetMenuIfNeeded() {
        guard let presetMenu = item.submenu else { return }

        updatePresetSummary()
        let entries = controller.presets.map {
            PresetMenuEntry(id: $0.id, name: $0.name, symbol: $0.symbol)
        }
        guard entries != renderedPresetMenuEntries || presetMenu.items.isEmpty else {
            updatePresetMenuSelection()
            return
        }

        renderedPresetMenuEntries = entries
        presetMenu.removeAllItems()

        let personalisedItem = NSMenuItem(title: String(localized: "Personalised"), action: nil, keyEquivalent: "")
        personalisedItem.identifier = NSUserInterfaceItemIdentifier("menubar.preset.personalised")
        personalisedItem.representedObject = "personalised"
        personalisedItem.view = PresetMenuRowView(
            title: String(localized: "Personalised"),
            accessibilityIdentifier: "menubar.preset.option.Personalised",
            systemImageName: "slider.horizontal.3",
            isSelected: controller.selectedPresetID == nil,
            onClick: { [weak self] in
                self?.controller.requestPersonalised()
            }
        )
        presetMenu.addItem(personalisedItem)

        for preset in controller.presets {
            let item = NSMenuItem(title: preset.displayName, action: nil, keyEquivalent: "")
            item.representedObject = preset.id.uuidString
            item.identifier = NSUserInterfaceItemIdentifier("menubar.preset.\(preset.id.uuidString)")
            item.view = PresetMenuRowView(
                title: preset.displayName,
                accessibilityIdentifier: "menubar.preset.option.\(preset.name)",
                systemImageName: preset.symbol,
                isSelected: controller.selectedPresetID == preset.id,
                onClick: { [weak self] in
                    self?.controller.requestPreset(preset.id)
                }
            )
            presetMenu.addItem(item)
        }
        updatePresetMenuSelection()
    }

    private func updatePresetSummary() {
        item.isHidden = controller.isPreparingFanControl || !controller.telemetry.hasFans
        let presetTitle = String(localized: "Profile: \(controller.selectedPresetName)")
        item.title = presetTitle
        item.setAccessibilityLabel(presetTitle)
        item.image = menuImage(
            systemName: controller.selectedPreset?.symbol ?? "slider.horizontal.3"
        )
    }

    @objc private func controlSelectionDidChange(_ notification: Notification) {
        updatePresetSummary()
        updatePresetMenuSelection()
    }

    private func updatePresetMenuSelection() {
        guard let presetMenu = item.submenu else { return }

        for item in presetMenu.items {
            if item.identifier == NSUserInterfaceItemIdentifier("menubar.preset.personalised") {
                item.title = String(localized: "Personalised")
                item.isEnabled = controller.controlAccess.isEnabled && !controller.personalisedProfiles.isEmpty
                if let row = item.view as? PresetMenuRowView {
                    row.isEnabled = item.isEnabled
                    row.updateTitle(String(localized: "Personalised"))
                    row.updateSelection(controller.selectedPresetID == nil)
                }
                continue
            }

            guard
                let presetIDString = item.representedObject as? String,
                let presetID = UUID(uuidString: presetIDString),
                let row = item.view as? PresetMenuRowView
            else { continue }

            let preset = controller.presets.first { $0.id == presetID }
            item.isEnabled = preset.map { controller.controlAccess.permitsPreset($0.kind) } ?? false
            row.isEnabled = item.isEnabled
            row.updateSelection(controller.selectedPresetID == presetID)
        }
    }

    private func menuImage(systemName: String) -> NSImage? {
        guard let image = NSImage(systemSymbolName: systemName, accessibilityDescription: nil) else {
            return nil
        }
        image.isTemplate = true
        image.size = NSSize(width: 16, height: 16)
        return image
    }
}
