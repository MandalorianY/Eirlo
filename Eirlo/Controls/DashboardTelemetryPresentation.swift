import Foundation
import Observation

struct SensorPresentation: Equatable, Identifiable, ThermalSensorValue {
    let id: String
    let name: String
    let category: SensorCategory
    let temperature: Double
    let isStale: Bool

    init(_ sensor: Sensor) {
        id = sensor.id
        name = sensor.name
        category = sensor.category
        temperature = sensor.temperature
        isStale = sensor.isStale
    }
}

struct SensorInventoryItem: Equatable, Identifiable, Sendable {
    let id: String
    let name: String
    let category: SensorCategory

    init(_ sensor: Sensor) {
        id = sensor.id
        name = sensor.name
        category = sensor.category
    }
}

struct FanInventoryItem: Equatable, Identifiable, Sendable {
    let id: Fan.ID
    let name: String
    let minimumRPM: Int
    let maximumRPM: Int

    var rpmRange: ClosedRange<Int> { minimumRPM...maximumRPM }

    init(_ fan: Fan) {
        id = fan.id
        name = fan.name
        minimumRPM = fan.minimumRPM
        maximumRPM = fan.maximumRPM
    }
}

struct SensorSection: Equatable, Identifiable, Sendable {
    let category: SensorCategory
    let sensors: [SensorPresentation]

    var id: SensorCategory { category }
}

private struct SensorSectionOrder {
    let category: SensorCategory
    let sensorIDs: [String]
}

@MainActor
@Observable
final class DashboardTelemetryPresentation {
    private(set) var sensors: [SensorPresentation] = []
    private(set) var fans: [Fan] = []
    private(set) var sensorInventory: [SensorInventoryItem] = []
    private(set) var fanInventory: [FanInventoryItem] = []
    private(set) var sensorSections: [SensorSection] = []
    private(set) var hasFans = false
    @ObservationIgnored private var sensorSectionOrder: [SensorSectionOrder] = []

    @discardableResult
    func publish(_ snapshot: ThermalSnapshot) -> Bool {
        let newSensors = snapshot.sensors.map(SensorPresentation.init)
        let inventory = snapshot.sensors.map(SensorInventoryItem.init)
        if sensorInventory != inventory {
            sensorInventory = inventory
            sensorSectionOrder = Self.makeSensorSectionOrder(from: newSensors)
        }
        let publishedSensorChange = sensors != newSensors
        if publishedSensorChange {
            sensors = newSensors
            updateSensorSections(from: newSensors)
        }
        let newFanInventory = snapshot.fans.map(FanInventoryItem.init)
        if fanInventory != newFanInventory { fanInventory = newFanInventory }
        if fans != snapshot.fans { fans = snapshot.fans }
        let newHasFans = !snapshot.fans.isEmpty
        if hasFans != newHasFans { hasFans = newHasFans }
        return publishedSensorChange
    }

    private func updateSensorSections(from sensors: [SensorPresentation]) {
        let sensorsByID = Dictionary(sensors.map { ($0.id, $0) }, uniquingKeysWith: { _, latest in latest })
        let updatedSections = sensorSectionOrder.compactMap { order in
            let sensors = order.sensorIDs.compactMap { sensorsByID[$0] }
            return sensors.isEmpty ? nil : SensorSection(category: order.category, sensors: sensors)
        }
        if updatedSections != sensorSections { sensorSections = updatedSections }
    }

    private static func makeSensorSectionOrder(from sensors: [SensorPresentation]) -> [SensorSectionOrder] {
        let groupedSensors = Dictionary(grouping: sensors, by: \.category)
        return SensorCategory.allCases.compactMap { category in
            let sensors = groupedSensors[category, default: []].sorted(by: sensorSort)
            return sensors.isEmpty
                ? nil
                : SensorSectionOrder(category: category, sensorIDs: sensors.map(\.id))
        }
    }

    private static func sensorSort(_ lhs: SensorPresentation, _ rhs: SensorPresentation) -> Bool {
        let lhsIsAverage = isCategoryCoreAverage(lhs)
        let rhsIsAverage = isCategoryCoreAverage(rhs)
        if lhsIsAverage != rhsIsAverage { return lhsIsAverage }
        return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
    }

    private static func isCategoryCoreAverage(_ sensor: SensorPresentation) -> Bool {
        sensor.name.caseInsensitiveCompare("\(sensor.category.rawValue) Core Average") == .orderedSame
    }
}
