import Foundation
import OSLog

extension DashboardController {
    var isMonitoring: Bool { monitoringController.isMonitoring }

    var updateInterval: Duration {
        get { monitoringController.updateInterval }
        set { monitoringController.updateInterval = newValue }
    }

    func startMonitoring() {
        guard !isSuspendedForSleep, !isTerminating else { return }
        monitoringController.start(
            interval: { [weak self] in self?.pollingInterval ?? .seconds(2) }
        ) { [weak self] in
            guard let self else { return }
            let publish = shouldPublishMonitoringRefresh
            if !hasLoadedInitialControl || bootstrapTask != nil {
                await bootstrap(publish: publish)
            } else {
                await refresh(publish: publish)
            }
        }
    }

    func stopMonitoring() {
        monitoringController.stop()
    }

    func interfaceDidAppear(_ id: String, demand: TelemetryDemand = .full) {
        if let windowRemote {
            guard monitoringController.demand(for: id) != demand else { return }
            if demand == .none || demand == .temperatures([]) {
                interfaceDidDisappear(id)
            } else {
                monitoringController.interfaceDidAppear(id, demand: demand)
                windowRemote.send(.telemetry(id: id, demand: demand))
            }
            return
        }
        guard demand != .none, demand != .temperatures([]) else {
            interfaceDidDisappear(id)
            return
        }
        guard monitoringController.demand(for: id) != demand else { return }
        refreshControlAccess()
        let alreadyMonitoring = monitoringController.interfaceDidAppear(id, demand: demand)
        startMonitoring()
        if alreadyMonitoring, bootstrapTask == nil {
            Task { await refresh(publish: true) }
        }
    }

    func interfaceDidDisappear(_ id: String) {
        if let windowRemote {
            guard monitoringController.demand(for: id) != nil else { return }
            monitoringController.interfaceDidDisappear(id)
            windowRemote.send(.telemetry(id: id, demand: .none))
            return
        }
        monitoringController.interfaceDidDisappear(id)
        stopMonitoringIfIdle()
    }

    func bootstrap(
        initialThermalCondition: SystemThermalCondition = .nominal,
        prepareInitialControl: (@MainActor () async -> Void)? = nil
    ) async {
        if !hasLoadedInitialControl, bootstrapTask == nil {
            systemThermalCondition = initialThermalCondition
        }
        await bootstrap(publish: true, prepareInitialControl: prepareInitialControl)
        if !hasLoadedInitialControl, issue != nil { startMonitoring() }
    }

    private func bootstrap(
        publish: Bool,
        prepareInitialControl: (@MainActor () async -> Void)? = nil
    ) async {
        guard !isSuspendedForSleep, !isTerminating else { return }
        if let bootstrapTask {
            await bootstrapTask.value
            return
        }
        guard !hasLoadedInitialControl else { return }
        let task = Task {
            isPreparingFanControl = prepareInitialControl != nil
            defer { isPreparingFanControl = false }
            await loadInitialControl(publish: publish, prepareInitialControl: prepareInitialControl)
        }
        bootstrapTask = task
        await task.value
        bootstrapTask = nil
    }

    private func loadInitialControl(
        publish: Bool,
        prepareInitialControl: (@MainActor () async -> Void)?
    ) async {
        await waitForRefreshToFinish()
        let readSucceeded = await refresh(publish: publish, appliesActiveControl: false)
        guard !isSuspendedForSleep, !isTerminating else { return }
        if let prepareInitialControl {
            await prepareInitialControl()
            guard !isSuspendedForSleep, !isTerminating else { return }
            // A slow helper must not make us apply the saved profile using stale readings.
            if readSucceeded,
               Date.now.timeIntervalSince(latestSnapshot.capturedAt) > safetyPolicy.maximumSnapshotAge {
                guard await refresh(publish: publish, appliesActiveControl: false) else { return }
            }
        }
        guard readSucceeded, !isSuspendedForSleep, !isTerminating else { return }
        let current = latestSnapshot.fans.isEmpty ? snapshot : latestSnapshot
        guard !current.fans.isEmpty else {
            stopMonitoringIfIdle()
            return
        }
        let initialControl = presetController.loadInitialControl(for: current.fans)
        hasLoadedInitialControl = true
        if isSuspendedForSystemThermals
            || systemThermalCondition == .serious || systemThermalCondition == .critical {
            if case .preset(let id) = initialControl {
                _ = presetController.activate(id)
            }
            await restoreAutomaticControlForSystemThermals()
            return
        }
        isRestoringFanControl = prepareInitialControl != nil && controlAccess.isEnabled
        isPreparingFanControl = false
        defer { isRestoringFanControl = false }
        switch initialControl {
        case .preset(let id):
            await applyPreset(id, to: current)
        case .personalised:
            notifyControlSelectionChanged()
            await applyActiveTargets(to: current, publishDecision: publish)
            updateMonitoringForCurrentProfiles()
        }
    }

