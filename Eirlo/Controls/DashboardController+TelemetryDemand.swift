import Foundation

extension DashboardController {
    var pollingInterval: Duration {
        guard requiresContinuousMonitoring else { return updateInterval }
        if isInterfaceVisible {
            return min(updateInterval, .seconds(1))
        }
        return menuBarTemperatureSource == nil
            ? hiddenCustomUpdateInterval : min(hiddenCustomUpdateInterval, updateInterval)
    }

    var shouldPublishMonitoringRefresh: Bool {
        guard isInterfaceVisible else { return false }
        guard let lastPublishedAt else { return true }
        return ContinuousClock.now - lastPublishedAt >= updateInterval
    }

    func shouldReadFanTelemetry(
        publish: Bool,
        force: Bool,
        hasKnownFans: Bool
    ) -> Bool {
        if force || !hasKnownFans
            || (publish && (!isInterfaceVisible || monitoringController.requiresFullInventory)) {
            return true
        }
        guard requiresContinuousMonitoring else { return false }
        guard let lastFanTelemetryReadAt else { return true }
        return ContinuousClock.now - lastFanTelemetryReadAt
            >= hiddenFanTelemetryUpdateInterval
    }

    func temperatureReadScope(forceFull: Bool) -> TemperatureReadScope {
        var categories: Set<SensorCategory> = []
        var sensorIDs: Set<String> = []
        var needsFullInventory = forceFull || monitoringController.requiresFullInventory
            || latestSnapshot.sensors.isEmpty || !temperatureLosses.isEmpty
        var sources = Array(monitoringController.temperatureSources)
        if let menuBarTemperatureSource { sources.append(menuBarTemperatureSource) }
        sources.append(contentsOf: presetController.activeProfileValues.flatMap(\.temperatureSources))
        for source in sources {
            switch source {
            case .hottest:
                needsFullInventory = true
            case .sensor(let sensorID):
                if sensorID.hasPrefix("hid:") || sensorID.hasPrefix("smc:") {
                    sensorIDs.insert(sensorID)
                } else if let sensor = latestSnapshot.sensors.first(where: { $0.id == sensorID }) {
                    categories.insert(sensor.category)
                } else {
                    needsFullInventory = true
                }
            default:
                categories.formUnion(source.groupedCategories)
            }
        }

        if needsFullInventory || (categories.isEmpty && sensorIDs.isEmpty) {
            let explicitSMCSensors = Set(sensorIDs.filter { $0.hasPrefix("smc:") })
            return explicitSMCSensors.isEmpty ? .all : .allIncluding(sensorIDs: explicitSMCSensors)
        }
        return .targeted(categories: categories, sensorIDs: sensorIDs)
    }
}
