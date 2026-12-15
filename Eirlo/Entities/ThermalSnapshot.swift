import Foundation

struct TemperatureSnapshot: Equatable, Sendable {
    var sensors: [Sensor]
    var capturedAt: Date
}

struct FanTelemetrySnapshot: Equatable, Sendable {
    var fans: [Fan]
    var capturedAt: Date
}

struct ThermalSnapshot: Equatable, Sendable {
    var sensors: [Sensor]
    var fans: [Fan]
    var capturedAt: Date

    static let empty = ThermalSnapshot(sensors: [], fans: [], capturedAt: .now)

    init(
        temperatures: TemperatureSnapshot,
        fanTelemetry: FanTelemetrySnapshot
    ) {
        sensors = temperatures.sensors
        fans = fanTelemetry.fans
        capturedAt = temperatures.capturedAt
    }

    init(sensors: [Sensor], fans: [Fan], capturedAt: Date) {
        self.sensors = sensors
        self.fans = fans
        self.capturedAt = capturedAt
    }

    var hottestSensor: Sensor? {
        sensors.max(by: { $0.temperature < $1.temperature })
    }

    var averageTemperature: Double {
        guard !sensors.isEmpty else { return 0 }
        return sensors.map(\.temperature).reduce(0, +) / Double(sensors.count)
    }
}
