import Foundation

@MainActor
enum AppPreferences {
    static let domain: String = {
        #if DEBUG
        if CommandLine.arguments.contains("--uitesting") {
            return "\(AppLog.subsystem).uitesting.\(UUID())"
        }
        if ProcessInfo.processInfo.environment["EIRLO_USE_SIMULATION"] == "1" {
            return "\(AppLog.subsystem).simulation"
        }
        #endif
        return AppLog.subsystem
    }()

    static let store: UserDefaults = domain == AppLog.subsystem ? .standard : UserDefaults(suiteName: domain)!
}

enum AppPreferenceKey {
    static let hasCompletedQuickStart = "hasCompletedQuickStart"
    static let temperatureUnit = "temperatureUnit"
    static let showsLiveMenuBarTemperature = "showsLiveMenuBarTemperature"
    static let menuBarTemperatureSource = "menuBarTemperatureSource"
    static let menuTemperatureSources = "menuTemperatureSources"
}

enum MenuTemperatureSlot: Int, CaseIterable, Identifiable {
    case first
    case second
    case third
    case fourth

    var id: Int { rawValue }
    var number: Int { rawValue + 1 }
}

struct MenuTemperatureConfiguration: RawRepresentable, Equatable {
    var sources: [ThermalSource]

    init(sources: [ThermalSource] = MenuTemperaturePreferences.defaultSources) {
        self.sources = MenuTemperaturePreferences.normalized(sources)
    }

    init(rawValue: String) {
        sources = MenuTemperaturePreferences.sources(from: rawValue)
    }

    var rawValue: String {
        MenuTemperaturePreferences.encoded(sources)
    }
}

enum MenuTemperaturePreferences {
    static let minimumCount = 2
    static let maximumCount = 4
    static let defaultSources: [ThermalSource] = [.cpu, .gpu]

    static func sources(from storedValue: String) -> [ThermalSource] {
        guard
            let data = storedValue.data(using: .utf8),
            let storedIDs = try? JSONDecoder().decode([String].self, from: data)
        else { return defaultSources }

        return normalized(storedIDs.compactMap(ThermalSource.init(storedID:)))
    }

    static func encoded(_ sources: [ThermalSource]) -> String {
        let storedIDs = normalized(sources).map(\.id)
        guard
            let data = try? JSONEncoder().encode(storedIDs),
            let storedValue = String(data: data, encoding: .utf8)
        else { return "[\"source.cpu\",\"source.gpu\"]" }
        return storedValue
    }

    static func replacing(
        sourceAt index: Int,
        with source: ThermalSource,
        in sources: [ThermalSource]
    ) -> [ThermalSource] {
        var updatedSources = normalized(sources)
        guard updatedSources.indices.contains(index) else { return updatedSources }

        if let existingIndex = updatedSources.firstIndex(of: source), existingIndex != index {
            updatedSources.swapAt(index, existingIndex)
        } else {
            updatedSources[index] = source
        }
        return normalized(updatedSources)
    }

    static func addingSource(
        to sources: [ThermalSource],
        from availableSources: [ThermalSource]
    ) -> [ThermalSource] {
        var updatedSources = normalized(sources)
        guard updatedSources.count < maximumCount else { return updatedSources }
        guard let source = availableSources.first(where: { !updatedSources.contains($0) }) else {
            return updatedSources
        }
        updatedSources.append(source)
        return normalized(updatedSources)
    }

    static func removingSource(at index: Int, from sources: [ThermalSource]) -> [ThermalSource] {
        var updatedSources = normalized(sources)
        guard
            updatedSources.count > minimumCount,
            updatedSources.indices.contains(index)
        else { return updatedSources }
        updatedSources.remove(at: index)
        return normalized(updatedSources)
    }

    static func normalized(_ sources: [ThermalSource]) -> [ThermalSource] {
        var normalizedSources: [ThermalSource] = []
        normalizedSources.reserveCapacity(maximumCount)

        for source in sources where !normalizedSources.contains(source) {
            normalizedSources.append(source)
            if normalizedSources.count == maximumCount { return normalizedSources }
        }

        let fallbacks: [ThermalSource] = [.cpu, .gpu, .smart, .hottest]
        for fallback in fallbacks where normalizedSources.count < minimumCount {
            if !normalizedSources.contains(fallback) {
                normalizedSources.append(fallback)
            }
        }
        return normalizedSources
    }
}

enum TemperatureUnit: String, CaseIterable, Identifiable {
    case celsius
    case fahrenheit

    var id: Self { self }

    var name: String {
        switch self {
        case .celsius: String(localized: "Celsius")
        case .fahrenheit: String(localized: "Fahrenheit")
        }
    }

    var displayName: String {
        String(localized: "\(name) (\(symbol))")
    }

    var symbol: String {
        switch self {
        case .celsius: "°C"
        case .fahrenheit: "°F"
        }
    }

    func value(fromCelsius celsius: Double) -> Double {
        switch self {
        case .celsius: celsius
        case .fahrenheit: celsius * 9 / 5 + 32
        }
    }

    func formatted(_ celsius: Double, includesUnit: Bool = false) -> String {
        let value = Int(value(fromCelsius: celsius).rounded())
        let number = value.formatted(.number.grouping(.never))
        return includesUnit ? String(localized: "\(number)\(symbol)") : "\(number)°"
    }

    func accessibilityValue(_ celsius: Double) -> String {
        let value = Int(value(fromCelsius: celsius).rounded())
        switch value {
        case 0: return String(localized: "0 degrees \(name)")
        case -1, 1: return String(localized: "\(value) degree \(name)")
        default: return String(localized: "\(value) degrees \(name)")
        }
    }

    @MainActor static var saved: Self {
        guard
            let rawValue = AppPreferences.store.string(forKey: AppPreferenceKey.temperatureUnit),
            let unit = Self(rawValue: rawValue)
        else { return .celsius }
        return unit
    }
}
