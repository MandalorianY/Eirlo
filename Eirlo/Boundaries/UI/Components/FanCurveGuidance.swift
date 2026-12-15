import SwiftUI

struct CoolingPresetMenu: View {
    @Environment(DashboardController.self) private var controller
    let applyPreset: (UUID?) async -> Void

    var body: some View {
        let profileName = controller.appliedPreset?.name ?? String(localized: "Personalised")
        Menu {
            Toggle("Personalised", isOn: presetSelection(nil))
                .disabled(controller.personalisedProfiles.isEmpty)

            ForEach(controller.presets) { preset in
                Toggle(preset.name, isOn: presetSelection(preset.id))
            }

            let savedPresets = controller.presets.filter { !$0.isBuiltIn }
            if !savedPresets.isEmpty {
                Divider()
                Menu("Delete saved preset") {
                    ForEach(savedPresets) { preset in
                        Button(preset.name, role: .destructive) {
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
        .help("Choose a preset to apply it immediately.")
        .accessibilityLabel("Cooling preset")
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
    @State private var name = "My curve"

    var body: some View {
        Button("Save preset") {
            showsNameField = true
        }
        .keyboardShortcut("s", modifiers: .command)
        .accessibilityIdentifier("preset.save")
        .popover(isPresented: $showsNameField, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 12) {
                Text("Save curve preset")
                    .font(.headline)
                TextField("Preset name", text: $name)
                    .textFieldStyle(.roundedBorder)
                    .accessibilityIdentifier("preset.name")
                    .onSubmit(save)
                Text("Saving also applies the current curve settings.")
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
        name = "My curve"
        Task { await savePreset(presetName) }
    }
}
