import XCTest
@testable import Eirlo

@MainActor
final class ControlRecoveryTests: XCTestCase {
    func testStaleTemperatureKeepsAcknowledgedTargetUntilFreshReadingsReturn() async {
        let gateway = TestHardwareGateway()
        let controller = DashboardController(gateway: gateway, repository: InMemoryPresetRepository())
        await controller.bootstrap()
        await controller.setFixedRPM(4_200, for: "fan-left")
        controller.stopMonitoring()
        let commandCount = gateway.commands.count
        let restoreCount = gateway.restoreCount

        for sampleAge in [4.0, 90, 180, 600] {
            gateway.snapshot.capturedAt = .now.addingTimeInterval(-sampleAge)
            await controller.refresh()
        }

        let heldCommands = Array(gateway.commands.dropFirst(commandCount))
        let held = TestHardwareGateway.Command(fanID: "fan-left", mode: .fixed, targetRPM: 4_200)
        XCTAssertEqual(heldCommands, Array(repeating: held, count: 4))
        XCTAssertEqual(gateway.restoreCount, restoreCount)
        XCTAssertEqual(controller.issue, .temperatureControlDegraded)

        gateway.snapshot.sensors[0].temperature = 97
        gateway.refreshCapturedAtOnRead = true
        await controller.refresh()
        XCTAssertEqual(gateway.commands.last?.targetRPM, gateway.snapshot.fans[0].maximumRPM)
        XCTAssertNil(controller.issue)
        await controller.restoreAutomaticControl()
    }

    func testPersistentTemperatureLossReturnsToSystemUntilFreshReadingsReturn() async {
        let gateway = TestHardwareGateway()
        let controller = DashboardController(gateway: gateway, repository: InMemoryPresetRepository())
        await controller.bootstrap()
        await controller.setFixedRPM(4_200, for: "fan-left")
        controller.stopMonitoring()
        gateway.snapshot.capturedAt = .distantPast
        await controller.refresh()
        controller.temperatureLosses["fan-left"]?.allReadingsLostAt =
            .now - FanSafetyPolicy.temperatureLossGracePeriod
        let commandCount = gateway.commands.count
        let restoreCount = gateway.restoreCount

        await controller.refresh()
        await controller.refresh()

        XCTAssertEqual(gateway.restoreCount, restoreCount + 1)
        XCTAssertEqual(gateway.commands.count, commandCount)
        XCTAssertEqual(controller.telemetry.fans.first?.mode, .automatic)
        XCTAssertNil(controller.criticalWarningMessage)

        gateway.refreshCapturedAtOnRead = true
        await controller.refresh()
        XCTAssertEqual(gateway.commands.last?.targetRPM, 4_200)
        await controller.prepareForTermination()
    }

    func testMissingCurveSensorKeepsControlWhenFullReadFindsAnotherFreshSensor() async throws {
        let fanID = "fan-left"
        let batteryID = "hid:battery"
        let gateway = TestHardwareGateway()
        gateway.refreshCapturedAtOnRead = true
        gateway.snapshot.sensors = [
            Sensor(id: batteryID, name: "Battery", category: .battery, temperature: 65),
            Sensor(id: "storage", name: "Storage", category: .storage, temperature: 40)
        ]
        let controller = DashboardController(gateway: gateway, repository: InMemoryPresetRepository())
        await controller.bootstrap()
        var curve = FanCurve.balanced
        curve.source = .sensor(batteryID)
        await controller.updateCurve(curve, for: fanID)
        controller.stopMonitoring()
        let heldCommand = try XCTUnwrap(gateway.commands.last)
        XCTAssertEqual(heldCommand.mode, .curve)
        let restoreCount = gateway.restoreCount

        gateway.snapshot.sensors[0].isStale = true
        await controller.refresh(publish: false)
        XCTAssertEqual(gateway.temperatureReadScopes.last, .targeted(categories: [], sensorIDs: [batteryID]))
        XCTAssertNotNil(controller.temperatureLosses[fanID]?.allReadingsLostAt)
        controller.temperatureLosses[fanID]?.allReadingsLostAt = .now - FanSafetyPolicy.temperatureLossGracePeriod

        let commandCount = gateway.commands.count
        await controller.refresh(publish: false)
        await controller.refresh(publish: false)

        XCTAssertEqual(Array(gateway.temperatureReadScopes.suffix(2)), [.all, .all])
        XCTAssertEqual(Array(gateway.commands.dropFirst(commandCount)), [heldCommand, heldCommand])
        XCTAssertEqual(gateway.restoreCount, restoreCount)
        XCTAssertEqual(controller.issue, .temperatureControlDegraded)
        XCTAssertNil(controller.temperatureLosses[fanID]?.allReadingsLostAt)

        gateway.snapshot.sensors[1].isStale = true
        await controller.refresh(publish: false)
        XCTAssertNotNil(controller.temperatureLosses[fanID]?.allReadingsLostAt)
        XCTAssertEqual(gateway.restoreCount, restoreCount)

        gateway.snapshot.sensors[0].isStale = false
        await controller.refresh(publish: false)
        XCTAssertNil(controller.issue)
        XCTAssertEqual(controller.temperatureReadScope(forceFull: false),
                       .targeted(categories: [], sensorIDs: [batteryID]))
        await controller.prepareForTermination()
    }

