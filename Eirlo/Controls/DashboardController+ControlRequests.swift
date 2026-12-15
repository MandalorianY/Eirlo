import Foundation
import OSLog

extension DashboardController {
    func applyPresetAndRefresh(_ id: UUID) async {
        if let windowRemote { _ = await windowRemote.request(.preset(id, fanID: nil)); return }
        await applyControlAndRefresh(.preset(id))
    }

    @discardableResult
    func requestPreset(_ id: UUID) -> Task<Void, Never>? {
        if let windowRemote { windowRemote.send(.preset(id, fanID: nil)); return nil }
        return requestControl(.preset(id))
    }

    @discardableResult
    func requestPreset(_ id: UUID, for fanID: Fan.ID) -> Task<Void, Never>? {
        if let windowRemote { windowRemote.send(.preset(id, fanID: fanID)); return nil }
        return requestControl(.fanPreset(fanID: fanID, presetID: id))
    }

    func applyPersonalisedAndRefresh() async {
        if let windowRemote { _ = await windowRemote.request(.personalised); return }
        await applyControlAndRefresh(.personalised)
    }

    func requestPersonalised() {
        if let windowRemote { windowRemote.send(.personalised); return }
        requestControl(.personalised)
    }

    @discardableResult
    private func requestControl(_ control: FanControlRequestQueue.Intent) -> Task<Void, Never>? {
        guard let id = enqueueControl(control) else { return nil }
        return Task(priority: .userInitiated) { await runControlRequest(id) }
    }

    private func applyControlAndRefresh(_ control: FanControlRequestQueue.Intent) async {
        guard let id = enqueueControl(control) else { return }
        await runControlRequest(id)
    }

    private func enqueueControl(_ control: FanControlRequestQueue.Intent) -> UUID? {
        guard !isSuspendedForSleep, !isSuspendedForSystemThermals else { return nil }
        let current = latestSnapshot.fans.isEmpty ? snapshot : latestSnapshot
        let fans: [String: RequestedFanSetting]
        switch control {
        case .preset(let id):
            guard let preset = presets.first(where: { $0.id == id }) else { return nil }
            fans = previewFanSettings(preset.profiles, in: current)
        case .fanPreset(let fanID, let presetID):
            guard let profile = presets.first(where: { $0.id == presetID })?.profiles
                .first(where: { $0.fanID == fanID }) else { return nil }
            fans = previewFanSettings([profile], in: current)
            guard !fans.isEmpty else { return nil }
        case .personalised:
            guard !personalisedProfiles.isEmpty else { return nil }
            fans = previewFanSettings(personalisedProfiles, in: current)
        case .fixed(let fanID, let rpm):
            guard let fan = current.fans.first(where: { $0.id == fanID }) else { return nil }
            fans = [fanID: RequestedFanSetting(mode: .fixed, targetRPM: fan.clamped(rpm))]
        case .fixedAll(let rpm):
            guard Fan.sharedRPMRange(for: current.fans)?.contains(rpm) == true else { return nil }
            fans = Dictionary(uniqueKeysWithValues: current.fans.map {
                ($0.id, RequestedFanSetting(mode: .fixed, targetRPM: rpm))
            })
        }
        let id = controlRequests.enqueue(control, fans: fans)
        notifyControlSelectionChanged()
        return id
    }

    private func previewFanSettings(
        _ profiles: [FanProfile], in current: ThermalSnapshot
    ) -> [String: RequestedFanSetting] {
        var requestedFans: [String: RequestedFanSetting] = [:]
        for fan in current.fans {
            guard let profile = profiles.first(where: { $0.fanID == fan.id }) else { continue }
            let setting: RequestedFanSetting
            switch fanApplicationController.preview(profile: profile, fan: fan, snapshot: current) {
            case .automatic:
                setting = RequestedFanSetting(mode: .automatic, targetRPM: fan.currentRPM)
            case .temperatureUnavailable:
                setting = RequestedFanSetting(mode: fan.mode, targetRPM: fan.targetRPM)
            case .fixed(let rpm):
                setting = RequestedFanSetting(mode: .fixed, targetRPM: rpm)
            case .curve(let decision):
                setting = RequestedFanSetting(mode: .curve, targetRPM: decision.targetRPM)
            }
            requestedFans[fan.id] = setting
        }
        return requestedFans
    }

    func notifyControlSelectionChanged() {
        NotificationCenter.default.post(name: .dashboardControlSelectionDidChange, object: self)
    }

    @discardableResult
    func requestFixedRPMForAllFans(_ rpm: Int) -> Task<Void, Never>? {
        if let windowRemote { windowRemote.send(.fixedRPM(rpm, fanID: nil)); return nil }
        return requestControl(.fixedAll(rpm: rpm))
    }

    @discardableResult
    func requestFixedRPM(_ rpm: Int, for fanID: String) -> Task<Void, Never>? {
        if let windowRemote { windowRemote.send(.fixedRPM(rpm, fanID: fanID)); return nil }
        return requestControl(.fixed(fanID: fanID, rpm: rpm))
    }

    func performUserControlChange(
        operation: String,
        requiresFreshTemperatures: Bool = true,
        action: (ThermalSnapshot) async -> Void
    ) async {
        await bootstrapTask?.value
        guard !isSuspendedForSleep, !isSuspendedForSystemThermals else { return }
        guard controlRequests.beginApplying() else {
            AppLog.dashboard.debug(
                "Ignoring overlapping control change operation=\(operation, privacy: .public)"
            )
            return
        }

        let sleepRevision = sleepTransitionRevision
        defer { controlRequests.finishApplying() }
        await waitForRefreshToFinish()

        var current = latestSnapshot.fans.isEmpty ? snapshot : latestSnapshot
        if requiresFreshTemperatures, !safetyPolicy.canControl(snapshot: current) {
            _ = await refresh(
                publish: true,
                forceFullTemperatureRead: true,
                appliesActiveControl: false,
                allowsDuringUserControl: true
            )
            current = latestSnapshot
        }
        guard sleepTransitionRevision == sleepRevision,
              !isSuspendedForSleep, !isSuspendedForSystemThermals,
              !current.fans.isEmpty else { return }
        await action(current)
    }

    private func runControlRequest(_ id: UUID) async {
        defer {
            if controlRequests.remove(id) {
                notifyControlSelectionChanged()
            }
        }

        guard let intent = await controlRequests.readyIntent(for: id, after: bootstrapTask),
              !isSuspendedForSleep, !isSuspendedForSystemThermals else { return }

        switch intent {
        case .preset(let presetID):
            guard presetController.selectedPresetID != presetID
                || appliedPreset?.id != presetID || issue != nil else {
                _ = await refresh(
                    publish: true, forceFullTemperatureRead: true, appliesActiveControl: false
                )
                return
            }
            await applyPreset(presetID)
        case .personalised:
            await applyPersonalised()
        case .fanPreset(let fanID, let presetID):
            await applyPreset(presetID, for: fanID)
        case .fixed(let fanID, let rpm):
            await setFixedRPM(rpm, for: fanID)
        case .fixedAll(let rpm):
            await setFixedRPMForAllFans(rpm)
        }
        await refresh()
    }
}
