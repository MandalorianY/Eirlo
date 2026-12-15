import SwiftUI

struct CurvesScreen: View {
    @Environment(DashboardController.self) private var controller
    @State private var editsSeparately = false
    @State private var selectedFanID: Fan.ID?
    @State private var sharedDraft = FanCurve.balanced
    @State private var drafts: [String: FanCurve] = [:]
    @State private var tuningPresetID: UUID?
    @State private var starterCurves: (shared: FanCurve, perFan: [Fan.ID: FanCurve]) = (.balanced, [:])
    @State private var pendingPreset: Preset?
    @State private var newPresetName = String(localized: "My curve")
    @Binding var isApplying: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                DashboardPageTitle("Fan curve editor")
                Spacer()
                if !fans.isEmpty, !controller.presets.isEmpty {
                    starterMenu
                }
            }

            editor
                .frame(maxHeight: .infinity)

            if !fans.isEmpty {
                Divider()
                applySection
            }
        }
        .disabled(isApplying)
        .padding(EirloTheme.pagePadding)
        .background(Color(nsColor: .windowBackgroundColor))
        .navigationTitle("Fan curves")
        .onChange(of: fans, initial: true) {
            if !fans.contains(where: { $0.id == selectedFanID }) {
                selectedFanID = fans.first?.id
            }
            if drafts.isEmpty, tuningPresetID == nil {
                tuningPresetID = controller.appliedPreset?.id
            }
            loadDrafts(chooseLayout: true)
            starterCurves = (sharedDraft, drafts)
        }
        .alert("Save changes before switching?", item: $pendingPreset) { preset in
            if editablePreset == nil {
                TextField("Preset name", text: $newPresetName)
            }
            if hasSharedEdits && hasSeparateEdits {
                Button("Save All Fans Curve") { saveDraftAndLoad(preset, separately: false) }
                    .disabled(presetNameToSave.isEmpty)
                Button("Save Separate Curves") { saveDraftAndLoad(preset, separately: true) }
                    .disabled(presetNameToSave.isEmpty)
            } else {
                Button("Save") { saveDraftAndLoad(preset, separately: hasSeparateEdits) }
                    .disabled(presetNameToSave.isEmpty)
            }
            Button("Discard Changes", role: .destructive) { loadStarter(preset.id) }
            Button("Cancel", role: .cancel) {}
        } message: { preset in
            if hasSharedEdits && hasSeparateEdits {
                Text("Both editing modes have unsaved changes. Save one set and discard the other before loading “\(preset.name)”.")
            } else if let editablePreset {
                Text("Save your changes to “\(editablePreset.name)” before loading “\(preset.name)”.")
            } else {
                Text("Name and save your curve before loading “\(preset.name)”.")
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("screen.curves")
        .monitoringTelemetry(id: "curves", demand: .temperatures(Set(displayedSources)))
    }

    private var fans: [FanInventoryItem] { controller.telemetry.fanInventory }
    private var sharedRPMRange: ClosedRange<Int>? {
        guard fans.count > 1,
              let minimum = fans.map(\.minimumRPM).max(),
              let maximum = fans.map(\.maximumRPM).min(), minimum <= maximum else { return nil }
        return minimum...maximum
    }

    private var displayedSources: [ThermalSource] {
        if !editsSeparately, sharedRPMRange != nil { return sharedDraft.temperatureSources }
        guard let fan = fans.first(where: { $0.id == selectedFanID }) ?? fans.first else { return [.smart] }
        return drafts[fan.id, default: .balanced].temperatureSources
    }

    private var usesSeparateCurves: Bool { editsSeparately || sharedRPMRange == nil }
    private var hasSharedEdits: Bool { sharedRPMRange != nil && sharedDraft != starterCurves.shared }
    private var hasSeparateEdits: Bool { drafts != starterCurves.perFan }

    private func editedCurves(separately: Bool) -> [Fan.ID: FanCurve] {
        if separately { return drafts }
        return Dictionary(uniqueKeysWithValues: fans.map { ($0.id, sharedDraft) })
    }

    private var tuningPreset: Preset? {
        controller.presets.first(where: { $0.id == tuningPresetID })
    }

    private var editablePreset: Preset? {
        guard let tuningPreset, !tuningPreset.isBuiltIn else { return nil }
        return tuningPreset
    }

    private var presetNameToSave: String {
        editablePreset?.name ?? newPresetName.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var starterMenu: some View {
        let hasVisibleEdits = usesSeparateCurves ? hasSeparateEdits : hasSharedEdits
        let usesDefaultDraftName = editablePreset == nil && hasVisibleEdits
        let presetName = usesDefaultDraftName ? String(localized: "My curve") : tuningPreset?.name
        return Menu {
            ForEach(controller.presets) { preset in
                Toggle(preset.name, isOn: Binding {
                    !usesDefaultDraftName && tuningPresetID == preset.id
                } set: { _ in chooseStarter(preset) })
            }
        } label: {
            Text(presetName ?? String(localized: "Presets"))
                .lineLimit(1)
                .frame(maxWidth: 220)
        }
        .help("Load a preset’s curves into the editor. Apply your edits to update the fans.")
        .accessibilityLabel("Curve preset")
        .accessibilityValue(presetName ?? "")
        .accessibilityIdentifier("curve.starter")
    }

    @ViewBuilder
    private var editor: some View {
        if fans.isEmpty {
            let readingsUnavailable = controller.issue == .fanTelemetryUnavailable
            ContentUnavailableView(
                readingsUnavailable ? "Fan readings are unavailable" : "No fans detected",
                systemImage: "fan.slash",
                description: Text(readingsUnavailable
                                  ? "Refresh fan readings to edit curves."
                                  : "Fan curves require a Mac with a supported fan.")
            )
            .frame(maxWidth: .infinity, minHeight: 260)
            .cardSurface()
        } else {
            VStack(alignment: .leading, spacing: 12) {
                if fans.count > 1 {
                    HStack(spacing: 16) {
                        if sharedRPMRange != nil {
                            Picker("Curve mode", selection: $editsSeparately) {
                                Text("All fans").tag(false)
                                Text("Separate curves").tag(true)
                            }
                            .pickerStyle(.segmented)
                            .labelsHidden()
                            .fixedSize()
                            .accessibilityIdentifier("curve.scope")
                        }

                        if editsSeparately || sharedRPMRange == nil {
                            Picker("Fan to edit", selection: $selectedFanID) {
                                ForEach(fans) { fan in
                                    Text(fan.name).tag(Optional(fan.id))
                                }
                            }
                            .pickerStyle(.segmented)
                            .labelsHidden()
                            .fixedSize()
                            .accessibilityIdentifier("curve.fan")
                        }
                    }
                    .frame(height: 28)
                }

                if !editsSeparately, let sharedRPMRange {
                    CurveEditor(draft: $sharedDraft, rpmRange: sharedRPMRange)
                } else if let fan = fans.first(where: { $0.id == selectedFanID }),
                          let draft = Binding($drafts[fan.id]) {
                    CurveEditor(draft: draft, rpmRange: fan.minimumRPM...fan.maximumRPM)
                        .id(fan.id)
                }
            }
        }
    }

    private var applySection: some View {
        HStack(spacing: 14) {
            if let warning = controller.criticalWarningMessage {
                Label(warning, systemImage: "exclamationmark.triangle.fill")
                    .font(.callout)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            } else if fans.count > 1, editsSeparately || sharedRPMRange == nil {
                Text("These changes apply to every fan.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button("Reset", action: resetDrafts)
            .help("Reset to \(tuningPreset?.name ?? "Balanced")")
            .accessibilityLabel("Reset to \(tuningPreset?.name ?? "Balanced")")
            .accessibilityIdentifier("curve.reset")
            CurveSavePresetButton { await applyDrafts(presetName: $0) }
            Button("Apply changes") {
                Task { await applyDrafts() }
            }
            .buttonStyle(.borderedProminent)
            .tint(.cyan)
            .accessibilityIdentifier("curve.apply")
        }
        .controlSize(.regular)
    }

    private func starterCurve(for fan: FanInventoryItem) -> FanCurve {
        tuningPreset?.profiles.first(where: { $0.fanID == fan.id })?.curve ?? .balanced
    }

    private func chooseStarter(_ preset: Preset) {
        if hasSharedEdits || hasSeparateEdits {
            newPresetName = String(localized: "My curve")
            pendingPreset = preset
        } else {
            loadStarter(preset.id)
        }
    }

    private func loadStarter(_ id: Preset.ID) {
        tuningPresetID = id
        resetDrafts()
        if let first = fans.first,
           fans.dropFirst().contains(where: { drafts[$0.id] != drafts[first.id] }) {
            editsSeparately = true
        }
    }

    private func saveDraftAndLoad(_ preset: Preset, separately: Bool) {
        let name = presetNameToSave
        guard !name.isEmpty, !isApplying else { return }
        let curves = editedCurves(separately: separately)
        let replacement = editablePreset?.id
        isApplying = true
        Task {
            defer { isApplying = false }
            if await controller.saveWindowCurvePreset(named: name, curves: curves, replacing: replacement) {
                loadStarter(preset.id)
            }
        }
    }

    private func resetDrafts() {
        setDrafts(curveForFan: starterCurve)
        starterCurves = (sharedDraft, drafts)
    }

    private func loadDrafts(chooseLayout: Bool = false) {
        setDrafts { controller.curve(for: $0.id) }
        if chooseLayout, let first = fans.first {
            let firstCurve = controller.curve(for: first.id)
            let firstMode = controller.mode(for: first.id)
            editsSeparately = fans.contains { fan in
                controller.curve(for: fan.id) != firstCurve || controller.mode(for: fan.id) != firstMode
                    || (firstMode == .curve && drafts[fan.id] != drafts[first.id])
            }
        }
    }

    private func setDrafts(curveForFan: (FanInventoryItem) -> FanCurve) {
        let validator = FanCurveValidator()
        drafts = Dictionary(uniqueKeysWithValues: fans.map { fan in
            (fan.id, validator.normalized(curveForFan(fan), in: fan.rpmRange))
        })
        if let fan = fans.first, let draft = drafts[fan.id], let sharedRPMRange {
            sharedDraft = validator.normalized(draft, in: sharedRPMRange)
        }
    }

    private func applyDrafts(presetName: String? = nil) async {
        guard !isApplying, !fans.isEmpty else { return }
        isApplying = true
        defer { isApplying = false }
        await controller.updateCurves(editedCurves(separately: usesSeparateCurves))
        if let presetName {
            tuningPresetID = await controller.saveCurrentWindowPreset(named: presetName)
        }
        await controller.refresh()
        if presetName != nil {
            loadDrafts()
            starterCurves = (sharedDraft, drafts)
        }
    }
}

private struct CurveEditor: View {
    @Environment(DashboardController.self) private var controller
    @State private var selectedPointID: FanCurvePoint.ID?
    @Binding var draft: FanCurve
    let rpmRange: ClosedRange<Int>

    var body: some View {
        let colors = CurveSensorColors.palette(for: availableSources)
        let canAddPoint = FanCurveChart.insertionTemperature(for: draft) != nil
        VStack(alignment: .leading, spacing: 12) {
            CurveSensorPicker(
                curve: $draft,
                availableSources: availableSources,
                colors: colors,
                selectedSource: selectedSource,
                canAddPoint: canAddPoint,
                addPoint: { addPoint(for: $0) }
            )

            FanCurveChart(
                curve: $draft,
                rpmRange: rpmRange,
                colors: colors,
                selectedPointID: $selectedPointID,
                canAddPoint: canAddPoint,
                addPoint: { addPoint(for: draft.usesSensorThresholds ? selectedSource : nil) }
            )
        }
    }

    private var selectedSource: ThermalSource {
        draft.points.first { $0.id == selectedPointID }.map { draft.source(for: $0) } ?? draft.source
    }

    private func addPoint(for source: ThermalSource?) {
        guard let temperature = FanCurveChart.insertionTemperature(for: draft) else { return }
        let target = FanCurveEvaluator().targetRPM(for: temperature, curve: draft)
        let point = FanCurvePoint(
            temperature: temperature,
            rpm: min(rpmRange.upperBound, max(rpmRange.lowerBound, target))
        )
        var edited = draft
        edited.points.append(point)
        if let source { edited.assignSensor(source, to: point.id) }
        edited.points.sort { $0.temperature < $1.temperature }
        draft = edited
        selectedPointID = point.id
    }

    private var availableSources: [ThermalSource] {
        var seen: Set<ThermalSource> = []
        return (controller.recommendedSources + controller.rawSensorSources + draft.sensorSlots + draft.temperatureSources)
            .filter { seen.insert($0).inserted }
    }
}
