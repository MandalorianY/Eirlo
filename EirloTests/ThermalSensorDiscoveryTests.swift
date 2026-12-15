import XCTest
@testable import Eirlo

final class ThermalSensorDiscoveryTests: XCTestCase {
    func testReadingRetainerBridgesOneMissThenExpires() throws {
        var retainer = TemperatureReadingRetainer(retentionDuration: 5)
        let initialDate = Date(timeIntervalSince1970: 1_000)
        let liveGPU = TemperatureReading(
            id: "aggregate:gpu-core-average",
            name: "GPU Core Average",
            category: .gpu,
            temperature: 48
        )

        let live = retainer.retainMissingCategories(
            in: [liveGPU],
            scope: .all,
            capturedAt: initialDate
        )
        XCTAssertEqual(try XCTUnwrap(live.first).sampledAt, initialDate)
        XCTAssertFalse(try XCTUnwrap(live.first).isStale)

        let retained = retainer.retainMissingCategories(
            in: [],
            scope: .all,
            capturedAt: initialDate.addingTimeInterval(3)
        )
        XCTAssertEqual(retained.map(\.id), [liveGPU.id])
        XCTAssertEqual(try XCTUnwrap(retained.first).sampledAt, initialDate)
        XCTAssertTrue(try XCTUnwrap(retained.first).isStale)

        let expired = retainer.retainMissingCategories(
            in: [],
            scope: .all,
            capturedAt: initialDate.addingTimeInterval(6)
        )
        XCTAssertTrue(expired.isEmpty)
    }

    func testReadingRetainerKeepsStorageOnlyWhenRequested() throws {
        var retainer = TemperatureReadingRetainer(retentionDuration: 5)
        let initialDate = Date(timeIntervalSince1970: 1_000)
        let storage = TemperatureReading(
            id: "native:internal-storage", name: "Internal SSD", category: .storage, temperature: 48
        )
        _ = retainer.retainMissingCategories(
            in: [storage],
            scope: .all,
            capturedAt: initialDate
        )

        let capturedAt = initialDate.addingTimeInterval(3)
        let batteryOnly = retainer.retainMissingCategories(
            in: [],
            scope: .targeted(categories: [.battery], sensorIDs: []),
            capturedAt: capturedAt
        )
        XCTAssertTrue(batteryOnly.isEmpty)

        let retained = try XCTUnwrap(retainer.retainMissingCategories(
            in: [],
            scope: .targeted(categories: [], sensorIDs: [storage.id]),
            capturedAt: capturedAt
        ).first)
        XCTAssertEqual(retained.id, storage.id)
        XCTAssertEqual(retained.sampledAt, initialDate)
        XCTAssertTrue(retained.isStale)
    }

    func testTemperatureReadScopeMatchesCategoriesAndExactHardwareIDs() {
        let scope = TemperatureReadScope.targeted(
            categories: [.cpu],
            sensorIDs: ["smc:Tg0G"]
        )

        XCTAssertTrue(scope.includes(sensorID: "hid:cpu", category: .cpu))
        XCTAssertTrue(scope.includes(sensorID: "smc:Tg0G", category: .gpu))
        XCTAssertFalse(scope.includes(sensorID: "hid:battery", category: .battery))
        XCTAssertFalse(scope.readsFullInventory)
        XCTAssertTrue(TemperatureReadScope.all.readsFullInventory)
    }

