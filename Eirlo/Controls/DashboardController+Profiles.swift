import Foundation
import OSLog

extension DashboardController {
    func applyPreset(_ id: UUID) async {
        guard let preset = presets.first(where: { $0.id == id }) else { return }
        await performUserControlChange(
            operation: "apply_preset",
            requiresFreshTemperatures: preset.kind != .system
        ) { current in
            await self.applyPreset(id, to: current)
        }
    }

    func applyPreset(_ id: UUID, for fanID: Fan.ID) async {
        guard let profile = presets.first(where: { $0.id == id })?.profiles
            .first(where: { $0.fanID == fanID }) else { return }
        await performUserControlChange(
            operation: "apply_fan_preset",
            requiresFreshTemperatures: profile.mode != .automatic
        ) { current in
            guard let fan = current.fans.first(where: { $0.id == fanID }) else { return }
            let appliedProfile = self.presetController.setProfile(profile, sourcePresetID: id)
            self.selectPersonalisedControl()
            self.fanApplicationController.reset(fanID: fanID)
            self.setControlDecision(nil, for: fanID)
            await self.apply(profile: appliedProfile, to: fan, using: current)
            self.updateMonitoringForCurrentProfiles()
        }
    }

    func applyPreset(_ id: UUID, to current: ThermalSnapshot) async {
        guard presetController.activate(id) != nil else { return }
        AppLog.dashboard.notice(
            "Applying preset id=\(id.uuidString, privacy: .public) fans=\(current.fans.count)"
        )
        await applyActivatedProfiles(to: current)
    }

    func applyPersonalised() async {
        await performUserControlChange(operation: "apply_personalised") { current in
            await self.applyPersonalised(to: current)
        }
    }

    private func applyPersonalised(to current: ThermalSnapshot) async {
        guard presetController.activatePersonalised() else { return }
        AppLog.dashboard.notice(
            "Applying personalised control fans=\(current.fans.count)"
        )
        await applyActivatedProfiles(to: current)
    }

    private func applyActivatedProfiles(to current: ThermalSnapshot) async {
        notifyControlSelectionChanged()
        for fan in current.fans {
            let profile = presetController.profile(for: fan.id) ?? defaultProfile(for: fan)
            let applied = await apply(profile: profile, to: fan, using: current)
            if !applied, profile.mode != .automatic { break }
        }
        updateMonitoringForCurrentProfiles()
    }

    func setMode(_ mode: FanModeKind, for fanID: String) async {
        if let windowRemote { _ = await windowRemote.request(.mode(mode, fanID: fanID)); return }
        await performUserControlChange(
            operation: "set_mode",
            requiresFreshTemperatures: mode != .automatic
        ) { current in
            guard let fan = current.fans.first(where: { $0.id == fanID }) else { return }
            var profile = self.presetController.profile(for: fanID)
                ?? self.defaultProfile(for: fan)
            profile.mode = mode
            let appliedProfile = self.presetController.setProfile(profile)
            self.selectPersonalisedControl()
            self.fanApplicationController.reset(fanID: fanID)
            self.setControlDecision(nil, for: fanID)
            await self.apply(profile: appliedProfile, to: fan, using: current)
            self.updateMonitoringForCurrentProfiles()
        }
    }

    func setFixedRPM(_ rpm: Int, for fanID: String) async {
        await performUserControlChange(operation: "set_fixed_rpm") { current in
            guard let fan = current.fans.first(where: { $0.id == fanID }) else { return }
            let profile = self.setFixedProfile(rpm, for: fan)
            self.selectPersonalisedControl()
            await self.apply(profile: profile, to: fan, using: current)
            self.updateMonitoringForCurrentProfiles()
        }
    }

    func setFixedRPMForAllFans(_ rpm: Int) async {
        await performUserControlChange(operation: "set_all_fans_fixed_rpm") { current in
            guard Fan.sharedRPMRange(for: current.fans)?.contains(rpm) == true else { return }
            for fan in current.fans {
                self.setFixedProfile(rpm, for: fan)
            }
            self.selectPersonalisedControl()
            await self.applyActivatedProfiles(to: current)
        }
    }

    @discardableResult
    private func setFixedProfile(_ rpm: Int, for fan: Fan) -> FanProfile {
        var profile = presetController.profile(for: fan.id) ?? defaultProfile(for: fan)
        profile.mode = .fixed
        profile.fixedRPM = fan.clamped(rpm)
        fanApplicationController.reset(fanID: fan.id)
        setControlDecision(nil, for: fan.id)
        return presetController.setProfile(profile)
    }

    func beginPersonalisedAdjustment() {
        if let windowRemote { windowRemote.send(.beginPersonalisedAdjustment); return }
        guard
            !controlRequests.isApplying,
            !isRestoringFanControl,
            !isSuspendedForSleep,
            !isSuspendedForSystemThermals
        else { return }
        selectPersonalisedControl()
    }

