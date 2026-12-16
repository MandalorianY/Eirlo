import SwiftUI

struct PresetTile: View {
    let preset: Preset
    let isSelected: Bool
    let action: () -> Void
    var deleteAction: (() -> Void)?

    var body: some View {
        HStack(spacing: 4) {
            Button(action: action) {
                HStack(spacing: 10) {
                    Image(systemName: preset.symbol)
                        .font(.body.weight(.semibold))
                        .frame(width: 28, height: 28)
                        .background(tint.opacity(0.15), in: Circle())
                        .foregroundStyle(tint)
                    Text(preset.displayName)
                        .font(.subheadline.weight(.semibold))
                    Spacer(minLength: 0)
                    if isSelected {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(tint)
                    }
                }
                .padding(12)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(isSelected ? .isSelected : [])
            .accessibilityIdentifier("preset.\(preset.name.lowercased())")

            if let deleteAction {
                Button(role: .destructive, action: deleteAction) {
                    Image(systemName: "trash")
                        .frame(width: 28, height: 28)
                }
                .buttonStyle(.plain)
                .help("Delete \(preset.displayName)")
                .accessibilityLabel("Delete \(preset.displayName) profile")
                .accessibilityIdentifier("preset.delete.\(preset.id.uuidString)")
            }
        }
        .background(
            isSelected ? tint.opacity(0.1) : Color.secondary.opacity(0.06),
            in: RoundedRectangle(cornerRadius: 13, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .stroke(isSelected ? tint.opacity(0.5) : .clear, lineWidth: 1)
        }
    }

    private var tint: Color {
        EirloTheme.color(named: preset.colorName)
    }
}

struct PersonalisedPresetTile: View {
    let isSelected: Bool
    let summary: String
    var isEnabled = true
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: "slider.horizontal.3")
                    .font(.body.weight(.semibold))
                    .frame(width: 28, height: 28)
                    .background(Color.blue.opacity(0.15), in: Circle())
                    .foregroundStyle(.blue)
                Text("Personalised")
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                Spacer(minLength: 0)
                if isSelected {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(.blue)
                }
            }
            .padding(12)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .frame(minWidth: 180)
        .disabled(!isEnabled)
        .help(summary)
        .accessibilityValue(summary)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier("preset.personalised")
        .background(
            isSelected ? Color.blue.opacity(0.1) : Color.secondary.opacity(0.06),
            in: RoundedRectangle(cornerRadius: 13, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .stroke(isSelected ? Color.blue.opacity(0.5) : .clear, lineWidth: 1)
        }
    }
}
