import Foundation
import SMCFanKit
import SMCKit

enum M4CoreSensorSelector {
    static func select(
        availableKeys: Set<String>,
        efficiencyCount: Int,
        performanceCount: Int
    ) -> [(key: String, name: String)] {
        let efficiencyKeys = selectAvailable(
            from: ["Te05", "Te0S", "Te09", "Te0H", "Te0V", "Te0X"],
            availableKeys: availableKeys,
            count: efficiencyCount
        )
        let performanceKeys = selectAvailable(
            from: [
                "Tp01", "Tp05", "Tp09", "Tp0D", "Tp0H", "Tp0L", "Tp0P", "Tp0T",
                "Tp0X", "Tp0b", "Tp1j", "Tp1n", "Tp1t", "Tp1w", "Tp1z", "Tp22"
            ],
            availableKeys: availableKeys,
            count: performanceCount
        )
        return efficiencyKeys.enumerated().map {
            ($0.element, "CPU Efficiency Core \($0.offset + 1)")
        } + performanceKeys.enumerated().map {
            ($0.element, "CPU Performance Core \($0.offset + 1)")
        }
    }

    private static func selectAvailable(
        from preferredKeys: [String],
        availableKeys: Set<String>,
        count: Int
    ) -> [String] {
        Array(preferredKeys.filter(availableKeys.contains).prefix(max(0, count)))
    }
}

enum M4GPUSensorSelector {
    static func select(availableKeys: Set<String>) -> [(key: String, name: String)] {
        // Preserve the numbering of sensors already shown by Eirlo.
        let knownKeys = [
            "Tg0G", "Tg0H", "Tg0K", "Tg0L", "Tg0d", "Tg0e", "Tg0j", "Tg0k",
            "Tg0m", "Tg0n", "Tg0X", "Tg0Y", "Tg1U", "Tg1V", "Tg1c", "Tg1d"
        ].filter(availableKeys.contains)
        let additionalKeys = availableKeys.subtracting(knownKeys)
            .filter { $0.wholeMatch(of: /Tg[0-9][0-9A-Za-z]/) != nil }
            .sorted()
        return knownKeys.enumerated().map { (key: $0.element, name: "GPU \($0.offset + 1)") }
            + additionalKeys.map { (key: $0, name: "GPU \($0)") }
    }
}

enum AppleSiliconSMCTemperatureDecoder {
    static func dataType(from rawValue: UInt32) -> String {
        var bigEndianValue = rawValue.bigEndian
        return withUnsafeBytes(of: &bigEndianValue) { bytes in
            String(bytes: bytes.prefix(4), encoding: .ascii) ?? ""
        }
    }

    static func supports(dataType: String) -> Bool {
        dataType == "flt "
    }

    static func decode(bytes: [UInt8], size: UInt32, dataType: String) -> Double? {
        guard dataType == "flt ", size == 4, bytes.count >= 4 else { return nil }
        return Double(bytes.withUnsafeBytes { $0.loadUnaligned(as: Float.self) })
    }
}

enum AppleSiliconSMCTemperatureMetadata {
    static func resolve(key: String, known: SensorKey) -> (
        name: String,
        category: SensorCategory
    ) {
        if key == "TW0P" { return ("Wi-Fi Proximity", .system) }
        if key == "TB1T" { return ("Battery", .battery) }
        if key == "TB2T" { return ("Battery 2", .battery) }
        if key == "TH0x" { return ("Internal SSD", .storage) }

        return (known.name, category(for: known.group, key: key))
    }

    private static func category(for group: SensorGroup, key: String) -> SensorCategory {
        if key.hasPrefix("TB") { return .battery }
        if key.hasPrefix("TH") { return .storage }
        switch group {
        case .cpu: return .cpu
        case .gpu: return .gpu
        case .memory: return .memory
        case .system: return .system
        }
    }
}