    func testHIDNormalizationNamesCategoriesAndAggregatesBroadSensorProducts() throws {
        let readings = HIDTemperatureNormalizer.normalize(
            values: [
                "Airport Proximity": 44,
                "eACC MTR Temp Sensor0": 50,
                "eACC MTR Temp Sensor1": 54,
                "pACC MTR Temp Sensor0": 58,
                "GPU MTR Temp Sensor0": 48,
                "PMGR SOC Die Temp Sensor0": 42,
                "PMGR SOC Die Temp Sensor1": 46,
                "Power Supply Proximity": 43,
                "Trackpad Actuator": 33,
                "gas gauge battery": 35,
                "NAND CH0 temp": 39,
                "NAND CH1 temp": 41,
                "broken": 500
            ],
            storageName: "APPLE SSD TEST",
            batteryTemperature: 34.5
        )

        XCTAssertEqual(readings.first(where: { $0.name == "CPU Efficiency Core 1" })?.category, .cpu)
        XCTAssertEqual(readings.first(where: { $0.name == "CPU Performance Core 1" })?.category, .cpu)
        XCTAssertEqual(readings.first(where: { $0.name == "GPU Core 1" })?.category, .gpu)
        XCTAssertEqual(readings.first(where: { $0.name == "Battery Gas Gauge" })?.category, .battery)
        XCTAssertEqual(readings.first(where: { $0.name == "Battery" })?.temperature, 34.5)
        XCTAssertEqual(readings.first(where: { $0.name == "APPLE SSD TEST" })?.temperature, 41)
        XCTAssertEqual(readings.first(where: { $0.name == "APPLE SSD TEST" })?.category, .storage)
        XCTAssertEqual(
            try XCTUnwrap(readings.first(where: { $0.name == "CPU Core Average" })).temperature,
            54,
            accuracy: 0.001
        )
        XCTAssertEqual(
            try XCTUnwrap(readings.first(where: { $0.name == "Power Manager Die Average" })).temperature,
            44,
            accuracy: 0.001
        )
        XCTAssertFalse(readings.contains(where: { $0.name == "broken" }))
        XCTAssertEqual(Set(readings.map(\.id)).count, readings.count)
    }

    func testCachedHIDDescriptorsPreserveTargetedCoreAggregates() throws {
        let values: [String: NSNumber] = [
            "eACC MTR Temp Sensor0": 50,
            "pACC MTR Temp Sensor0": 58,
            "GPU MTR Temp Sensor0": 48,
            "gas gauge battery": 35
        ]
        let descriptors = HIDTemperatureNormalizer.descriptors(for: Array(values.keys))
            .filter { $0.category == .cpu || $0.category == .gpu }

        let readings = HIDTemperatureNormalizer.normalize(
            values: values,
            descriptors: descriptors,
            storageName: nil,
            batteryTemperature: nil
        )

        XCTAssertTrue(readings.allSatisfy { $0.category == .cpu || $0.category == .gpu })
        XCTAssertEqual(
            try XCTUnwrap(readings.first { $0.id == "aggregate:cpu-core-average" }).temperature,
            54,
            accuracy: 0.001
        )
        XCTAssertEqual(
            try XCTUnwrap(readings.first { $0.id == "aggregate:gpu-core-average" }).temperature,
            48,
            accuracy: 0.001
        )
    }

    func testAppleSiliconSMCDecoderAcceptsOnlyNativeFloatTemperatures() throws {
        var source: Float = 44.25
        let bytes = withUnsafeBytes(of: &source) { Array($0) }
        XCTAssertEqual(
            try XCTUnwrap(AppleSiliconSMCTemperatureDecoder.decode(
                bytes: bytes,
                size: 4,
                dataType: "flt "
            )),
            44.25,
            accuracy: 0.001
        )
        XCTAssertNil(AppleSiliconSMCTemperatureDecoder.decode(
            bytes: [0, 1],
            size: 2,
            dataType: "flag"
        ))
    }

    func testNativeCategoriesWinWhileSMCFillsMissingCPUAndSystemReadings() {
        let native = [
            TemperatureReading(id: "native:battery", name: "Battery", category: .battery, temperature: 35),
            TemperatureReading(id: "hid:airport", name: "Airport Proximity", category: .system, temperature: 42)
        ]
        let smc = [
            TemperatureReading(id: "smc:TB1T", name: "Battery", category: .battery, temperature: 34),
            TemperatureReading(id: "smc:Tp01", name: "CPU Core", category: .cpu, temperature: 55),
            TemperatureReading(id: "smc:Ts0P", name: "Mainboard", category: .system, temperature: 40)
        ]

        let merged = TemperatureReadingMerger.merge(native: native, smc: smc)

        XCTAssertEqual(merged.filter { $0.category == .battery }.map(\.id), ["native:battery"])
        XCTAssertTrue(merged.contains(where: { $0.id == "smc:Tp01" }))
        XCTAssertTrue(merged.contains(where: { $0.id == "smc:Ts0P" }))
    }

