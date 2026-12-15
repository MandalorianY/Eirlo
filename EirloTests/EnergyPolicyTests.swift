import XCTest
@testable import Eirlo

@MainActor
final class EnergyPolicyTests: XCTestCase {
    func testLiveMenuTemperatureUsesScopedReadsWithoutHistoryOrFanPolling() async throws {
        let gateway = TestHardwareGateway()
        let controller = DashboardController(gateway: gateway, repository: InMemoryPresetRepository())
        await controller.bootstrap()
        controller.updateInterval = .milliseconds(10)
        let firstRead = gateway.readCount
        let fanReads = gateway.fanReadCount

        controller.monitorMenuBarTemperature(.cpu)
        try await Task.sleep(for: .milliseconds(60))

        XCTAssertFalse(controller.isInterfaceVisible)
        XCTAssertEqual(controller.menuBarTemperature, 60)
        XCTAssertGreaterThan(gateway.readCount, firstRead)
        XCTAssertTrue(gateway.temperatureReadScopes.dropFirst(firstRead).allSatisfy {
            $0 == .targeted(categories: [.cpu], sensorIDs: [])
        })
        XCTAssertTrue(gateway.temperatureHistoryRecording.dropFirst(firstRead).allSatisfy { !$0 })
        XCTAssertEqual(gateway.fanReadCount, fanReads)

        controller.monitorMenuBarTemperature(nil)
        XCTAssertFalse(controller.isMonitoring)
        XCTAssertNil(controller.menuBarTemperature)
    }

    func testLiveMenuTemperaturePreservesCustomControlSafetyScope() async throws {
        var snapshot = ThermalSnapshot.fixture
        snapshot.sensors.append(Sensor(
            id: "native:battery", name: "Battery", category: .battery, temperature: 35
        ))
        let gateway = TestHardwareGateway(snapshot: snapshot)
        let controller = DashboardController(gateway: gateway, repository: InMemoryPresetRepository())
        await controller.bootstrap()
        await controller.setFixedRPM(3_200, for: "fan-left")
        controller.updateInterval = .milliseconds(10)
        controller.monitorMenuBarTemperature(.sensor("native:battery"))
        try await Task.sleep(for: .milliseconds(40))

        XCTAssertEqual(gateway.temperatureReadScopes.last, .targeted(
            categories: [.cpu, .gpu, .battery], sensorIDs: []
        ))
        XCTAssertEqual(controller.menuBarTemperature, 35)
        XCTAssertEqual(gateway.commands.last?.mode, .fixed)

        controller.monitorMenuBarTemperature(nil)
        XCTAssertTrue(controller.isMonitoring)
        await controller.restoreAutomaticControl()
    }

    func testHiddenSystemModeStopsPolling() async throws {
        let gateway = TestHardwareGateway()
        let controller = DashboardController(
            gateway: gateway,
            repository: InMemoryPresetRepository()
        )
        controller.updateInterval = .milliseconds(10)

        controller.interfaceDidAppear("test")
        try await Task.sleep(for: .milliseconds(60))
        controller.interfaceDidDisappear("test")
        let readsAfterClosing = gateway.readCount

        try await Task.sleep(for: .milliseconds(60))

        XCTAssertEqual(gateway.readCount, readsAfterClosing)
        XCTAssertFalse(controller.isMonitoring)
    }

    func testHiddenFixedModeKeepsSafetyMonitoring() async throws {
        let gateway = TestHardwareGateway()
        let controller = DashboardController(
            gateway: gateway,
            repository: InMemoryPresetRepository()
        )
        controller.updateInterval = .milliseconds(10)
        controller.hiddenCustomUpdateInterval = .milliseconds(10)
        await controller.bootstrap()
        await controller.setFixedRPM(3_200, for: "fan-left")
        controller.interfaceDidDisappear("test")
        let readsBeforeWaiting = gateway.readCount
        let scopesBeforeWaiting = gateway.temperatureReadScopes.count

        try await Task.sleep(for: .milliseconds(60))

        XCTAssertGreaterThan(gateway.readCount, readsBeforeWaiting)
        XCTAssertTrue(
            gateway.temperatureReadScopes.dropFirst(scopesBeforeWaiting).contains(
                .targeted(categories: [.cpu, .gpu], sensorIDs: [])
            )
        )
        XCTAssertTrue(controller.isMonitoring)
        await controller.restoreAutomaticControl()
        XCTAssertFalse(controller.isMonitoring)
    }