    func testUnconfirmedSleepHandoffBlocksManualControlAndQuit() async {
        let gateway = TestHardwareGateway()
        gateway.refreshCapturedAtOnRead = true
        let controller = DashboardController(gateway: gateway, repository: InMemoryPresetRepository())
        await controller.bootstrap()
        await controller.setFixedRPM(4_200, for: "fan-left")
        gateway.restorationSucceeds = false
        let commandCount = gateway.commands.count

        await controller.prepareForSleep()
        await controller.resumeAfterWake(thermalCondition: .nominal)
        await controller.setFixedRPM(2_500, for: "fan-left")
        let mayQuit = await controller.prepareForTermination()

        XCTAssertFalse(mayQuit)
        XCTAssertFalse(controller.isTerminating)
        XCTAssertEqual(controller.issue, .systemControlUnconfirmed)
        XCTAssertEqual(gateway.commands.count, commandCount)

        gateway.restorationSucceeds = true
        let mayQuitAfterRecovery = await controller.prepareForTermination()
        XCTAssertTrue(mayQuitAfterRecovery)
    }

    func testSmartControlHoldsWhenPreviouslySeenGPUStopsUpdating() async throws {
        let gateway = TestHardwareGateway()
        gateway.snapshot.sensors[1].temperature = 85
        gateway.refreshCapturedAtOnRead = true
        let controller = DashboardController(gateway: gateway, repository: InMemoryPresetRepository())
        await controller.bootstrap()
        let preset = try XCTUnwrap(controller.presets.first { $0.kind == .performance })
        await controller.applyPreset(preset.id)
        controller.stopMonitoring()
        let acknowledged = try XCTUnwrap(gateway.commands.last?.targetRPM)
        let gpu = gateway.snapshot.sensors[1]
        gateway.snapshot.sensors[1].isStale = true
        gateway.snapshot.sensors[1].temperature = 40
        gateway.snapshot.fans[0].targetRPM = 2_000

        await controller.refresh()
        XCTAssertEqual(gateway.commands.last?.targetRPM, acknowledged)
        XCTAssertEqual(controller.issue, .temperatureControlDegraded)
        XCTAssertNil(controller.criticalWarningMessage)
        XCTAssertTrue(controller.menuTemperaturePresentation(for: .gpu).isStale)

        gateway.snapshot.sensors[0].temperature = 97
        await controller.refresh()
        XCTAssertEqual(gateway.commands.last?.targetRPM, gateway.snapshot.fans[0].maximumRPM)

        gateway.snapshot.sensors[0].temperature = 93
        await controller.refresh()
        XCTAssertEqual(gateway.commands.last?.targetRPM, gateway.snapshot.fans[0].maximumRPM)
        gateway.snapshot.sensors[1] = gpu
        await controller.refresh()
        XCTAssertEqual(gateway.commands.last?.targetRPM, gateway.snapshot.fans[0].maximumRPM)
        XCTAssertNil(controller.issue)
        XCTAssertFalse(controller.menuTemperaturePresentation(for: .gpu).isStale)
        await controller.restoreAutomaticControl()
    }

    func testHottestCurveHoldsWhenAnObservedStorageCategoryDisappears() async throws {
        let gateway = TestHardwareGateway()
        gateway.refreshCapturedAtOnRead = true
        gateway.snapshot.sensors = [
            Sensor(id: "storage-hot", name: "Storage", category: .storage, temperature: 85),
            Sensor(id: "battery", name: "Battery", category: .battery, temperature: 40)
        ]
        let controller = DashboardController(gateway: gateway, repository: InMemoryPresetRepository())
        await controller.bootstrap()
        var curve = FanCurve.balanced
        curve.source = .hottest
        await controller.updateCurve(curve, for: "fan-left")
        controller.stopMonitoring()
        let command = try XCTUnwrap(gateway.commands.last)
        XCTAssertEqual(command.mode, .curve)
        let storage = gateway.snapshot.sensors.removeFirst()

        await controller.refresh()

        XCTAssertEqual(gateway.commands.last, command)
        XCTAssertEqual(controller.issue, .temperatureControlDegraded)

        gateway.snapshot.sensors.append(storage)
        await controller.refresh()

        XCTAssertNil(controller.issue)
        await controller.restoreAutomaticControl()
    }

