import Foundation

enum ThermalSource: Hashable, Sendable, Identifiable {
    case smart
    case cpu
    case gpu
    case hottest
    case sensor(String)

    var category: SensorCategory? {
        switch self {
        case .cpu: .cpu
        case .gpu: .gpu
        case .smart, .hottest, .sensor: nil
        }
    }

    var groupedCategories: [SensorCategory] {
        if self == .smart { return [.cpu, .gpu] }
        return category.map { [$0] } ?? []
    }

    var id: String {
        switch self {
        case .smart: "source.smart"
        case .cpu: "source.cpu"
        case .gpu: "source.gpu"
        case .hottest: "source.hottest"
        case .sensor(let sensorID): "source.sensor.\(sensorID)"
        }
    }

    init?(storedID: String) {
        switch storedID {
        case "source.smart": self = .smart
        case "source.cpu": self = .cpu
        case "source.gpu": self = .gpu
        case "source.hottest": self = .hottest
        default:
            let prefix = "source.sensor."
            guard storedID.hasPrefix(prefix) else { return nil }
            let sensorID = String(storedID.dropFirst(prefix.count))
            guard !sensorID.isEmpty else { return nil }
            self = .sensor(sensorID)
        }
    }
}