    func refresh() async {
        if let windowRemote { _ = await windowRemote.request(.refresh); return }
        _ = await refresh(publish: true, forceFullTemperatureRead: true)
    }

    @discardableResult
    func refresh(
        publish: Bool,
        forceFullTemperatureRead: Bool = false,
        appliesActiveControl: Bool = true,
        allowsDuringUserControl: Bool = false
    ) async -> Bool {
        guard
            !isSuspendedForSleep,
            !isRefreshing,
            allowsDuringUserControl || !controlRequests.isApplying
        else { return false }
        let refreshSleepTransitionRevision = sleepTransitionRevision
        isRefreshing = true
        defer { finishRefresh() }
        // Bound the wait for each read while manual fans need helper heartbeats.
        let readTimeout: Duration? = acknowledgedFanTargets.isEmpty ? nil : .seconds(2)
        if shouldReadFanTelemetry(
            publish: publish, force: forceFullTemperatureRead, hasKnownFans: !latestSnapshot.fans.isEmpty
        ) {
            lastFanTelemetryReadAt = .now
            do {
                let fanTelemetry = try await fanTelemetryRead.read(timeout: readTimeout) { [fanTelemetryReader] in
                    try await fanTelemetryReader.readFanTelemetry()
                }
                latestSnapshot.fans = fanTelemetry.fans
                if issue == .fanTelemetryUnavailable {
                    setIssue(nil, operation: "fan_telemetry_recovered")
                }
            } catch {
                if issue != .systemControlUnconfirmed {
                    setIssue(DashboardIssue(error: error), operation: "read_fan_telemetry", error: error)
                }
            }
        }
        let readScope = temperatureReadScope(forceFull: forceFullTemperatureRead)
        let temperatures: TemperatureSnapshot
        do {
            temperatures = try await temperatureRead.read(timeout: readTimeout) { [temperatureReader] in
                try await temperatureReader.readTemperatures(scope: readScope, recordHistory: publish)
            }
        } catch {
            guard !isSuspendedForSleep, refreshSleepTransitionRevision == sleepTransitionRevision else {
                return false
            }
            latestSnapshot.capturedAt = .distantPast
            for index in latestSnapshot.sensors.indices {
                latestSnapshot.sensors[index].isStale = true
            }
            if case TelemetryRead<TemperatureSnapshot>.ReadError.timedOut = error {
                AppLog.dashboard.warning("Temperature polling timed out while manual fan control was active")
            }
            updateMenuTemperatureStatuses(from: .empty)
            publishMenuBarTemperature(from: .empty)
            if issue != .systemControlUnconfirmed, issue != .systemThermalProtectionRestoredSystem,
               issue != .temperatureControlDegraded {
                setIssue(DashboardIssue(error: error), operation: "read_temperatures", error: error)
            }
            if publish { publishSnapshot(latestSnapshot) }
            await applyMonitoredTargets(
                to: ThermalSnapshot(sensors: [], fans: latestSnapshot.fans, capturedAt: .now),
                publish: publish, enabled: appliesActiveControl
            )
            return false
        }
        guard !isSuspendedForSleep, refreshSleepTransitionRevision == sleepTransitionRevision else {
            return false
        }
        if readScope.readsFullInventory {
            latestSnapshot.sensors = temperatures.sensors
            rebuildLatestSensorIndex(for: latestSnapshot.sensors)
        } else {
            mergeTemperatureUpdates(temperatures.sensors, scope: readScope, into: &latestSnapshot.sensors)
        }
        latestSnapshot.capturedAt = temperatures.capturedAt
        fanApplicationController.observeTemperatures(temperatures.sensors)
        let controlSnapshot = ThermalSnapshot(
            sensors: temperatures.sensors, fans: latestSnapshot.fans, capturedAt: temperatures.capturedAt
        )
        publishMenuBarTemperature(from: controlSnapshot)
        if publish {
            updateMenuTemperatureStatuses(from: controlSnapshot)
            publishSnapshot(latestSnapshot)
            lastPublishedAt = .now
        }
        if issue == .temperatureUnavailable, !requiresContinuousMonitoring {
            setIssue(nil, operation: "temperature_read_recovered")
        }
        await applyMonitoredTargets(to: controlSnapshot, publish: publish, enabled: appliesActiveControl)
        return true
    }

