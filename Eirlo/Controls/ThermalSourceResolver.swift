import Foundation

struct ThermalReading: Equatable, Sendable, Identifiable {
    let id: String
    let name: String
    let temperature: Double
    let isStale: Bool

    /// Compact displays without room for a last-reading indicator.
    var liveTemperature: Double? { isStale ? nil : temperature }

    init(id: String, name: String, temperature: Double, isStale: Bool = false) {
        self.id = id
        self.name = name
        self.temperature = temperature
        self.isStale = isStale
    }
}

struct ThermalSourceResolver {
    let validTemperatureRange: ClosedRange<Double>

    init(validTemperatureRange: ClosedRange<Double> = 1...115) {
        self.validTemperatureRange = validTemperatureRange
    }

    func readings(for source: ThermalSource, in snapshot: ThermalSnapshot) -> [ThermalReading] {
        readings(for: source, in: snapshot.sensors)
    }

    func readings<S: ThermalSensorValue>(
        for sources: [ThermalSource], in sensors: [S]
    ) -> [ThermalSource: [ThermalReading]]? {
        var result: [ThermalSource: [ThermalReading]] = [:]
        for source in sources {
            let readings = readings(for: source, in: sensors)
            guard !readings.isEmpty else { return nil }
            result[source] = readings
        }
        return result
    }

    func readings<S: ThermalSensorValue>(for source: ThermalSource, in sensors: [S]) -> [ThermalReading] {
        switch source {
        case .hottest:
            guard let sensor = hottestSensor(in: sensors) else { return [] }
            return [reading(from: sensor)]
        case .sensor(let sensorID):
            guard let sensor = sensors.first(where: {
                $0.id == sensorID && isValid($0)
            }) else { return [] }
            return [reading(from: sensor)]
        default:
            return source.groupedCategories.compactMap { groupReading(for: $0, in: sensors) }
        }
    }

    func preview(for source: ThermalSource, in snapshot: ThermalSnapshot) -> ThermalReading? {
        preview(for: source, in: snapshot.sensors)
    }

    func preview<S: ThermalSensorValue>(for source: ThermalSource, in sensors: [S]) -> ThermalReading? {
        readings(for: source, in: sensors).max(by: { $0.temperature < $1.temperature })
    }

    func hottestTemperature(in snapshot: ThermalSnapshot) -> Double? {
        hottestSensor(in: snapshot.sensors)?.temperature
    }

    func groupReading<S: ThermalSensorValue>(
        for category: SensorCategory,
        in sensors: [S]
    ) -> ThermalReading? {
        guard let sensor = hottestSensor(in: sensors, category: category) else { return nil }
        return ThermalReading(
            id: "group.\(category.rawValue.lowercased())",
            name: category.rawValue,
            temperature: sensor.temperature,
            isStale: sensor.isStale
        )
    }

    private func hottestSensor<S: ThermalSensorValue>(
        in sensors: [S],
        category: SensorCategory? = nil
    ) -> S? {
        var hottest: S?
        for sensor in sensors
        where isValid(sensor) && (category == nil || sensor.category == category) {
            if sensor.temperature > (hottest?.temperature ?? -.infinity) {
                hottest = sensor
            }
        }
        return hottest
    }

    private func isValid(_ sensor: some ThermalSensorValue) -> Bool {
        validTemperatureRange.contains(sensor.temperature)
    }

    private func reading(from sensor: some ThermalSensorValue) -> ThermalReading {
        ThermalReading(
            id: sensor.id,
            name: sensor.name,
            temperature: sensor.temperature,
            isStale: sensor.isStale
        )
    }
}
