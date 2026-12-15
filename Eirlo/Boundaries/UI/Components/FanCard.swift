import SwiftUI

struct FanCard: View {
    private enum ControlSelection: Hashable {
        case mode(FanModeKind)
        case preset(UUID)
    }

    @Environment(DashboardController.self) private var controller
    let fan: Fan

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text(fan.displayName)
                    .font(.headline)
                Spacer(minLength: 0)
                Picker("\(fan.displayName) mode", selection: selection) {
                    Text("System").tag(ControlSelection.mode(.automatic))
                    Text("Fixed RPM").tag(ControlSelection.mode(.fixed))
                    Text("Custom curve").tag(ControlSelection.mode(.curve))
                    ForEach(availablePresets) { preset in
                        Text(preset.displayName).tag(ControlSelection.preset(preset.id))
                    }
                }
                .pickerStyle(.menu)
                .labelsHidden()
                .controlSize(.small)
                .disabled(!controller.controlAccess.isEnabled || controller.isApplyingProfile)
                .accessibilityIdentifier("fan.\(fan.id).mode")
            }

            HStack(spacing: 10) {
                FanSpeedGauge(speedFraction: fan.speedFraction)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Current")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text("\(fan.currentRPM.formatted()) RPM")
                        .font(.subheadline.weight(.semibold).monospacedDigit())
                }
            }

            FanSpeedSlider(
                scope: .fan(fan),
                accessibilityIdentifier: "fan.\(fan.id).speed"
            )
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardSurface(padding: 12)
    }

    private var availablePresets: [Preset] {
        controller.presets.filter { preset in
            preset.kind != .system && preset.profiles.contains { $0.fanID == fan.id }
        }
    }

    private var selection: Binding<ControlSelection> {
        Binding {
            if let preset = controller.appliedPreset(for: fan), preset.kind != .system {
                return .preset(preset.id)
            }
            return .mode(fan.mode)
        } set: { selection in
            switch selection {
            case .preset(let id):
                controller.requestPreset(id, for: fan.id)
            case .mode(.fixed):
                controller.requestFixedRPM(fan.currentRPM, for: fan.id)
            case .mode(let mode):
                Task { await controller.setMode(mode, for: fan.id) }
            }
        }
    }
}
