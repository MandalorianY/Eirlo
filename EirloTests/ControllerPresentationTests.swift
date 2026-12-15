import Observation
import Synchronization
import XCTest
@testable import Eirlo

@MainActor
final class ControllerPresentationTests: XCTestCase {
    func testFanSpeedFractionNeverEscapesDisplayRange() {
        var fan = ThermalSnapshot.fixture.fans[0]
        fan.currentRPM = 500
        XCTAssertEqual(fan.speedFraction, 0)

        fan.currentRPM = 9_000
        XCTAssertEqual(fan.speedFraction, 1)

        fan.currentRPM = 4_100
        XCTAssertEqual(fan.speedFraction, 0.5, accuracy: 0.0001)
    }

    func testThermalSourcesHavePlainLanguageTitlesAndDetails() {
        let sources: [ThermalSource] = [.smart, .cpu, .gpu, .hottest, .sensor("cpu-package")]

        XCTAssertEqual(
            sources.map(\.title),
            ["Smart CPU + GPU", "Highest CPU temperature", "Highest GPU temperature", "Hottest sensor", "Specific sensor"]
        )
        XCTAssertTrue(sources.allSatisfy { !$0.detail.isEmpty })
    }

    func testPresentationDataComesFromCurrentHardwareSnapshot() async {
        let gateway = TestHardwareGateway()
        let controller = DashboardController(gateway: gateway, repository: InMemoryPresetRepository())
        await controller.bootstrap()

        XCTAssertEqual(controller.controlAccess, .enabled)
        XCTAssertEqual(controller.recommendedSources, [.smart, .cpu, .gpu, .hottest])
        XCTAssertEqual(controller.rawSensorSources, [.sensor("cpu-package"), .sensor("gpu")])
        XCTAssertEqual(controller.title(for: .sensor("gpu")), "GPU")
        XCTAssertEqual(controller.title(for: .sensor("missing")), "Unavailable sensor")
        XCTAssertEqual(controller.title(for: .smart), "Smart CPU + GPU")
        XCTAssertEqual(controller.detail(for: .sensor("gpu")), "Advanced: control this fan from one raw sensor only.")
        XCTAssertEqual(controller.detail(for: .gpu), ThermalSource.gpu.detail)
        XCTAssertEqual(controller.previewReading(for: .gpu)?.temperature, 48)
        XCTAssertEqual(
            controller.menuTemperaturePresentation(for: .sensor("gpu")),
            MenuTemperaturePresentation(temperature: 48, isStale: false)
        )
        XCTAssertEqual(controller.menuTemperatureTitle(for: .cpu), "CPU")
        XCTAssertEqual(controller.menuTemperatureTitle(for: .gpu), "GPU")
        XCTAssertNotNil(controller.previewTarget(for: .balanced))
        XCTAssertNil(controller.previewTarget(for: FanCurve(source: .sensor("missing"), points: FanCurve.balanced.points)))
    }

    func testMenuTemperatureCardsRetainBriefGapsThenRemainAsUnavailableSlots() async {
        let gateway = TestHardwareGateway()
        let controller = DashboardController(gateway: gateway, repository: InMemoryPresetRepository())
        await controller.bootstrap()

        XCTAssertEqual(controller.menuTemperatureStatuses.map(\.category), [.cpu, .gpu])
        XCTAssertEqual(controller.menuTemperatureStatuses.map(\.temperature), [60, 48])
        XCTAssertEqual(controller.menuTemperatureStatuses.map(\.isStale), [false, false])

        gateway.snapshot.sensors.removeAll()
        for _ in 0..<2 {
            gateway.snapshot.capturedAt = .now
            await controller.refresh()
            XCTAssertEqual(controller.menuTemperatureStatuses.map(\.temperature), [60, 48])
            XCTAssertEqual(controller.menuTemperatureStatuses.map(\.isStale), [true, true])
            XCTAssertNil(controller.previewReading(for: .cpu))
            XCTAssertNil(controller.previewReading(for: .gpu))
        }

        gateway.snapshot.capturedAt = .now
        await controller.refresh()
        XCTAssertEqual(controller.menuTemperatureStatuses.map(\.category), [.cpu, .gpu])
        XCTAssertEqual(controller.menuTemperatureStatuses.map(\.temperature), [nil, nil])
        XCTAssertEqual(controller.menuTemperatureStatuses.map(\.isStale), [false, false])

        gateway.snapshot.sensors = [
            Sensor(id: "cpu-new", name: "CPU", category: .cpu, temperature: 63),
            Sensor(id: "gpu-new", name: "GPU", category: .gpu, temperature: 52)
        ]
        gateway.snapshot.capturedAt = .now
        await controller.refresh()
        XCTAssertEqual(controller.menuTemperatureStatuses.map(\.temperature), [63, 52])
        XCTAssertEqual(controller.menuTemperatureStatuses.map(\.isStale), [false, false])
    }

    func testModeAndCurveChangesUpdateControllerState() async {
        let gateway = TestHardwareGateway()
        let controller = DashboardController(gateway: gateway, repository: InMemoryPresetRepository())
        await controller.bootstrap()

        XCTAssertEqual(controller.curve(for: "fan-left"), .balanced)
        await controller.setMode(.fixed, for: "fan-left")
        XCTAssertEqual(gateway.commands.last?.mode, .fixed)

        let curve = FanCurve(
            source: .gpu,
            points: [
                FanCurvePoint(temperature: 70, rpm: 7_000),
                FanCurvePoint(temperature: 50, rpm: 1_000)
            ]
        )
        await controller.updateCurve(curve, for: "fan-left")
        XCTAssertEqual(gateway.commands.last?.mode, .curve)
        XCTAssertEqual(controller.curve(for: "fan-left").source, .gpu)
        XCTAssertEqual(controller.curve(for: "fan-left").points.map(\.rpm), [1_700, 6_500])
    }

