import Foundation

// Localize at the display boundary. Sensor matching, preset persistence and accessibility
// identifiers must not change when the user switches languages.
extension Preset {
    var displayName: String {
        guard isBuiltIn else { return name }
        switch kind {
        case .system: return String(localized: "System")
        case .balanced: return String(localized: "Balanced")
        case .performance: return String(localized: "Performance")
        case .maximum: return String(localized: "Max Cooling")
        case .custom: return name
        }
    }
}

extension SensorCategory {
    var displayName: String {
        switch self {
        case .cpu, .gpu: rawValue
        case .memory: String(localized: "Memory")
        case .battery: String(localized: "Battery")
        case .storage: String(localized: "Storage")
        case .system: String(localized: "System")
        }
    }
}

extension Fan {
    var displayName: String { HardwareLabel.fan(name) }
}

extension FanInventoryItem {
    var displayName: String { HardwareLabel.fan(name) }
}

extension SensorInventoryItem {
    var displayName: String { HardwareLabel.sensor(name) }
}

extension SensorPresentation {
    var displayName: String { HardwareLabel.sensor(name) }
}

enum HardwareLabel {
    static func fan(_ name: String) -> String {
        switch name {
        case "Fan": return String(localized: "Fan")
        case "Left fan": return String(localized: "Left fan")
        case "Right fan": return String(localized: "Right fan")
        default:
            if name.hasPrefix("Fan "), let number = Int(name.dropFirst(4)) {
                return String(localized: "Fan \(number)")
            }
            return name
        }
    }

    static func sensor(_ name: String) -> String {
        switch name {
        case "CPU Core": return String(localized: "CPU Core")
        case "Mainboard": return String(localized: "Mainboard")
        case "CPU package": return String(localized: "CPU package")
        case "CPU Core Average": return String(localized: "CPU Core Average")
        case "GPU Core Average": return String(localized: "GPU Core Average")
        case "GPU cluster": return String(localized: "GPU cluster")
        case "Performance cores": return String(localized: "Performance cores")
        case "Efficiency cores": return String(localized: "Efficiency cores")
        case "Unified memory": return String(localized: "Unified memory")
        case "Power manager": return String(localized: "Power manager")
        case "Power Manager Die Average": return String(localized: "Power Manager Die Average")
        case "Battery": return String(localized: "Battery")
        case "Battery 2": return String(localized: "Battery 2")
        case "Battery Gas Gauge": return String(localized: "Battery Gas Gauge")
        case "Internal SSD": return String(localized: "Internal SSD")
        case "Wi-Fi proximity", "Wi-Fi Proximity", "Airport Proximity": return String(localized: "Wi-Fi proximity")
        case "Trackpad Actuator": return String(localized: "Trackpad Actuator")
        case "Power Supply Proximity": return String(localized: "Power Supply Proximity")
        default:
            guard let space = name.lastIndex(of: " "), let index = Int(name[name.index(after: space)...]) else {
                return name
            }
            switch name[..<space] {
            case "CPU Efficiency Core": return String(localized: "CPU Efficiency Core \(index)")
            case "CPU Performance Core": return String(localized: "CPU Performance Core \(index)")
            case "GPU Core": return String(localized: "GPU Core \(index)")
            case "Neural Engine Core": return String(localized: "Neural Engine Core \(index)")
            case "Image Signal Processor Core": return String(localized: "Image Signal Processor Core \(index)")
            case "SoC Core", "SOC Core": return String(localized: "SoC Core \(index)")
            default: return name
            }
        }
    }
}