    private func applyMonitoredTargets(to snapshot: ThermalSnapshot, publish: Bool, enabled: Bool) async {
        if enabled, !isRestoringFanControl,
           (!isSuspendedForSystemThermals || issue == .systemControlUnconfirmed), isControlRetryDue {
            await applyActiveTargets(to: snapshot, publishDecision: publish)
        }
    }

    func waitForRefreshToFinish() async {
        while isRefreshing {
            await withCheckedContinuation { continuation in
                refreshWaiters.append(continuation)
            }
        }
    }

    private func finishRefresh() {
        isRefreshing = false
        let waiters = refreshWaiters
        refreshWaiters.removeAll(keepingCapacity: true)
        for waiter in waiters {
            waiter.resume()
        }
    }

    var isInterfaceVisible: Bool {
        monitoringController.isInterfaceVisible
    }

    var requiresContinuousMonitoring: Bool {
        presetController.requiresContinuousMonitoring || issue == .systemControlUnconfirmed
    }

    func stopMonitoringIfIdle() {
        if !isInterfaceVisible, menuBarTemperatureSource == nil, !requiresContinuousMonitoring,
           hasLoadedInitialControl || issue == nil {
            stopMonitoring()
        }
    }

    func updateMonitoringForCurrentProfiles() {
        if requiresContinuousMonitoring || menuBarTemperatureSource != nil {
            startMonitoring()
        } else {
            stopMonitoringIfIdle()
        }
    }

    private func rebuildLatestSensorIndex(for sensors: [Sensor]) {
        latestSensorIndicesByID.removeAll(keepingCapacity: true)
        latestSensorIndicesByID.reserveCapacity(sensors.count)
        for (index, sensor) in sensors.enumerated() {
            latestSensorIndicesByID[sensor.id] = index
        }
    }

    private func mergeTemperatureUpdates(
        _ updates: [Sensor], scope: TemperatureReadScope, into sensors: inout [Sensor]
    ) {
        if latestSensorIndicesByID.count != sensors.count {
            rebuildLatestSensorIndex(for: sensors)
        }
        let updatedIDs = Set(updates.map(\.id))
        for index in sensors.indices {
            let sensor = sensors[index]
            if scope.includes(sensorID: sensor.id, category: sensor.category), !updatedIDs.contains(sensor.id) {
                sensors[index].isStale = true
            }
        }
        for update in updates {
            if let index = latestSensorIndicesByID[update.id] {
                sensors[index] = update
            } else {
                latestSensorIndicesByID[update.id] = sensors.endIndex
                sensors.append(update)
            }
        }
    }

    func trimTemperatureHistory(keepingLast count: Int) async {
        let retainedCount = max(1, count)
        await temperatureReader.trimTemperatureHistory(keepingLast: retainedCount)
        latestSnapshot = latestSnapshot.trimmingSensorHistories(keepingLast: retainedCount)
        let trimmedSnapshot = snapshot.trimmingSensorHistories(keepingLast: retainedCount)
        if trimmedSnapshot != snapshot {
            publishSnapshot(trimmedSnapshot)
        }
    }
}

private extension ThermalSnapshot {
    func trimmingSensorHistories(keepingLast count: Int) -> Self {
        var copy = self
        for index in copy.sensors.indices where copy.sensors[index].history.count > count {
            copy.sensors[index].history = Array(copy.sensors[index].history.suffix(count))
        }
        return copy
    }
}