    func testHiddenSmartModeReadsOnlyCPUAndGPU() async throws {
        let gateway = TestHardwareGateway()
        let controller = DashboardController(
            gateway: gateway,
            repository: InMemoryPresetRepository()
        )
        controller.hiddenCustomUpdateInterval = .milliseconds(10)
        await controller.bootstrap()
        let balanced = try XCTUnwrap(controller.presets.first { $0.name == "Balanced" })
        await controller.applyPreset(balanced.id)
        let scopeStart = gateway.temperatureReadScopes.count

        try await Task.sleep(for: .milliseconds(60))

        let hiddenScopes = gateway.temperatureReadScopes.dropFirst(scopeStart)
        XCTAssertFalse(hiddenScopes.isEmpty)
        XCTAssertTrue(hiddenScopes.allSatisfy {
            $0 == .targeted(categories: [.cpu, .gpu], sensorIDs: [])
        })
        await controller.restoreAutomaticControl()
    }

    func testHiddenThresholdCurveIncludesPointSensorsInTemperatureReadScope() async {
        var snapshot = ThermalSnapshot.fixture
        snapshot.sensors.append(Sensor(
            id: "smc:memory", name: "Memory", category: .memory, temperature: 85
        ))
        let gateway = TestHardwareGateway(snapshot: snapshot)
        let controller = DashboardController(gateway: gateway, repository: InMemoryPresetRepository())
        await controller.bootstrap()
        let curve = FanCurve(source: .smart, points: [
            FanCurvePoint(temperature: 50, rpm: 3_000, source: .cpu),
            FanCurvePoint(temperature: 75, rpm: 5_000, source: .sensor("smc:memory"))
        ])

        await controller.updateCurve(curve, for: snapshot.fans[0].id)

        XCTAssertEqual(controller.temperatureReadScope(forceFull: false), .targeted(
            categories: [.cpu], sensorIDs: ["smc:memory"]
        ))
        XCTAssertEqual(controller.primaryDecision?.controllingSource, "Memory")
        await controller.restoreAutomaticControl()
    }

    func testHiddenSmartModeKeepsFrequentTemperatureControlButDecimatesFanTelemetry() async throws {
        let gateway = TestHardwareGateway()
        let controller = DashboardController(
            gateway: gateway,
            repository: InMemoryPresetRepository()
        )
        controller.hiddenCustomUpdateInterval = .milliseconds(10)
        controller.hiddenFanTelemetryUpdateInterval = .milliseconds(50)
        await controller.bootstrap()
        let performance = try XCTUnwrap(controller.presets.first { $0.name == "Performance" })
        await controller.applyPreset(performance.id)
        let temperatureReads = gateway.readCount
        let fanReads = gateway.fanReadCount
        let commands = gateway.commands.count

        try await Task.sleep(for: .milliseconds(85))

        XCTAssertGreaterThanOrEqual(gateway.readCount - temperatureReads, 5)
        XCTAssertLessThanOrEqual(gateway.fanReadCount - fanReads, 2)
        XCTAssertGreaterThanOrEqual(gateway.commands.count - commands, 5)
        await controller.restoreAutomaticControl()
    }

    func testOpeningInterfaceForcesImmediateFanTelemetryRefresh() async throws {
        let gateway = TestHardwareGateway()
        let controller = DashboardController(
            gateway: gateway,
            repository: InMemoryPresetRepository()
        )
        controller.hiddenCustomUpdateInterval = .milliseconds(10)
        controller.hiddenFanTelemetryUpdateInterval = .seconds(60)
        await controller.bootstrap()
        let performance = try XCTUnwrap(controller.presets.first { $0.name == "Performance" })
        await controller.applyPreset(performance.id)
        try await Task.sleep(for: .milliseconds(25))
        let hiddenFanReads = gateway.fanReadCount

        controller.interfaceDidAppear("menu")
        try await Task.sleep(for: .milliseconds(25))

        XCTAssertGreaterThan(gateway.fanReadCount, hiddenFanReads)
        controller.interfaceDidDisappear("menu")
        await controller.restoreAutomaticControl()
    }

    func testVisibleInterfaceAlwaysReadsCompleteSensorInventory() async throws {
        let gateway = TestHardwareGateway()
        let controller = DashboardController(
            gateway: gateway,
            repository: InMemoryPresetRepository()
        )
        controller.updateInterval = .milliseconds(10)
        await controller.bootstrap()
        await controller.setFixedRPM(3_200, for: "fan-left")
        controller.interfaceDidAppear("dashboard")

        try await Task.sleep(for: .milliseconds(40))

        XCTAssertEqual(gateway.temperatureReadScopes.last, .all)
        controller.interfaceDidDisappear("dashboard")
        await controller.restoreAutomaticControl()
    }

