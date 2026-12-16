import SwiftUI

struct CoolingPresetMenu: View {
    @Environment(DashboardController.self) private var controller
    let applyPreset: (UUID?) async -> Void

    var body: some View {
        let profileName = controller.appliedPreset?.displayName ?? String(localized: "Personalised")
        Menu {
            Toggle("Personalised", isOn: presetSelection(nil))
                .disabled(!controller.controlAccess.isEnabled || controller.personalisedProfiles.isEmpty)

            ForEach(controller.presets) { preset in
                Toggle(preset.displayName, isOn: presetSelection(preset.id))
                    .disabled(!controller.controlAccess.permitsPreset(preset.kind))
            }

            let savedPresets = controller.presets.filter { !$0.isBuiltIn }
            if !savedPresets.isEmpty {
                Divider()
                Menu("Delete saved profile") {
                    ForEach(savedPresets) { preset in
                        Button(preset.displayName, role: .destructive) {
                            controller.deletePreset(preset)
                        }
                    }
                }
            }
        } label: {
            Text(profileName)
                .lineLimit(1)
                .frame(maxWidth: 180)
        }
        .help(controller.controlAccess.isEnabled
              ? "Choose a profile to apply it immediately."
              : "Only System is available until you enable fan control in Overview.")
        .accessibilityLabel("Cooling profile")
        .accessibilityValue(profileName)
        .accessibilityIdentifier("curve.preset")
    }

    private func presetSelection(_ id: UUID?) -> Binding<Bool> {
        Binding {
            controller.appliedPreset?.id == id
        } set: { _ in
            Task { await applyPreset(id) }
        }
    }
}

struct CurveSavePresetButton: View {
    let savePreset: (String) async -> Void
    @State private var showsNameField = false
    @State private var name = String(localized: "My curve")

    var body: some View {
        Button("Save profile") {
            showsNameField = true
        }
        .keyboardShortcut("s", modifiers: .command)
        .accessibilityIdentifier("preset.save")
        .popover(isPresented: $showsNameField, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 12) {
                Text("Save curve as a profile")
                    .font(.headline)
                TextField("Profile name", text: $name)
                    .textFieldStyle(.roundedBorder)
                    .accessibilityIdentifier("preset.name")
                    .onSubmit(save)
                Text("Saving also applies these settings to your fans.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                HStack {
                    Spacer()
                    Button("Cancel") { showsNameField = false }
                    Button("Apply and save", action: save)
                        .buttonStyle(.borderedProminent)
                        .disabled(trimmedName.isEmpty)
                }
            }
            .padding(16)
            .frame(width: 315)
        }
    }

    private var trimmedName: String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func save() {
        let presetName = trimmedName
        guard !presetName.isEmpty else { return }
        showsNameField = false
        name = String(localized: "My curve")
        Task { await savePreset(presetName) }
    }
}