    func testExplicitSMCSensorSurvivesNativeCategoryPreferenceDuringFullReads() {
        let native = TemperatureReading(id: "hid:gpu", name: "GPU 1", category: .gpu, temperature: 45)
        let selected = TemperatureReading(id: "smc:Tg0G", name: "GPU 1", category: .gpu, temperature: 57)
        let other = TemperatureReading(id: "smc:Tg0H", name: "GPU 2", category: .gpu, temperature: 50)

        let scope = TemperatureReadScope.allIncluding(sensorIDs: [selected.id])
        let merged = TemperatureReadingMerger.merge(native: [native], smc: [selected, other], scope: scope)

        XCTAssertTrue(scope.readsFullInventory)
        XCTAssertTrue(merged.contains(selected))
        XCTAssertTrue(merged.contains(native))
        XCTAssertFalse(merged.contains(other))
    }

    func testMergerAddsGPUCoreAverageWithoutRemovingIndividualCores() throws {
        let merged = TemperatureReadingMerger.merge(
            native: [
                TemperatureReading(
                    id: "hid:gpu-1",
                    name: "GPU Core 1",
                    category: .gpu,
                    temperature: 48
                ),
                TemperatureReading(
                    id: "hid:gpu-2",
                    name: "GPU Core 2",
                    category: .gpu,
                    temperature: 52
                )
            ],
            smc: []
        )

        XCTAssertTrue(merged.contains(where: { $0.id == "hid:gpu-1" }))
        XCTAssertTrue(merged.contains(where: { $0.id == "hid:gpu-2" }))
        XCTAssertEqual(
            try XCTUnwrap(merged.first {
                $0.id == "aggregate:gpu-core-average"
            }).temperature,
            50,
            accuracy: 0.001
        )

        let smcOnly = TemperatureReadingMerger.merge(
            native: [],
            smc: [
                TemperatureReading(
                    id: "smc:Tg0G",
                    name: "GPU 1",
                    category: .gpu,
                    temperature: 46
                ),
                TemperatureReading(
                    id: "smc:Tg0H",
                    name: "GPU 2",
                    category: .gpu,
                    temperature: 50
                )
            ]
        )
        XCTAssertEqual(
            try XCTUnwrap(smcOnly.first {
                $0.id == "aggregate:gpu-core-average"
            }).temperature,
            48,
            accuracy: 0.001
        )
    }

    func testM4CoreSelectionUsesRuntimeCoreCountsInsteadOfModelFamilyMaximums() {
        let selected = M4CoreSensorSelector.select(
            availableKeys: [
                "Te05", "Te0S", "Te09", "Te0H", "Te0V", "Te0X",
                "Tp01", "Tp05", "Tp09", "Tp0D", "Tp0X", "Tp0b"
            ],
            efficiencyCount: 6,
            performanceCount: 4
        )

        XCTAssertEqual(selected.filter { $0.name.contains("Efficiency") }.count, 6)
        XCTAssertEqual(selected.filter { $0.name.contains("Performance") }.count, 4)
        XCTAssertEqual(selected.last?.name, "CPU Performance Core 4")
        XCTAssertFalse(selected.contains(where: { $0.key == "Tp0X" }))
    }

    func testM4GPUDiscoveryAddsRuntimeKeysAndPreservesExistingNames() {
        let selected = M4GPUSensorSelector.select(availableKeys: [
            "Tg0G", "Tg0H", "Tg0d", "Tg0C", "Tg0D", "Tg0O", "Tg0P", "Tg0U", "Tg0V",
            "Tg04", "Tg1k", "TG0B", "Tg0?", "TgA1", "Tg04A", "Tp05"
        ])

        XCTAssertEqual(selected.map(\.key), [
            "Tg0G", "Tg0H", "Tg0d", "Tg04", "Tg0C", "Tg0D", "Tg0O", "Tg0P", "Tg0U", "Tg0V", "Tg1k"
        ])
        XCTAssertEqual(Array(selected.prefix(3)).map(\.name), ["GPU 1", "GPU 2", "GPU 3"])
        XCTAssertEqual(selected.last?.name, "GPU Tg1k")
    }
}