    func testHiddenCustomModeDoesNotRunPeriodicFullSweep() async throws {
        let gateway = TestHardwareGateway()
        let controller = DashboardController(
            gateway: gateway,
            repository: InMemoryPresetRepository()
        )
        controller.hiddenCustomUpdateInterval = .milliseconds(10)
        await controller.bootstrap()
        await controller.setFixedRPM(3_200, for: "fan-left")
        let scopeStart = gateway.temperatureReadScopes.count

        try await Task.sleep(for: .milliseconds(90))

        let hiddenScopes = Array(gateway.temperatureReadScopes.dropFirst(scopeStart))
        XCTAssertFalse(hiddenScopes.isEmpty)
        XCTAssertTrue(hiddenScopes.allSatisfy {
            $0 == .targeted(categories: [.cpu, .gpu], sensorIDs: [])
        })
        await controller.restoreAutomaticControl()
    }

    func testHiddenScopedReadCanReleaseEmergencyAfterRecovery() async throws {
        var hotSnapshot = ThermalSnapshot.fixture
        hotSnapshot.sensors[0].temperature = 96
        let gateway = TestHardwareGateway(snapshot: hotSnapshot)
        let controller = DashboardController(
            gateway: gateway,
            repository: InMemoryPresetRepository()
        )
        controller.hiddenCustomUpdateInterval = .milliseconds(10)
        await controller.bootstrap()
        await controller.setFixedRPM(3_200, for: "fan-left")
        XCTAssertEqual(gateway.commands.last?.targetRPM, hotSnapshot.fans[0].maximumRPM)

        gateway.snapshot.sensors[0].temperature = 80
        gateway.snapshot.sensors[1].temperature = 80
        gateway.snapshot.capturedAt = .now
        try await Task.sleep(for: .milliseconds(60))

        XCTAssertEqual(gateway.temperatureReadScopes.last, .targeted(
            categories: [.cpu, .gpu],
            sensorIDs: []
        ))
        XCTAssertEqual(gateway.commands.last?.targetRPM, 3_200)
        await controller.restoreAutomaticControl()
    }

    func testFairThermalStateForcesImmediateFullSafetySweep() async {
        let gateway = TestHardwareGateway()
        let controller = DashboardController(
            gateway: gateway,
            repository: InMemoryPresetRepository()
        )
        await controller.bootstrap()
        await controller.setFixedRPM(3_200, for: "fan-left")

        await controller.handleSystemThermalCondition(.fair)

        XCTAssertEqual(gateway.temperatureReadScopes.last, .all)
        XCTAssertTrue(controller.isMonitoring)
        await controller.restoreAutomaticControl()
    }

    func testSleepPreservesSelectedPresetAndWakeReappliesIt() async throws {
        let gateway = TestHardwareGateway()
        let repository = InMemoryPresetRepository()
        let controller = DashboardController(
            gateway: gateway,
            repository: repository
        )
        await controller.bootstrap()
        let performance = try XCTUnwrap(
            controller.presets.first { $0.name == "Performance" }
        )
        await controller.applyPreset(performance.id)

        await controller.prepareForSleep()

        XCTAssertTrue(gateway.didRestoreAutomatic)
        XCTAssertFalse(controller.isMonitoring)
        XCTAssertEqual(controller.selectedPreset?.name, "Performance")
        XCTAssertEqual(repository.controlSelection, .preset(performance.id))
        XCTAssertEqual(gateway.snapshot.fans.first?.mode, .automatic)

        gateway.snapshot.capturedAt = .now
        await controller.resumeAfterWake(thermalCondition: .nominal)

        XCTAssertEqual(controller.selectedPreset?.name, "Performance")
        XCTAssertEqual(repository.controlSelection, .preset(performance.id))
        XCTAssertEqual(gateway.commands.last?.mode, .curve)
        XCTAssertTrue(controller.isMonitoring)
        await controller.restoreAutomaticControl()
    }

    func testSleepPreservesPersonalisedControlAndWakeReappliesIt() async {
        let gateway = TestHardwareGateway()
        let repository = InMemoryPresetRepository()
        let controller = DashboardController(
            gateway: gateway,
            repository: repository
        )
        await controller.bootstrap()
        await controller.setFixedRPM(4_200, for: "fan-left")

        await controller.prepareForSleep()

        XCTAssertNil(controller.selectedPresetID)
        XCTAssertEqual(controller.mode(for: "fan-left"), .fixed)
        XCTAssertEqual(gateway.snapshot.fans.first?.mode, .automatic)

        gateway.snapshot.capturedAt = .now
        await controller.resumeAfterWake(thermalCondition: .nominal)

        XCTAssertNil(controller.selectedPresetID)
        XCTAssertEqual(controller.mode(for: "fan-left"), .fixed)
        XCTAssertEqual(
            gateway.commands.last,
            .init(fanID: "fan-left", mode: .fixed, targetRPM: 4_200)
        )
        XCTAssertTrue(controller.isMonitoring)
        await controller.restoreAutomaticControl()
    }