    func testFailedSystemRestorationIsReportedWithoutInventingAutomaticTelemetry() async {
        let gateway = TestHardwareGateway()
        gateway.refreshCapturedAtOnRead = true
        let controller = DashboardController(gateway: gateway, repository: InMemoryPresetRepository())
        await controller.bootstrap()
        await controller.setFixedRPM(4_200, for: "fan-left")
        gateway.setError = HardwareGatewayError.fanControlTimedOut
        gateway.restorationSucceeds = false

        await controller.setFixedRPM(4_500, for: "fan-left")

        XCTAssertEqual(controller.issue, .systemControlUnconfirmed)
        XCTAssertEqual(
            controller.criticalWarningMessage,
            "Eirlo is still trying to return fan control to macOS."
        )
        XCTAssertEqual(controller.telemetry.fans.first?.mode, .fixed)
        XCTAssertTrue(controller.isMonitoring)
        gateway.setError = nil
        gateway.restorationSucceeds = true
        await controller.prepareForTermination()
    }

    func testUnconfirmedSystemSelectionKeepsRetryingUntilRestored() async throws {
        let gateway = TestHardwareGateway()
        let controller = DashboardController(
            gateway: gateway, repository: InMemoryPresetRepository(), controlRetryDelay: .zero
        )
        await controller.bootstrap()
        await controller.setFixedRPM(4_200, for: "fan-left")
        gateway.restorationSucceeds = false
        await controller.restoreAutomaticControl()
        controller.stopMonitoring()
        XCTAssertEqual(controller.issue, .systemControlUnconfirmed)
        XCTAssertTrue(controller.requiresContinuousMonitoring)
        gateway.restorationSucceeds = true

        await controller.refresh()

        XCTAssertNil(controller.issue)
        XCTAssertEqual(controller.telemetry.fans.first?.mode, .automatic)
        XCTAssertFalse(controller.requiresContinuousMonitoring)
        XCTAssertFalse(controller.isMonitoring)
        await controller.prepareForTermination()
    }

    func testReselectingPresetReappliesItWhenHardwareReturnedToSystem() async throws {
        let gateway = TestHardwareGateway()
        let controller = DashboardController(gateway: gateway, repository: InMemoryPresetRepository())
        await controller.bootstrap()
        let performance = try XCTUnwrap(controller.presets.first { $0.kind == .performance })
        await controller.applyPreset(performance.id)
        controller.stopMonitoring()
        gateway.snapshot.fans[0].mode = .automatic
        await controller.refresh(publish: true, appliesActiveControl: false)
        let attempts = gateway.setFanAttemptCount

        await controller.applyPresetAndRefresh(performance.id)

        XCTAssertGreaterThan(gateway.setFanAttemptCount, attempts)
        XCTAssertEqual(controller.appliedPreset?.id, performance.id)
        XCTAssertEqual(controller.telemetry.fans.first?.mode, .curve)
        await controller.prepareForTermination()
    }

    func testPersistedPersonalisedModeReportsUnavailableHelper() async {
        let gateway = TestHardwareGateway()
        gateway.controlAccess = .unavailable
        let repository = InMemoryPresetRepository()
        repository.saveControlSelection(.personalised([
            FanProfile(fanID: "fan-left", mode: .fixed, fixedRPM: 4_200, curve: .balanced)
        ]))
        let controller = DashboardController(gateway: gateway, repository: repository)

        await controller.bootstrap()

        XCTAssertEqual(controller.issue, .fanControlHelperUnavailable)
        XCTAssertEqual(controller.telemetry.fans.first?.mode, .automatic)
        XCTAssertTrue(gateway.commands.isEmpty)
        await controller.prepareForTermination()
    }

    func testSystemProfileReleasesUnexpectedManualHardwareMode() async {
        let gateway = TestHardwareGateway()
        let controller = DashboardController(gateway: gateway, repository: InMemoryPresetRepository())
        await controller.bootstrap()
        gateway.snapshot.fans[0].mode = .fixed

        await controller.refresh()

        XCTAssertEqual(gateway.commands.last?.mode, .automatic)
        XCTAssertEqual(gateway.snapshot.fans.first?.mode, .automatic)
        await controller.prepareForTermination()
    }

    func testThermalProtectionRetriesFailedSystemRestoreWithoutResumingManualControl() async {
        let gateway = TestHardwareGateway()
        let controller = DashboardController(
            gateway: gateway, repository: InMemoryPresetRepository(), controlRetryDelay: .zero
        )
        await controller.bootstrap()
        await controller.setFixedRPM(4_200, for: "fan-left")
        gateway.restorationSucceeds = false
        await controller.handleSystemThermalCondition(.critical)
        controller.stopMonitoring()
        XCTAssertEqual(controller.issue, .systemControlUnconfirmed)
        let attempts = gateway.setFanAttemptCount
        gateway.restorationSucceeds = true

        await controller.refresh()

        XCTAssertEqual(gateway.setFanAttemptCount, attempts)
        XCTAssertEqual(gateway.snapshot.fans.first?.mode, .automatic)
        XCTAssertEqual(controller.issue, .systemThermalProtectionRestoredSystem)
        await controller.prepareForTermination()
    }
}
