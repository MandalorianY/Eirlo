import Foundation
import OSLog
import SMCFanKit
import SMCKit

private let thermalSensorLog = Logger(
    subsystem: AppLog.subsystem,
    category: "ThermalSensors"
)

actor SMCTemperatureReader {
    private let historyLimit: Int
    private let catalog: [SensorKey]
    private var connection: SMCConnection?
    private var discoveredSMCSensors: [SMCTemperatureDefinition]?
    private var histories: [String: [TemperatureSample]] = [:]
    private var keyReader = CachedSMCReader()
    private let nativeReader = NativeThermalSensorReader()
    private var observedCategories: Set<SensorCategory> = []
    private var unavailableCategories: Set<SensorCategory> = []
    private var staleCategories: Set<SensorCategory> = []
    private var readingRetainer = TemperatureReadingRetainer()

    init(historyLimit: Int = 36, catalog: [SensorKey] = SensorCatalog.keysForCurrentHardware()) {
        self.historyLimit = max(1, historyLimit)
        var seen: Set<String> = []
        self.catalog = catalog.filter {
            $0.type == .temperature && seen.insert($0.key).inserted
        }
    }

    func readTemperatures(
        scope: TemperatureReadScope = .all,
        recordHistory: Bool = true
    ) throws -> TemperatureSnapshot {
        let capturedAt = Date.now
        let nativeReadings = nativeReader.readTemperatures(scope: scope)
        let nativeCategories = Set(nativeReadings.lazy.map(\.category).filter { $0 != .system })
        let smcReadings: [TemperatureReading]
        do {
            let connection = try connectedSMC()
            let result = readSMCTemperatures(
                connection: connection,
                excludingCategories: nativeCategories,
                scope: scope
            )
            smcReadings = result.readings
            if result.shouldResetConnection {
                resetSMCConnection()
            }
        } catch {
            resetSMCConnection()
            thermalSensorLog.warning(
                "SMC temperature connection failed; native sensors remain active: \(error.localizedDescription, privacy: .public)"
            )
            smcReadings = []
        }
        let mergedReadings = smcReadings.isEmpty
            ? nativeReadings
            : TemperatureReadingMerger.merge(native: nativeReadings, smc: smcReadings, scope: scope)
        let readings = readingRetainer.retainMissingCategories(
            in: mergedReadings,
            scope: scope,
            capturedAt: capturedAt
        )
        logTemperatureAvailability(in: readings, scope: scope)
        let sensors = readings.map {
            sensor(from: $0, capturedAt: capturedAt, recordHistory: recordHistory)
        }
        guard !sensors.isEmpty else { throw HardwareGatewayError.sensorUnavailable }
        return TemperatureSnapshot(sensors: sensors, capturedAt: capturedAt)
    }

    func trimHistories(keepingLast count: Int) {
        let retainedCount = max(1, min(count, historyLimit))
        for key in histories.keys {
            histories[key] = Array(histories[key, default: []].suffix(retainedCount))
        }
    }

    private func connectedSMC() throws -> SMCConnection {
        if let connection { return connection }
        let newConnection = try SMCConnection()
        connection = newConnection
        return newConnection
    }

    private func resetSMCConnection() {
        connection = nil
        keyReader = CachedSMCReader()
    }

    private func readSMCTemperatures(
        connection: SMCConnection,
        excludingCategories: Set<SensorCategory>,
        scope: TemperatureReadScope
    ) -> (readings: [TemperatureReading], shouldResetConnection: Bool) {
        let definitions: [SMCTemperatureDefinition]
        if let discoveredSMCSensors {
            definitions = discoveredSMCSensors
        } else {
            definitions = discoverSMCTemperatures(connection: connection)
            discoveredSMCSensors = definitions
        }

        var shouldResetConnection = false
        var readings: [TemperatureReading] = []
        for definition in definitions {
            guard scope.explicitlyIncludes(sensorID: definition.sensorID)
                || (!excludingCategories.contains(definition.category)
                    && scope.includes(sensorID: definition.sensorID, category: definition.category)) else { continue }
            let bytes: [UInt8]
            let size: UInt32
            do {
                (bytes, size) = try keyReader.readKey(
                    definition.key,
                    connection: connection
                )
            } catch {
                let transportFailure = Self.isSMCTransportFailure(error)
                shouldResetConnection = transportFailure
                thermalSensorLog.debug(
                    "SMC temperature key \(definition.key, privacy: .public) read failed: \(error.localizedDescription, privacy: .public)"
                )
                if transportFailure { break }
                continue
            }
            guard let temperature = AppleSiliconSMCTemperatureDecoder.decode(
                bytes: bytes,
                size: size,
                dataType: definition.dataType
            ), TemperatureReading.isPlausible(temperature) else {
                thermalSensorLog.debug(
                    "SMC temperature key \(definition.key, privacy: .public) returned an invalid value"
                )
                continue
            }
            readings.append(TemperatureReading(
                id: definition.sensorID,
                name: definition.name,
                category: definition.category,
                temperature: temperature
            ))
        }
        return (readings, shouldResetConnection)
    }

    private static func isSMCTransportFailure(_ error: any Error) -> Bool {
        guard let smcError = error as? SMCError else { return false }
        return switch smcError {
        case .connectionFailed, .ioKit, .notOpen, .timeout:
            true
        case .firmware(let code):
            switch code {
            case .commCollision, .framingError, .spuriousData, .error:
                true
            case .success, .badArgumentError, .badCommand, .badParameter, .notFound,
                 .notReadable, .notWritable, .keySizeMismatch:
                false
            }
        }
    }

    private func logTemperatureAvailability(
        in readings: [TemperatureReading],
        scope: TemperatureReadScope
    ) {
        let readingsByCategory = Dictionary(grouping: readings, by: \.category)
        observedCategories.formUnion(readingsByCategory.keys)
        for category in observedCategories where scope.includesCategory(category) {
            let name = category.rawValue
            guard let categoryReadings = readingsByCategory[category] else {
                staleCategories.remove(category)
                if unavailableCategories.insert(category).inserted {
                    thermalSensorLog.warning(
                        "\(name, privacy: .public) temperature readings became unavailable"
                    )
                }
                continue
            }
            let isStale = categoryReadings.allSatisfy(\.isStale)
            if isStale, staleCategories.insert(category).inserted {
                let oldestAge = categoryReadings.compactMap(\.sampledAt).map {
                    Date.now.timeIntervalSince($0)
                }.max() ?? 0
                thermalSensorLog.warning(
                    "\(name, privacy: .public) sample missed; retaining last reading age=\(oldestAge, privacy: .public)s"
                )
            } else if !isStale, staleCategories.remove(category) != nil {
                thermalSensorLog.notice(
                    "\(name, privacy: .public) live temperature readings resumed"
                )
            }
            if !isStale, unavailableCategories.remove(category) != nil {
                thermalSensorLog.notice(
                    "\(name, privacy: .public) temperature readings recovered"
                )
            }
        }
    }

    private func discoverSMCTemperatures(connection: SMCConnection) -> [SMCTemperatureDefinition] {
        var metadataByKey = Dictionary(uniqueKeysWithValues: catalog.map { sensor in
            let metadata = AppleSiliconSMCTemperatureMetadata.resolve(
                key: sensor.key,
                known: sensor
            )
            return (sensor.key, metadata)
        })
        let enumeratedKeys = Set(connection.enumerateKeys().filter { $0.hasPrefix("T") })

        if SMCConnection.hardwareModel().hasPrefix("Mac16") {
            metadataByKey = metadataByKey.filter { key, _ in
                !key.hasPrefix("Te") && !key.hasPrefix("Tp") && !key.hasPrefix("Tg")
            }
            for item in M4CoreSensorSelector.select(
                availableKeys: enumeratedKeys,
                efficiencyCount: Self.sysctlInteger("hw.perflevel1.physicalcpu") ?? 0,
                performanceCount: Self.sysctlInteger("hw.perflevel0.physicalcpu") ?? 0
            ) {
                metadataByKey[item.key] = (item.name, .cpu)
            }
            for item in M4GPUSensorSelector.select(availableKeys: enumeratedKeys) {
                metadataByKey[item.key] = (item.name, .gpu)
            }
            if enumeratedKeys.contains("Ts1P") {
                metadataByKey["Ts1P"] = ("Trackpad Actuator", .system)
            }
            if enumeratedKeys.contains("TPSP") {
                metadataByKey["TPSP"] = ("Power Supply Proximity", .system)
            }
        }

        let candidateKeys = metadataByKey.keys.filter {
            enumeratedKeys.isEmpty || enumeratedKeys.contains($0)
        }

        return candidateKeys.compactMap { key in
            guard let (_, output) = try? connection.fetchKeyInfo(key) else { return nil }
            let dataType = AppleSiliconSMCTemperatureDecoder.dataType(
                from: output.keyInfo.dataType
            )
            guard AppleSiliconSMCTemperatureDecoder.supports(dataType: dataType) else {
                return nil
            }
            guard let metadata = metadataByKey[key] else { return nil }
            return SMCTemperatureDefinition(
                key: key,
                sensorID: "smc:\(key)",
                name: metadata.name,
                category: metadata.category,
                dataType: dataType
            )
        }.sorted { lhs, rhs in
            if lhs.category != rhs.category {
                let lhsIndex = SensorCategory.allCases.firstIndex(of: lhs.category) ?? .max
                let rhsIndex = SensorCategory.allCases.firstIndex(of: rhs.category) ?? .max
                return lhsIndex < rhsIndex
            }
            return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        }
    }

    private static func sysctlInteger(_ name: String) -> Int? {
        var value: Int32 = 0
        var size = MemoryLayout<Int32>.size
        guard sysctlbyname(name, &value, &size, nil, 0) == 0 else { return nil }
        return Int(value)
    }

    private func sensor(
        from reading: TemperatureReading,
        capturedAt: Date,
        recordHistory: Bool
    ) -> Sensor {
        var history = histories[reading.id, default: []]
        if recordHistory, !reading.isStale {
            if history.count >= historyLimit {
                history.removeFirst(history.count - historyLimit + 1)
            }
            history.append(TemperatureSample(capturedAt: capturedAt, value: reading.temperature))
            histories[reading.id] = history
        }
        return Sensor(
            id: reading.id,
            name: reading.name,
            category: reading.category,
            temperature: reading.temperature,
            history: history,
            sampledAt: reading.sampledAt ?? capturedAt,
            isStale: reading.isStale
        )
    }

}

private struct SMCTemperatureDefinition: Sendable {
    let key: String
    let sensorID: String
    let name: String
    let category: SensorCategory
    let dataType: String
}
