import Foundation
import OSLog

extension DashboardController {
    func applyActiveTargets(
        to currentSnapshot: ThermalSnapshot,
        publishDecision: Bool,
        allowsEmergencyRecovery: Bool = true
    ) async {
        if issue == .systemControlUnconfirmed {
            guard await restoreHardwareToSystem() else { return }
        }
        guard !isSuspendedForSleep, !isSuspendedForSystemThermals else { return }
        if !fanController.controlAccess.isEnabled { fanController.refreshControlAccess() }
        synchronizeControlAccess()
        guard controlAccess.isEnabled else {
            if presetController.requiresContinuousMonitoring {
                setIssue(.fanControlHelperUnavailable, operation: "active_control_unavailable")
            }
            return
        }
        for fan in currentSnapshot.fans {
            guard let profile = presetController.profile(for: fan.id),
                  profile.mode != .automatic || fan.mode != .automatic else { continue }
            let applied = await apply(
                profile: profile,
                to: fan,
                using: currentSnapshot,
                publishDecision: publishDecision,
                allowsEmergencyRecovery: allowsEmergencyRecovery
            )
            guard applied else { return }
        }
    }

    @discardableResult
    func apply(
        profile: FanProfile,
        to fan: Fan,
        using currentSnapshot: ThermalSnapshot? = nil,
        publishDecision: Bool = true,
        allowsEmergencyRecovery: Bool = true
    ) async -> Bool {
        guard !isSuspendedForSleep, !isSuspendedForSystemThermals else { return false }
        if profile.mode != .automatic, issue == .systemControlUnconfirmed { return false }
        let controlSnapshot = currentSnapshot ?? snapshot
        let appliedProfile = AppliedFanProfile(profile: profile, presetID: presetController.selectedPresetID)
        do {
            switch fanApplicationController.plan(
                profile: profile,
                fan: fan,
                snapshot: controlSnapshot,
                allowsEmergencyRecovery: allowsEmergencyRecovery
            ) {
            case .automatic:
                setControlDecision(nil, for: fan.id)
                try await fanController.setFan(id: fan.id, command: .automatic)
                publishAppliedFanSetting(appliedProfile, targetRPM: nil, publish: publishDecision)
                clearRecoveredControlIssue()
            case .fixed(let targetRPM):
                if publishDecision { setControlDecision(nil, for: fan.id) }
                try await fanController.setFan(id: fan.id, command: .fixed(targetRPM: targetRPM))
                publishAppliedFanSetting(appliedProfile, targetRPM: targetRPM, publish: publishDecision)
                clearRecoveredControlIssue()
            case .curve(let decision):
                if publishDecision { setControlDecision(decision, for: fan.id) }
                try await fanController.setFan(id: fan.id, command: .curve(targetRPM: decision.targetRPM))
                publishAppliedFanSetting(appliedProfile, targetRPM: decision.targetRPM, publish: publishDecision)
                clearRecoveredControlIssue()
            case .temperatureUnavailable(let emergency):
                try await handleTemperatureLoss(
                    for: fan, profile: profile, snapshot: controlSnapshot,
                    emergency: emergency, publish: publishDecision
                )
            }
            return true
        } catch {
            let dashboardIssue = DashboardIssue(error: error)
            synchronizeControlAccess()
            if dashboardIssue == .fanControlTimedOutRestoredSystem
                || dashboardIssue == .fanControlFailedRestoredSystem {
                controlRetryNotBefore = .now + controlRetryDelay
                await suspendActiveControlToSystem()
            }
            if dashboardIssue == .fanControlHelperUnavailable {
                controlRetryNotBefore = .now + controlRetryDelay
            }
            guard issue != .systemControlUnconfirmed else { return false }
            setIssue(
                dashboardIssue,
                operation: "apply_fan_control_\(profile.mode.rawValue)",
                error: error
            )
            return false
        }
    }

    private func publishAppliedFanSetting(
        _ appliedProfile: AppliedFanProfile, targetRPM: Int?, publish: Bool
    ) {
        let fanID = appliedProfile.profile.fanID
        guard !isSuspendedForSleep, !isSuspendedForSystemThermals,
              let index = latestSnapshot.fans.firstIndex(where: { $0.id == fanID }) else { return }
        // The helper acknowledged this target. Measured RPM still comes only from telemetry.
        temperatureLosses[fanID] = nil
        if appliedFanProfiles[fanID] != appliedProfile {
            appliedFanProfiles[fanID] = appliedProfile
        }
        publishFanTarget(at: index, mode: appliedProfile.profile.mode, targetRPM: targetRPM, publish: publish)
    }

    private func publishFanTarget(at index: Int, mode: FanModeKind, targetRPM: Int?, publish: Bool) {
        acknowledgedFanTargets[latestSnapshot.fans[index].id] = targetRPM
        latestSnapshot.fans[index].mode = mode
        latestSnapshot.fans[index].targetRPM = targetRPM ?? latestSnapshot.fans[index].currentRPM
        if publish { publishSnapshot(latestSnapshot) }
    }

