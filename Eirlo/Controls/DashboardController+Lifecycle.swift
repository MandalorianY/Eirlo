import Foundation
import OSLog

extension DashboardController {
    func installBackgroundService() async {
        defer { synchronizeControlAccess() }
        do {
            try await fanController.installBackgroundService()
        } catch {
            guard issue != .systemControlUnconfirmed else { return }
            setIssue(
                DashboardIssue(error: error),
                operation: "install_background_service",
                error: error
            )
        }
    }

    func restoreAutomaticControl() async {
        controlRequests.removeAll()
        isSuspendedForSystemThermals = false
        controlRetryNotBefore = nil
        let knownFans = latestSnapshot.fans.isEmpty ? snapshot.fans : latestSnapshot.fans
        for fan in knownFans {
            presetController.setProfile(defaultProfile(for: fan, mode: .automatic))
            fanApplicationController.reset(fanID: fan.id)
        }
        clearControlDecisions()
        presetController.selectSystem(persist: false)
        notifyControlSelectionChanged()
        AppLog.dashboard.notice(
            "Restoring System fan control fans=\(knownFans.count)"
        )
        await restoreHardwareToSystem()
        stopMonitoringIfIdle()
    }

    func prepareForSleep() async {
        if let sleepPreparationTask {
            await sleepPreparationTask.value
            return
        }
        guard !isSuspendedForSleep else { return }
        AppLog.lifecycle.notice("Preparing for sleep; restoring System fan control")
        sleepTransitionRevision &+= 1
        isSuspendedForSleep = true
        controlRequests.removeAll()
        notifyControlSelectionChanged()
        stopMonitoring()
        clearControlDecisions()

        let knownFans = latestSnapshot.fans.isEmpty ? snapshot.fans : latestSnapshot.fans
        for fan in knownFans {
            fanApplicationController.reset(fanID: fan.id)
        }
        let task = Task {
            await waitForRefreshToFinish()
            await controlRequests.waitForApplyingToFinish()
            await restoreHardwareToSystem()
            sleepPreparationTask = nil
        }
        sleepPreparationTask = task
        await task.value
    }

    @discardableResult
    func prepareForTermination() async -> Bool {
        isTerminating = true
        if isSuspendedForSleep, sleepPreparationTask == nil, issue == .systemControlUnconfirmed {
            _ = await restoreHardwareToSystem()
        } else {
            await prepareForSleep()
        }
        guard issue != .systemControlUnconfirmed else {
            isTerminating = false
            isSuspendedForSleep = false
            updateMonitoringForCurrentProfiles()
            return false
        }
        return true
    }

    func resumeAfterWake(thermalCondition: SystemThermalCondition) async {
        await sleepPreparationTask?.value
        guard isSuspendedForSleep, !isTerminating else { return }
        AppLog.lifecycle.notice(
            "Resuming after wake thermalCondition=\(String(describing: thermalCondition), privacy: .public)"
        )
        systemThermalCondition = thermalCondition
        if issue == .systemControlUnconfirmed {
            _ = await restoreHardwareToSystem()
        }
        guard isSuspendedForSleep, !isTerminating else { return }
        isSuspendedForSleep = false

        if !hasLoadedInitialControl {
            await bootstrap(initialThermalCondition: systemThermalCondition)
        } else {
            switch systemThermalCondition {
            case .nominal, .fair:
                isSuspendedForSystemThermals = false
                if issue != .systemControlUnconfirmed { controlRetryNotBefore = nil }
                _ = await refresh(publish: true, forceFullTemperatureRead: true)
            case .serious, .critical:
                await restoreAutomaticControlForSystemThermals()
            }
        }

        if isInterfaceVisible || requiresContinuousMonitoring || menuBarTemperatureSource != nil {
            startMonitoring()
        }
    }

    func handleSystemThermalCondition(_ condition: SystemThermalCondition) async {
        systemThermalCondition = condition
        if condition != .nominal {
            AppLog.lifecycle.warning(
                "System thermal condition=\(String(describing: condition), privacy: .public) continuousMonitoring=\(self.requiresContinuousMonitoring)"
            )
        }
        switch condition {
        case .nominal:
            guard isSuspendedForSystemThermals else { return }
            isSuspendedForSystemThermals = false
            controlRetryNotBefore = nil
            _ = await refresh(
                publish: isInterfaceVisible,
                forceFullTemperatureRead: true
            )
        case .fair:
            let wasSuspended = isSuspendedForSystemThermals
            isSuspendedForSystemThermals = false
            if wasSuspended { controlRetryNotBefore = nil }
            guard wasSuspended || requiresContinuousMonitoring else { return }
            _ = await refresh(
                publish: isInterfaceVisible,
                forceFullTemperatureRead: true
            )
        case .serious, .critical:
            guard requiresContinuousMonitoring else { return }
            await restoreAutomaticControlForSystemThermals()
        }
    }

    func releaseUIResources() async {
        await trimTemperatureHistory(keepingLast: 1)
    }

    func handleMemoryPressure(isCritical: Bool) async {
        AppLog.lifecycle.warning("Memory pressure critical=\(isCritical)")
        await trimTemperatureHistory(keepingLast: isCritical ? 1 : 6)
    }

    func requestControlAccess() async {
        if let windowRemote { _ = await windowRemote.request(.enableControl); return }
        defer { synchronizeControlAccess() }
        do {
            try await fanController.requestControlAccess()
            if issue != .systemControlUnconfirmed {
                setIssue(nil, operation: "control_access_granted")
            }
            await refresh()
        } catch {
            guard issue != .systemControlUnconfirmed else { return }
            setIssue(
                DashboardIssue(error: error),
                operation: "request_control_access",
                error: error
            )
        }
    }

    func refreshControlAccess() {
        guard windowRemote == nil else { return }
        fanController.refreshControlAccess()
        synchronizeControlAccess()
        if controlAccess.isEnabled, issue == .helperApprovalRequired {
            setIssue(nil, operation: "control_access_approved")
        }
    }

    func restoreAutomaticControlForSystemThermals() async {
        guard !isSuspendedForSystemThermals else { return }
        isSuspendedForSystemThermals = true
        controlRequests.removeAll()
        notifyControlSelectionChanged()
        await suspendActiveControlToSystem()
        guard issue != .systemControlUnconfirmed else { return }
        setIssue(
            .systemThermalProtectionRestoredSystem,
            operation: "system_thermal_protection"
        )
    }
}
