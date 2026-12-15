import Foundation

struct TemperatureSample: Identifiable, Hashable, Sendable {
    let id: UUID
    let capturedAt: Date
    let value: Double

    init(id: UUID = UUID(), capturedAt: Date = .now, value: Double) {
        self.id = id
        self.capturedAt = capturedAt
        self.value = value
    }
}

enum SensorCategory: String, CaseIterable, Hashable, Sendable {
    case cpu = "CPU"
    case gpu = "GPU"
    case memory = "Memory"
    case battery = "Battery"
    case storage = "Storage"
    case system = "System"

}

protocol ThermalSensorValue: Sendable {
    var id: String { get }
    var name: String { get }
    var category: SensorCategory { get }
    var temperature: Double { get }
    var isStale: Bool { get }
}

struct Sensor: Identifiable, Hashable, ThermalSensorValue {
    let id: String
    let name: String
    let category: SensorCategory
    var temperature: Double
    var history: [TemperatureSample]
    var sampledAt: Date
    var isStale: Bool

    init(
        id: String,
        name: String,
        category: SensorCategory,
        temperature: Double,
        history: [TemperatureSample] = [],
        sampledAt: Date = .now,
        isStale: Bool = false
    ) {
        self.id = id
        self.name = name
        self.category = category
        self.temperature = temperature
        self.history = history
        self.sampledAt = sampledAt
        self.isStale = isStale
    }
}