    func testSeriousThermalStateRestoresAppleAutomaticControl() async {
        let gateway = TestHardwareGateway()
        let repository = InMemoryPresetRepository()
        let controller = DashboardController(
            gateway: gateway,
            repository: repository
        )
        await controller.bootstrap()
        await controller.setFixedRPM(3_200, for: "fan-left")

        await controller.handleSystemThermalCondition(.serious)

        XCTAssertTrue(gateway.didRestoreAutomatic)
        XCTAssertTrue(controller.isMonitoring)
        XCTAssertNil(controller.selectedPreset)
        XCTAssertEqual(controller.mode(for: "fan-left"), .fixed)
        XCTAssertEqual(
            controller.criticalWarningMessage,
            "macOS is controlling the fans while the Mac cools down. Eirlo will resume your fan settings when thermal conditions improve."
        )
        XCTAssertEqual(
            repository.controlSelection,
            .personalised(controller.personalisedProfiles)
        )

        gateway.snapshot.capturedAt = .now
        await controller.handleSystemThermalCondition(.nominal)

        XCTAssertEqual(
            gateway.commands.last,
            .init(fanID: "fan-left", mode: .fixed, targetRPM: 3_200)
        )
        XCTAssertNil(controller.issue)
        await controller.restoreAutomaticControl()
    }

    func testCriticalThermalStateAtLaunchNeverAppliesPersistedCustomControl() async throws {
        let gateway = TestHardwareGateway()
        let defaults = Preset.defaults(for: gateway.snapshot.fans)
        let balanced = try XCTUnwrap(defaults.first { $0.name == "Balanced" })
        let repository = InMemoryPresetRepository(
            presets: defaults,
            selectedPresetID: balanced.id
        )
        let controller = DashboardController(gateway: gateway, repository: repository)

        await controller.bootstrap(initialThermalCondition: .critical)

        XCTAssertFalse(gateway.commands.contains { $0.mode != .automatic })
        XCTAssertTrue(gateway.didRestoreAutomatic)
        XCTAssertEqual(controller.selectedPreset?.name, "Balanced")
        XCTAssertTrue(controller.isMonitoring)

        gateway.snapshot.capturedAt = .now
        await controller.handleSystemThermalCondition(.nominal)

        XCTAssertEqual(gateway.commands.last?.mode, .curve)
        XCTAssertNil(controller.issue)
        await controller.restoreAutomaticControl()
    }

    func testCommandCadenceSuppressesDuplicatesUntilHeartbeat() {
        let origin = Date(timeIntervalSinceReferenceDate: 1_000)
        var cadence = FanCommandCadence(heartbeatInterval: 3)

        XCTAssertTrue(cadence.shouldSend(
            fanID: "fan-0", mode: .curve, targetRPM: 3_000, now: origin
        ))
        cadence.record(fanID: "fan-0", mode: .curve, targetRPM: 3_000, now: origin)

        XCTAssertFalse(cadence.shouldSend(
            fanID: "fan-0", mode: .curve, targetRPM: 3_000,
            now: origin.addingTimeInterval(2.9)
        ))
        XCTAssertTrue(cadence.shouldSend(
            fanID: "fan-0", mode: .curve, targetRPM: 3_001,
            now: origin.addingTimeInterval(1)
        ))
        XCTAssertTrue(cadence.shouldSend(
            fanID: "fan-0", mode: .curve, targetRPM: 3_000,
            now: origin.addingTimeInterval(3)
        ))

        cadence.clear(fanID: "fan-0")
        XCTAssertTrue(cadence.shouldSend(
            fanID: "fan-0", mode: .curve, targetRPM: 3_000,
            now: origin.addingTimeInterval(1)
        ))
    }

    func testDefaultHeartbeatLeavesWatchdogSafetyMargin() {
        let cadence = FanCommandCadence()

        XCTAssertGreaterThanOrEqual(
            FanControlTiming.watchdogTimeout,
            cadence.heartbeatInterval * 2
        )
        XCTAssertGreaterThan(cadence.heartbeatInterval, 3)
    }

    func testClosingUIReleasesTemperatureHistory() async {
        let gateway = TestHardwareGateway()
        let controller = DashboardController(
            gateway: gateway,
            repository: InMemoryPresetRepository()
        )
        await controller.bootstrap()

        await controller.releaseUIResources()

        XCTAssertEqual(gateway.lastHistoryRetentionCount, 1)
        XCTAssertTrue(controller.snapshot.sensors.allSatisfy { $0.history.count <= 1 })
    }

    func testCriticalMemoryPressureKeepsOnlyLatestTemperatureSample() async {
        let gateway = TestHardwareGateway()
        let controller = DashboardController(
            gateway: gateway,
            repository: InMemoryPresetRepository()
        )
        await controller.bootstrap()

        await controller.handleMemoryPressure(isCritical: true)

        XCTAssertEqual(gateway.lastHistoryRetentionCount, 1)
        XCTAssertTrue(controller.snapshot.sensors.allSatisfy { $0.history.count <= 1 })
    }
}