    func testMonitoringCanBeStoppedIdempotently() async {
        let controller = DashboardController(
            gateway: TestHardwareGateway(),
            repository: InMemoryPresetRepository()
        )

        controller.startMonitoring()
        await Task.yield()
        controller.startMonitoring()
        controller.stopMonitoring()
        controller.stopMonitoring()

        XCTAssertFalse(controller.isMonitoring)
    }

    func testTelemetryPresentationPublishesIndependentObservationDomains() {
        let presentation = DashboardTelemetryPresentation()
        var snapshot = ThermalSnapshot.fixture
        presentation.publish(snapshot)

        let sensorSectionsInvalidated = Mutex(false)
        withObservationTracking {
            _ = presentation.sensorSections
        } onChange: {
            sensorSectionsInvalidated.withLock { $0 = true }
        }

        snapshot.fans[0].currentRPM += 100
        snapshot.capturedAt = .now
        presentation.publish(snapshot)

        XCTAssertFalse(sensorSectionsInvalidated.withLock { $0 })
        XCTAssertEqual(presentation.fans[0].currentRPM, snapshot.fans[0].currentRPM)

        snapshot.sensors[0].temperature += 1
        presentation.publish(snapshot)

        XCTAssertTrue(sensorSectionsInvalidated.withLock { $0 })
        XCTAssertEqual(presentation.sensorSections.first?.category, .cpu)
    }

    func testTelemetryPresentationDoesNotPublishTimestampOnlyChanges() {
        let presentation = DashboardTelemetryPresentation()
        var snapshot = ThermalSnapshot.fixture
        presentation.publish(snapshot)

        let telemetryInvalidated = Mutex(false)
        withObservationTracking {
            _ = presentation.sensors
            _ = presentation.fans
        } onChange: {
            telemetryInvalidated.withLock { $0 = true }
        }

        snapshot.capturedAt = snapshot.capturedAt.addingTimeInterval(1)
        presentation.publish(snapshot)

        XCTAssertFalse(telemetryInvalidated.withLock { $0 })
    }

    func testAppliedPresetIgnoresLiveRPMButObservesControlMode() async throws {
        let controller = DashboardController(
            gateway: TestHardwareGateway(), repository: InMemoryPresetRepository()
        )
        await controller.bootstrap()
        let performance = try XCTUnwrap(controller.presets.first { $0.name == "Performance" })
        await controller.applyPreset(performance.id)
        defer { controller.stopMonitoring() }
        let invalidated = Mutex(false)
        withObservationTracking {
            XCTAssertEqual(controller.appliedPreset?.id, performance.id)
        } onChange: {
            invalidated.withLock { $0 = true }
        }

        var snapshot = controller.snapshot
        snapshot.fans[0].currentRPM += 100
        snapshot.fans[0].targetRPM += 100
        controller.publishSnapshot(snapshot)

        XCTAssertFalse(invalidated.withLock { $0 })
        XCTAssertEqual(controller.appliedPreset?.id, performance.id)

        snapshot.fans[0].mode = .automatic
        controller.publishSnapshot(snapshot)

        XCTAssertTrue(invalidated.withLock { $0 })
        XCTAssertEqual(controller.appliedPreset?.kind, .system)
    }

    func testAppliedFixedPresetObservesTargetMismatch() async throws {
        let controller = DashboardController(
            gateway: TestHardwareGateway(), repository: InMemoryPresetRepository()
        )
        await controller.bootstrap()
        let maximum = try XCTUnwrap(controller.presets.first { $0.name == "Max Cooling" })
        await controller.applyPreset(maximum.id)
        defer { controller.stopMonitoring() }
        XCTAssertEqual(controller.appliedPreset?.id, maximum.id)

        var snapshot = controller.snapshot
        snapshot.fans[0].targetRPM -= 100
        controller.publishSnapshot(snapshot)

        XCTAssertNil(controller.appliedPreset)
    }

    func testTelemetryNotificationOnlyPublishesSensorChanges() async {
        let gateway = TestHardwareGateway()
        let controller = DashboardController(
            gateway: gateway,
            repository: InMemoryPresetRepository()
        )
        let notificationCount = Mutex(0)
        let observer = NotificationCenter.default.addObserver(
            forName: .dashboardTelemetryDidPublish,
            object: controller,
            queue: .main
        ) { _ in
            notificationCount.withLock { $0 += 1 }
        }
        defer { NotificationCenter.default.removeObserver(observer) }

        await controller.bootstrap()
        let countAfterBootstrap = notificationCount.withLock { $0 }

        gateway.snapshot.fans[0].currentRPM += 100
        await controller.refresh()
        XCTAssertEqual(notificationCount.withLock { $0 }, countAfterBootstrap)

        gateway.snapshot.sensors[0].temperature += 1
        await controller.refresh()
        XCTAssertEqual(notificationCount.withLock { $0 }, countAfterBootstrap + 1)
    }

    func testApplyAndRefreshWorkflowPerformsOnePostApplyRead() async throws {
        let gateway = TestHardwareGateway()
        let controller = DashboardController(
            gateway: gateway,
            repository: InMemoryPresetRepository()
        )
        await controller.bootstrap()
        let systemPreset = try XCTUnwrap(controller.presets.first(where: { $0.kind == .system }))
        let readsBeforeApply = gateway.readCount
        let fanReadsBeforeApply = gateway.fanReadCount

        await controller.applyPresetAndRefresh(systemPreset.id)

        XCTAssertEqual(gateway.readCount, readsBeforeApply + 1)
        XCTAssertEqual(gateway.fanReadCount, fanReadsBeforeApply + 1)
    }
}
