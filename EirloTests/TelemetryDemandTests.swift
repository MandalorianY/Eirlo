import XCTest
@testable import Eirlo

@MainActor
final class TelemetryDemandTests: XCTestCase {
    func testExplicitPublishedRefreshWithoutUIStillReadsFanState() async {
        let gateway = TestHardwareGateway()
        let controller = DashboardController(gateway: gateway, repository: InMemoryPresetRepository())
        await controller.bootstrap()
        let fanReads = gateway.fanReadCount
        await controller.refresh(publish: true, appliesActiveControl: false)
        XCTAssertEqual(gateway.fanReadCount, fanReads + 1)
    }

    func testReselectingPresetOnTemperatureOnlyScreenRefreshesHardwareState() async throws {
        let gateway = TestHardwareGateway()
        let controller = DashboardController(gateway: gateway, repository: InMemoryPresetRepository())
        await controller.bootstrap()
        let preset = try XCTUnwrap(controller.presets.first { $0.kind == .performance })
        await controller.applyPreset(preset.id)
        controller.stopMonitoring()
        controller.monitoringController.interfaceDidAppear("curves", demand: .temperatures([.gpu]))
        gateway.snapshot.fans[0].mode = .automatic
        let fanReads = gateway.fanReadCount

        await controller.applyPresetAndRefresh(preset.id)

        XCTAssertEqual(gateway.fanReadCount, fanReads + 1)
        XCTAssertEqual(controller.telemetry.fans[0].mode, .automatic)
        controller.interfaceDidDisappear("curves")
        await controller.restoreAutomaticControl()
    }

    func testTemperatureOnlyScreenUsesScopedReadsWithoutFanTelemetry() async {
        let gateway = TestHardwareGateway()
        let controller = DashboardController(gateway: gateway, repository: InMemoryPresetRepository())
        await controller.bootstrap()
        let fanReads = gateway.fanReadCount
        controller.interfaceDidAppear("curves", demand: .temperatures([.gpu]))
        controller.stopMonitoring()

        await controller.refresh(publish: true)

        XCTAssertEqual(gateway.temperatureReadScopes.last, .targeted(categories: [.gpu], sensorIDs: []))
        XCTAssertEqual(gateway.fanReadCount, fanReads)
        controller.interfaceDidDisappear("curves")
    }

    func testSettingsSourcesAreCombinedAndHottestRequiresFullTemperaturesOnly() async {
        let controller = DashboardController(gateway: TestHardwareGateway(), repository: InMemoryPresetRepository())
        await controller.bootstrap()
        controller.interfaceDidAppear("settings", demand: .temperatures([.cpu, .gpu]))
        controller.stopMonitoring()
        XCTAssertEqual(controller.temperatureReadScope(forceFull: false),
                       .targeted(categories: [.cpu, .gpu], sensorIDs: []))

        controller.interfaceDidAppear("settings", demand: .temperatures([.hottest]))
        controller.stopMonitoring()
        XCTAssertEqual(controller.temperatureReadScope(forceFull: false), .all)
        XCTAssertFalse(controller.shouldReadFanTelemetry(publish: true, force: false, hasKnownFans: true))
        controller.interfaceDidDisappear("settings")
    }

    func testMenuAndMultipleWindowsCombineDemandIndependently() async {
        let controller = DashboardController(gateway: TestHardwareGateway(), repository: InMemoryPresetRepository())
        await controller.bootstrap()
        controller.interfaceDidAppear("curves", demand: .temperatures([.gpu]))
        controller.interfaceDidAppear("settings", demand: .temperatures([.cpu]))
        controller.interfaceDidAppear("menu-bar")
        controller.stopMonitoring()
        XCTAssertEqual(controller.temperatureReadScope(forceFull: false), .all)

        controller.interfaceDidDisappear("menu-bar")
        XCTAssertTrue(controller.isInterfaceVisible)
        XCTAssertEqual(controller.temperatureReadScope(forceFull: false),
                       .targeted(categories: [.cpu, .gpu], sensorIDs: []))
        controller.interfaceDidDisappear("settings")
        XCTAssertEqual(controller.temperatureReadScope(forceFull: false),
                       .targeted(categories: [.gpu], sensorIDs: []))
        controller.interfaceDidDisappear("curves")
        XCTAssertFalse(controller.isInterfaceVisible)
        XCTAssertFalse(controller.isMonitoring)
    }

    func testAboutAndOccludedSystemWindowsDoNotKeepPolling() async {
        let controller = DashboardController(gateway: TestHardwareGateway(), repository: InMemoryPresetRepository())
        await controller.bootstrap()
        controller.interfaceDidAppear("dashboard")
        controller.interfaceDidAppear("dashboard", demand: .none)
        XCTAssertFalse(controller.isInterfaceVisible)
        XCTAssertFalse(controller.isMonitoring)

        controller.interfaceDidAppear("dashboard")
        controller.interfaceDidDisappear("dashboard")
        XCTAssertFalse(controller.isMonitoring)

        controller.interfaceDidAppear("dashboard")
        XCTAssertTrue(controller.isMonitoring)
        controller.interfaceDidDisappear("dashboard")
    }

    func testOccludingCustomControlKeepsSafetyMonitoringAndHeartbeat() async {
        let controller = DashboardController(gateway: TestHardwareGateway(), repository: InMemoryPresetRepository())
        await controller.bootstrap()
        await controller.setFixedRPM(3_200, for: "fan-left")
        controller.interfaceDidAppear("curves", demand: .temperatures([.gpu]))
        XCTAssertEqual(controller.pollingInterval, .seconds(1))
        controller.interfaceDidDisappear("curves")

        XCTAssertTrue(controller.isMonitoring)
        XCTAssertEqual(controller.pollingInterval, .seconds(3))
        XCTAssertEqual(controller.temperatureReadScope(forceFull: false),
                       .targeted(categories: [.cpu, .gpu], sensorIDs: []))
        controller.lastFanTelemetryReadAt = ContinuousClock.now - .seconds(31)
        XCTAssertTrue(controller.shouldReadFanTelemetry(publish: false, force: false, hasKnownFans: true))
        await controller.restoreAutomaticControl()
    }

    func testVisibleSafetyPollDoesNotReadFansBetweenPresentationRefreshes() async {
        let controller = DashboardController(gateway: TestHardwareGateway(), repository: InMemoryPresetRepository())
        await controller.bootstrap()
        await controller.setFixedRPM(3_200, for: "fan-left")
        controller.interfaceDidAppear("overview")
        XCTAssertFalse(controller.shouldReadFanTelemetry(publish: false, force: false, hasKnownFans: true))
        XCTAssertTrue(controller.shouldReadFanTelemetry(publish: true, force: false, hasKnownFans: true))
        controller.interfaceDidDisappear("overview")
        await controller.restoreAutomaticControl()
    }
}