    private func handleTemperatureLoss(
        for fan: Fan, profile: FanProfile, snapshot: ThermalSnapshot, emergency: Bool,
        publish: Bool
    ) async throws {
        let now = ContinuousClock.now
        let observedAt = Date.now
        let previousLoss = temperatureLosses[fan.id]
        let allReadingsLostAt = safetyPolicy.canControl(snapshot: snapshot, now: observedAt)
            ? nil : (previousLoss?.allReadingsLostAt ?? now)
        temperatureLosses[fan.id] = TemperatureLoss(allReadingsLostAt: allReadingsLostAt)
        if previousLoss == nil {
            let source = profile.mode == .curve
                ? profile.curve.temperatureSources.map(\.id).joined(separator: ",") : "fixed"
            let age = observedAt.timeIntervalSince(snapshot.capturedAt)
            let sensors = snapshot.sensors.filter { safetyPolicy.isFresh($0, now: observedAt) }
            let freshCategories = Set(sensors.map(\.category.rawValue)).sorted().joined(separator: ",")
            AppLog.dashboard.warning(
                "Temperature input lost fan=\(fan.id, privacy: .public) source=\(source, privacy: .public) snapshotAge=\(age, privacy: .public)s freshCategories=\(freshCategories, privacy: .public) fresh=\(sensors.count)/\(snapshot.sensors.count)"
            )
        }
        if issue != .systemControlUnconfirmed {
            setIssue(.temperatureControlDegraded, operation: "temperature_control_degraded")
        }
        setControlDecision(nil, for: fan.id)
        guard fan.mode != .automatic, let acknowledgedRPM = acknowledgedFanTargets[fan.id] else {
            acknowledgedFanTargets[fan.id] = nil
            appliedFanProfiles[fan.id] = nil
            return
        }
        if let allReadingsLostAt, now - allReadingsLostAt >= FanSafetyPolicy.temperatureLossGracePeriod {
            await suspendActiveControlToSystem()
            return
        }

        let target = emergency ? fan.maximumRPM : fan.clamped(acknowledgedRPM)
        // Re-send the held target through the usual heartbeat path.
        let command: FanCommand = fan.mode == .curve ? .curve(targetRPM: target) : .fixed(targetRPM: target)
        try await fanController.setFan(id: fan.id, command: command)
        guard !isSuspendedForSleep, !isSuspendedForSystemThermals,
              let index = latestSnapshot.fans.firstIndex(where: { $0.id == fan.id }) else { return }
        publishFanTarget(at: index, mode: command.mode, targetRPM: target, publish: publish)
    }

    func suspendActiveControlToSystem() async {
        let knownFans = latestSnapshot.fans.isEmpty ? snapshot.fans : latestSnapshot.fans
        clearControlDecisions()
        for fan in knownFans {
            fanApplicationController.reset(fanID: fan.id)
        }
        _ = await restoreHardwareToSystem()
        updateMonitoringForCurrentProfiles()
    }

    @discardableResult
    func restoreHardwareToSystem() async -> Bool {
        defer { updateMonitoringForCurrentProfiles() }
        guard await fanController.restoreAutomaticControl() else {
            controlRetryNotBefore = .now + controlRetryDelay
            setIssue(.systemControlUnconfirmed, operation: "restore_system_unconfirmed")
            return false
        }
        appliedFanProfiles.removeAll()
        acknowledgedFanTargets.removeAll()
        temperatureLosses.removeAll()
        for index in latestSnapshot.fans.indices {
            latestSnapshot.fans[index].mode = .automatic
            latestSnapshot.fans[index].targetRPM = latestSnapshot.fans[index].currentRPM
        }
        publishSnapshot(latestSnapshot)
        if issue == .systemControlUnconfirmed {
            setIssue(
                isSuspendedForSystemThermals ? .systemThermalProtectionRestoredSystem : nil,
                operation: "system_control_confirmed"
            )
        } else if issue == .temperatureControlDegraded, !presetController.requiresContinuousMonitoring {
            setIssue(nil, operation: "system_control_selected")
        }
        return true
    }

    private func clearRecoveredControlIssue() {
        controlRetryNotBefore = nil
        if issue == .temperatureControlDegraded, !temperatureLosses.isEmpty { return }
        switch issue {
        case .temperatureUnavailable,
             .fanControlHelperUnavailable,
             .fanControlTimedOutRestoredSystem,
             .fanControlFailedRestoredSystem,
             .temperatureControlDegraded:
            setIssue(nil, operation: "fan_control_recovered")
        case .systemThermalProtectionRestoredSystem where !isSuspendedForSystemThermals:
            setIssue(nil, operation: "system_thermal_recovered")
        default:
            break
        }
    }

    var isControlRetryDue: Bool {
        guard let controlRetryNotBefore else { return true }
        return ContinuousClock.now >= controlRetryNotBefore
    }
}
