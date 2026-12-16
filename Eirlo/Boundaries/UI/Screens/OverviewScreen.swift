import SwiftUI

struct OverviewScreen: View {
    var body: some View {
        GeometryReader { geometry in
            let availableWidth = max(0, geometry.size.width)
            let sensorsWidth = min(availableWidth, min(400, max(300, availableWidth * 0.38)))
            let overviewWidth = max(0, availableWidth - sensorsWidth - 1)

            HStack(spacing: 0) {
                OverviewContentPane()
                    .frame(width: overviewWidth)

                Divider()

                SensorsPane()
                    .frame(width: sensorsWidth)
            }
            .frame(width: geometry.size.width, alignment: .leading)
        }
        .background(OverviewBackground())
        .navigationTitle("Overview")
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("screen.overview")
    }
}

private struct OverviewContentPane: View {
    @Environment(DashboardController.self) private var controller
    @State private var showsGuide = false

    var body: some View {
        DashboardPage {
            OverviewHeader()
            OverviewControlAccess(showsGuide: $showsGuide)
            OverviewIssueSection()
            OverviewCoolingSection()
            if controller.telemetry.hasFans {
                OverviewPresetSection()
            }
        }
        .sheet(isPresented: $showsGuide) { QuickStartGuide(startAtSetup: true) }
    }
}

private struct OverviewHeader: View {
    var body: some View {
        HStack {
            DashboardPageTitle("Thermal overview")
                .accessibilityIdentifier("overview.title")
            Spacer()
        }
    }
}

private struct OverviewControlAccess: View {
    @Binding var showsGuide: Bool
    @Environment(DashboardController.self) private var controller

