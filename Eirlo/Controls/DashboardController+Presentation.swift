import Foundation

extension DashboardController {
    var sourceDescription: String { temperatureReader.sourceDescription }

    var presets: [Preset] { windowState?.presets ?? presetController.presets }

    var selectedPresetID: UUID? {
        if let windowState { return windowState.selectedPresetID }
        guard let intent = controlRequests.latestIntent else { return presetController.selectedPresetID }
        if case .preset(let id) = intent { return id }
        return nil
    }

    var hottestSensor: SensorPresentation? { telemetry.sensors.max(by: { $0.temperature < $1.temperature }) }

    var selectedPreset: Preset? { presets.first { $0.id == selectedPresetID } }

    var appliedPreset: Preset? {
        if let windowState { return presets.first { $0.id == windowState.appliedPresetID } }
        let fans = fanControlStates
        guard let firstFan = fans.first else { return nil }

        if let preset = presetController.selectedPreset, matchesAppliedProfiles(preset, for: fans) {
            return preset
        }
        if let id = appliedFanProfiles[firstFan.id]?.sourcePresetID,
           let preset = presets.first(where: { $0.id == id }),
           fans.allSatisfy({ appliedFanProfiles[$0.id]?.sourcePresetID == id }),
           matchesAppliedProfiles(preset, for: fans) {
            return preset
        }
        return fans.allSatisfy { $0.mode == .automatic } ? presets.first { $0.kind == .system } : nil
    }

    private func matchesAppliedProfiles(_ preset: Preset, for fans: [FanControlState]) -> Bool {
        fans.allSatisfy { matchesAppliedProfile(preset, for: $0) }
    }

    func appliedPreset(for fan: Fan) -> Preset? {
        if let windowState { return presets.first { $0.id == windowState.appliedPresetIDs[fan.id] } }
        let controlState = FanControlState(fan)
        if let preset = presetController.selectedPreset, matchesAppliedProfile(preset, for: controlState) {
            return preset
        }
        guard let id = appliedFanProfiles[fan.id]?.sourcePresetID,
              let preset = presets.first(where: { $0.id == id }),
              matchesAppliedProfile(preset, for: controlState) else { return nil }
        return preset
    }

    private func matchesAppliedProfile(_ preset: Preset, for fan: FanControlState) -> Bool {
        guard var profile = preset.profiles.first(where: { $0.fanID == fan.id }),
              var applied = appliedFanProfiles[fan.id]?.profile,
              fan.mode == profile.mode else { return false }
        applied.sourcePresetID = nil
        if profile.mode == .curve, applied.curve != profile.curve {
            let rpmRange = fan.minimumRPM...fan.maximumRPM
            applied.curve = applied.curve.resolved(in: rpmRange)
            profile.curve = profile.curve.resolved(in: rpmRange)
        }
        return applied == profile && (profile.mode != .fixed || fan.matchesFixedRPM(profile.fixedRPM))
    }

    var isApplyingProfile: Bool { windowState?.isApplying ?? !controlRequests.isEmpty }

    func requestedFanSetting(for fanID: String) -> RequestedFanSetting? {
        if let windowState { return windowState.requestedSettings[fanID] }
        return controlRequests.requestedSetting(for: fanID)
    }

    var personalisedProfiles: [FanProfile] { windowState?.personalisedProfiles ?? presetController.personalisedProfileValues }

    var personalisedSummary: String {
        let fans = telemetry.fanInventory
        let profiles = personalisedProfiles
        let descriptions = fans.compactMap { fan -> String? in
            guard let profile = profiles.first(where: { $0.fanID == fan.id }) else { return nil }
            let setting = switch profile.mode {
            case .automatic: String(localized: "System")
            case .fixed: String(localized: "\(min(max(profile.fixedRPM, fan.minimumRPM), fan.maximumRPM).formatted()) RPM")
            case .curve: String(localized: "Curve")
            }
            return fans.count == 1 ? setting : String(localized: "\(fan.displayName) · \(setting)")
        }
        return descriptions.isEmpty ? String(localized: "Set a fan speed to get started") : descriptions.joined(separator: "\n")
    }

    var primaryDecision: FanControlDecision? {
        telemetry.fans.compactMap { controlDecisions[$0.id] }.first
    }

    var recommendedSources: [ThermalSource] { [.smart, .cpu, .gpu, .hottest] }

    var rawSensorSources: [ThermalSource] { telemetry.sensorInventory.map { .sensor($0.id) } }

    func previewReading(for source: ThermalSource) -> ThermalReading? {
        sourceResolver.preview(for: source, in: telemetry.sensors)
    }

    func menuTemperaturePresentation(for source: ThermalSource) -> MenuTemperaturePresentation {
        if
            let cachedCategory = source.category,
            let status = menuTemperatureStatuses.first(where: { $0.category == cachedCategory })
        {
            return MenuTemperaturePresentation(
                temperature: status.temperature,
                isStale: status.isStale
            )
        }

        let reading = previewReading(for: source)
        return MenuTemperaturePresentation(temperature: reading?.temperature, isStale: reading?.isStale ?? false)
    }

    func previewTarget(for curve: FanCurve) -> Int? {
        let sensors = telemetry.sensors.filter { !$0.isStale }
        guard let readings = sourceResolver.readings(for: curve.temperatureSources, in: sensors) else { return nil }
        return evaluator.demand(for: curve, readings: readings, minimumRPM: telemetry.fans.first?.minimumRPM ?? 0)?.rpm
    }
}
