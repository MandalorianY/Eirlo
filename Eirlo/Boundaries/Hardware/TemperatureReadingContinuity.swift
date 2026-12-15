import Foundation

struct TemperatureReadingRetainer {
    private let retentionDuration: TimeInterval
    private var cachedReadings: [SensorCategory: [TemperatureReading]] = [:]

    init(retentionDuration: TimeInterval = 5) {
        self.retentionDuration = max(0, retentionDuration)
    }

    mutating func retainMissingCategories(
        in readings: [TemperatureReading],
        scope: TemperatureReadScope,
        capturedAt: Date
    ) -> [TemperatureReading] {
        let liveReadings = readings.map { $0.sampled(at: capturedAt, isStale: false) }
        let liveByCategory = Dictionary(grouping: liveReadings, by: \.category)

        for (category, current) in liveByCategory {
            cachedReadings[category] = current
        }
        cachedReadings = cachedReadings.filter { _, readings in
            guard let sampledAt = readings.first?.sampledAt else { return false }
            return capturedAt.timeIntervalSince(sampledAt) <= retentionDuration
        }

        var result = liveReadings
        for (category, readings) in cachedReadings where liveByCategory[category] == nil {
            let retained = readings.filter {
                scope.includes(sensorID: $0.id, category: $0.category)
            }.map { $0.sampled(at: capturedAt, isStale: true) }
            result.append(contentsOf: retained)
        }
        return result.thermallySorted()
    }
}

enum TemperatureReadingMerger {
    static func merge(
        native: [TemperatureReading],
        smc: [TemperatureReading],
        scope: TemperatureReadScope = .all
    ) -> [TemperatureReading] {
        let preferredNativeCategories = Set(
            native.map(\.category).filter { $0 != .system }
        )
        let nativeNames = Set(native.map { $0.name.lowercased() })
        var merged = native + smc.filter { reading in
            scope.explicitlyIncludes(sensorID: reading.id)
                || (!preferredNativeCategories.contains(reading.category)
                    && !nativeNames.contains(reading.name.lowercased()))
        }
        appendCoreAverageIfMissing(for: .cpu, readings: &merged) {
            $0.name.hasPrefix("CPU Efficiency Core")
                || $0.name.hasPrefix("CPU Performance Core")
        }
        appendCoreAverageIfMissing(for: .gpu, readings: &merged) {
            $0.category == .gpu
        }

        return merged
    }

    private static func appendCoreAverageIfMissing(
        for category: SensorCategory,
        readings: inout [TemperatureReading],
        including predicate: (TemperatureReading) -> Bool
    ) {
        guard !readings.contains(where: { $0.id == TemperatureReading.coreAverageID(for: category) }) else { return }
        let temperatures = readings.filter(predicate).map(\.temperature)
        if let average = TemperatureReading.coreAverage(for: category, values: temperatures) {
            readings.append(average)
        }
    }
}