    var body: some View {
        if let title = controller.fanControlProgressTitle {
            FanControlProgress(title: title)
                .font(.callout)
        } else if controller.telemetry.hasFans, controller.controlAccess.offersSetup {
            let requiresApproval = controller.controlAccess == .requiresApproval
            VStack(alignment: .leading, spacing: 10) {
                Label("Fan control setup", systemImage: "fan")
                    .font(.headline)
                    .accessibilityAddTraits(.isHeader)
                Text(requiresApproval
                     ? HardwareControlAccess.approvalMessage
                     : String(localized: "Enable fan control to use cooling profiles, fixed speeds, and custom curves."))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack {
                    Button(controller.controlAccess.setupActionTitle) {
                        Task { await controller.requestControlAccess() }
                    }
                    .buttonStyle(.borderedProminent)
                    .accessibilityIdentifier("overview.enableControl")
                    Button("Show me how") { showsGuide = true }
                        .accessibilityIdentifier("overview.setupGuide")
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .cardSurface()
        } else if controller.telemetry.hasFans, controller.controlAccess == .localHelperUnavailable {
            Label(HardwareControlAccess.localHelperMessage, systemImage: "fan")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        } else if !controller.telemetry.hasFans,
                  controller.issue == .fanTelemetryUnavailable || !controller.telemetry.sensors.isEmpty {
            Label(
                controller.issue == .fanTelemetryUnavailable
                    ? "Fan readings are unavailable" : "No fans detected",
                systemImage: "fan.slash"
            )
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

private struct OverviewPresetSection: View {
    @Environment(DashboardController.self) private var controller
    @State private var controlsFansSeparately = false
    @State private var selectedFanID: Fan.ID?

    var body: some View {
        let fan = selectedFan
        VStack(alignment: .leading, spacing: 12) {
            OverviewSectionHeading(
                title: String(localized: "Quick cooling"),
                subtitle: fan.map { String(localized: "Apply a profile to \($0.displayName)") }
                    ?? (fans.count == 1 ? String(localized: "Apply a profile to this fan") : String(localized: "Apply a profile to all fans"))
            )
            if fans.count > 1 {
                fanScope
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 180), spacing: 10)], spacing: 10) {
                if fan == nil {
                    PersonalisedPresetTile(
                        isSelected: controller.selectedPresetID == nil,
                        summary: controller.personalisedSummary,
                        isEnabled: controller.controlAccess.isEnabled && !controller.personalisedProfiles.isEmpty
                    ) {
                        controller.requestPersonalised()
                    }
                }
                ForEach(presets(for: fan)) { preset in
                    PresetTile(preset: preset, isSelected: selectedPresetID(for: fan) == preset.id) {
                        if let fan {
                            controller.requestPreset(preset.id, for: fan.id)
                        } else {
                            controller.requestPreset(preset.id)
                        }
                    }
                    .disabled(!controller.controlAccess.permitsPreset(preset.kind))
                }
            }
        }
    }

    private var fans: [Fan] { controller.telemetry.fans }

    private var selectedFan: Fan? {
        guard controlsFansSeparately, fans.count > 1 else { return nil }
        return fans.first { $0.id == selectedFanID } ?? fans.first
    }

    private var fanScope: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) { scopePickers }
            VStack(alignment: .leading, spacing: 8) { scopePickers }
        }
    }

    @ViewBuilder private var scopePickers: some View {
        Picker("Cooling scope", selection: $controlsFansSeparately) {
            Text("All fans").tag(false)
            Text("Separate fans").tag(true)
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .fixedSize()
        .accessibilityIdentifier("preset.scope")

        if selectedFan != nil {
            Picker("Fan to adjust", selection: Binding {
                selectedFan?.id
            } set: {
                selectedFanID = $0
            }) {
                ForEach(fans) { fan in
                    Text(fan.displayName).tag(Optional(fan.id))
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            .accessibilityIdentifier("preset.fan")
        }
    }

    private func presets(for fan: Fan?) -> [Preset] {
        guard let fan else { return controller.presets }
        return controller.presets.filter { $0.profiles.contains { $0.fanID == fan.id } }
    }

    private func selectedPresetID(for fan: Fan?) -> UUID? {
        guard let fan else { return controller.selectedPresetID }
        if let preset = controller.appliedPreset(for: fan) { return preset.id }
        return fan.mode == .automatic ? controller.presets.first { $0.kind == .system }?.id : nil
    }
}

private struct OverviewCoolingSection: View {
    @Environment(DashboardController.self) private var controller

    var body: some View {
        let fans = controller.telemetry.fans
        if !fans.isEmpty {
            let column: GridItem.Size = fans.count == 1 ? .flexible() : .adaptive(minimum: 190)
            VStack(alignment: .leading, spacing: 12) {
                Text("Cooling")
                    .font(.title3.weight(.semibold))
                    .accessibilityAddTraits(.isHeader)
                if let range = Fan.sharedRPMRange(for: fans) {
                    AllFansSpeedControl(scope: .all(fans, range: range))
                }
                LazyVGrid(columns: [GridItem(column, spacing: 12)], spacing: 12) {
                    ForEach(fans) { fan in
                        FanCard(fan: fan)
                    }
                }
            }
        }
    }
}

private struct AllFansSpeedControl: View {
    @Environment(DashboardController.self) private var controller
    @State private var editedRPM = ""
    let scope: FanSpeedScope

    private var typedRPM: Int? {
        guard let rpm = Int(editedRPM.trimmingCharacters(in: .whitespaces)),
              scope.range.contains(rpm) else { return nil }
        return rpm
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text(scope.title)
                    .font(.headline)
                Spacer(minLength: 0)
                TextField("RPM", text: $editedRPM)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 64)
                    .controlSize(.small)
                    .accessibilityLabel("Fixed RPM for all fans")
                    .accessibilityIdentifier("overview.fans.rpm")
                    .help("Enter a speed in the displayed range to set all fans")
                    .onSubmit(applyTypedRPM)
                Button("Set", action: applyTypedRPM)
                    .controlSize(.small)
                    .disabled(typedRPM == nil)
                    .accessibilityLabel("Set fixed speed for all fans")
                    .accessibilityIdentifier("overview.fans.setSpeed")
            }

            if !editedRPM.isEmpty, typedRPM == nil {
                Text("Enter a whole number from \(scope.range.lowerBound.formatted()) to \(scope.range.upperBound.formatted()) RPM.")
                    .font(.caption)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack(spacing: 10) {
                FanSpeedGauge(speedFraction: scope.speedFraction)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Current average")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text("\(scope.currentRPM.formatted()) RPM")
                        .font(.subheadline.weight(.semibold).monospacedDigit())
                }
            }

            if scope.range.lowerBound < scope.range.upperBound {
                FanSpeedSlider(
                    scope: scope,
                    accessibilityIdentifier: "overview.fans.speed"
                )
            } else {
                Text("Shared speed \(scope.range.lowerBound.formatted()) RPM")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .disabled(!controller.controlAccess.isEnabled)
        .cardSurface(padding: 12)
    }

    private func applyTypedRPM() {
        guard let rpm = typedRPM else { return }
        editedRPM = ""
        controller.requestFixedRPMForAllFans(rpm)
    }
}

private struct OverviewIssueSection: View {
    @Environment(DashboardController.self) private var controller

    var body: some View {
        if let warning = controller.criticalWarningMessage {
            Label(warning, systemImage: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
                .cardSurface()
        }
    }
}

private struct OverviewSectionHeading: View {
    let title: String
    let subtitle: String

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.title3.weight(.semibold))
            Text(subtitle)
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
    }
}

struct OverviewBackground: View {
    var body: some View {
        LinearGradient(
            colors: [Color(nsColor: .windowBackgroundColor), .cyan.opacity(0.035), .purple.opacity(0.025)],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
        .ignoresSafeArea()
    }
}