    func curve(for fanID: String) -> FanCurve {
        if let windowState { return windowState.activeProfiles.first { $0.fanID == fanID }?.curve ?? .balanced }
        if let curve = presetController.profile(for: fanID)?.curve { return curve }
        return .balanced
    }

    func mode(for fanID: String) -> FanModeKind {
        if let windowState { return windowState.activeProfiles.first { $0.fanID == fanID }?.mode ?? .automatic }
        return presetController.profile(for: fanID)?.mode ?? .automatic
    }

    func updateCurve(_ curve: FanCurve, for fanID: String) async {
        await updateCurves([fanID: curve])
    }

    func updateCurves(_ curves: [String: FanCurve]) async {
        if let windowRemote { _ = await windowRemote.request(.curves(curves)); return }
        await performUserControlChange(operation: "update_curve") { current in
            let fans = current.fans.filter { curves[$0.id] != nil }
            guard !fans.isEmpty else { return }
            for fan in fans {
                guard let curve = curves[fan.id] else { continue }
                var profile = self.presetController.profile(for: fan.id)
                    ?? self.defaultProfile(for: fan)
                profile.mode = .curve
                profile.curve = self.curveValidator.normalized(curve, for: fan)
                self.presetController.setProfile(profile)
                self.fanApplicationController.reset(fanID: fan.id)
            }
            self.selectPersonalisedControl()
            for fan in fans {
                guard let profile = self.presetController.profile(for: fan.id),
                      await self.apply(profile: profile, to: fan, using: current) else { break }
            }
            self.updateMonitoringForCurrentProfiles()
        }
    }

    @discardableResult
    func saveCurrentAsPreset(named name: String) -> Preset.ID {
        let profiles = snapshot.fans.map { fan in
            var profile = presetController.profile(for: fan.id) ?? defaultProfile(for: fan)
            profile.sourcePresetID = nil
            if profile.mode == .curve, profile.curve.referenceRPMRange == nil {
                profile.curve.referenceRPMRange = fan.rpmRange
            }
            return profile
        }
        let preset = Preset(name: name, profiles: profiles)
        presetController.store(preset)
        presetController.selectPreset(preset.id)
        return preset.id
    }

    func saveCurvePreset(named name: String, curves: [Fan.ID: FanCurve], replacing id: Preset.ID?) -> Bool {
        var preset = presets.first { $0.id == id && !$0.isBuiltIn } ?? Preset(name: name, profiles: [])
        let profiles = telemetry.fanInventory.compactMap { fan -> FanProfile? in
            guard let curve = curves[fan.id] else { return nil }
            let existing = preset.profiles.first { $0.fanID == fan.id }
            var savedCurve = curveValidator.normalized(curve, in: fan.rpmRange)
            savedCurve.referenceRPMRange = fan.rpmRange
            return FanProfile(
                fanID: fan.id,
                mode: .curve,
                fixedRPM: existing?.fixedRPM ?? fan.minimumRPM,
                curve: savedCurve
            )
        }
        guard !profiles.isEmpty else { return false }
        let updatedFanIDs = Set(profiles.map(\.fanID))
        preset.profiles.removeAll { updatedFanIDs.contains($0.fanID) }
        preset.profiles.append(contentsOf: profiles)
        presetController.store(preset)
        notifyControlSelectionChanged()
        return true
    }

    func saveCurrentWindowPreset(named name: String) async -> Preset.ID? {
        guard let windowRemote else { return saveCurrentAsPreset(named: name) }
        guard case .preset(let id) = await windowRemote.request(.saveCurrentPreset(name)) else { return nil }
        return id
    }

    func saveWindowCurvePreset(named name: String, curves: [Fan.ID: FanCurve], replacing id: Preset.ID?) async -> Bool {
        guard let windowRemote else { return saveCurvePreset(named: name, curves: curves, replacing: id) }
        guard case .saved(let saved) = await windowRemote.request(
            .saveCurvePreset(name: name, curves: curves, replacing: id)
        ) else { return false }
        return saved
    }

    func deletePreset(_ preset: Preset) {
        if let windowRemote { windowRemote.send(.deletePreset(preset.id)); return }
        presetController.delete(preset)
    }

    private func defaultProfile(for fan: Fan) -> FanProfile {
        defaultProfile(for: fan, mode: fan.mode)
    }

    func defaultProfile(for fan: Fan, mode: FanModeKind) -> FanProfile {
        FanProfile(fanID: fan.id, mode: mode, fixedRPM: fan.targetRPM, curve: .balanced)
    }

    private func selectPersonalisedControl() {
        let selectionChanged = presetController.selectedPresetID != nil
        presetController.selectPersonalised()
        guard selectionChanged else { return }
        notifyControlSelectionChanged()
    }
}
