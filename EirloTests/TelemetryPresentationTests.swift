import Observation
import Synchronization
import XCTest
@testable import Eirlo

@MainActor
final class TelemetryPresentationTests: XCTestCase {
    func testLiveMenuBarHidesStaleReadingUntilFreshDataReturns() {
        let controller = DashboardController(gateway: TestHardwareGateway(), repository: InMemoryPresetRepository())
        var snapshot = ThermalSnapshot.fixture
        let sensor = snapshot.sensors[0]
        controller.monitorMenuBarTemperature(.sensor(sensor.id))
        defer { controller.monitorMenuBarTemperature(nil) }

        controller.publishMenuBarTemperature(from: snapshot)
        XCTAssertEqual(controller.menuBarTemperature, sensor.temperature)
        snapshot.sensors[0] = Sensor(id: sensor.id, name: sensor.name, category: sensor.category,
                                     temperature: sensor.temperature, isStale: true)
        controller.publishMenuBarTemperature(from: snapshot)
        XCTAssertNil(controller.menuBarTemperature)
        XCTAssertEqual(MenuBarTemperaturePresentation.visible(temperature: controller.menuBarTemperature, unit: .celsius).title, "—")

        snapshot.sensors[0] = sensor
        controller.publishMenuBarTemperature(from: snapshot)
        XCTAssertEqual(controller.menuBarTemperature, sensor.temperature)
    }

    func testMenuBarDeduplicatesThePresentationAndDetectsColorAndUnitChanges() {
        let first = MenuBarTemperaturePresentation.visible(temperature: 63.2, unit: .celsius)
        let second = MenuBarTemperaturePresentation.visible(temperature: 63.4, unit: .celsius)
        XCTAssertEqual(first, second)

        let cooler = MenuBarTemperaturePresentation.visible(temperature: 54.9, unit: .celsius)
        let warmer = MenuBarTemperaturePresentation.visible(temperature: 55.1, unit: .celsius)
        XCTAssertEqual(cooler.title, warmer.title)
        XCTAssertNotEqual(cooler, warmer)

        let celsius = MenuBarTemperaturePresentation.visible(temperature: -40, unit: .celsius)
        let fahrenheit = MenuBarTemperaturePresentation.visible(temperature: -40, unit: .fahrenheit)
        XCTAssertEqual(celsius.title, fahrenheit.title)
        XCTAssertNotEqual(celsius, fahrenheit)
    }

    func testSensorTimestampsAndHistoryDoNotInvalidatePresentation() {
        let presentation = DashboardTelemetryPresentation()
        var snapshot = ThermalSnapshot.fixture
        presentation.publish(snapshot)
        let invalidated = Mutex(false)
        withObservationTracking {
            _ = presentation.sensors
            _ = presentation.sensorSections
            _ = presentation.sensorInventory
        } onChange: {
            invalidated.withLock { $0 = true }
        }

        snapshot.sensors = snapshot.sensors.map { sensor in
            Sensor(id: sensor.id, name: sensor.name, category: sensor.category,
                   temperature: sensor.temperature,
                   history: [TemperatureSample(value: sensor.temperature)],
                   sampledAt: sensor.sampledAt.addingTimeInterval(2), isStale: sensor.isStale)
        }
        snapshot.capturedAt = snapshot.capturedAt.addingTimeInterval(2)

        XCTAssertFalse(presentation.publish(snapshot))
        XCTAssertFalse(invalidated.withLock { $0 })
    }

    func testLiveFanAndTemperatureChangesDoNotInvalidatePickerInventories() {
        let presentation = DashboardTelemetryPresentation()
        var snapshot = ThermalSnapshot.fixture
        presentation.publish(snapshot)
        let invalidated = Mutex(false)
        withObservationTracking {
            _ = presentation.fanInventory
            _ = presentation.sensorInventory
        } onChange: {
            invalidated.withLock { $0 = true }
        }

        snapshot.fans[0].currentRPM += 100
        snapshot.fans[0].targetRPM += 100
        snapshot.fans[0].mode = .fixed
        snapshot.sensors[0].temperature += 1
        presentation.publish(snapshot)

        XCTAssertFalse(invalidated.withLock { $0 })
        XCTAssertEqual(presentation.fans[0], snapshot.fans[0])
        XCTAssertEqual(presentation.sensors[0].temperature, snapshot.sensors[0].temperature)
    }

    func testInventoryChangesStillPublishNamesAndFanLimits() {
        let presentation = DashboardTelemetryPresentation()
        var snapshot = ThermalSnapshot.fixture
        presentation.publish(snapshot)
        let invalidated = Mutex(false)
        withObservationTracking {
            _ = presentation.fanInventory
            _ = presentation.sensorInventory
        } onChange: {
            invalidated.withLock { $0 = true }
        }
        let sensor = snapshot.sensors[0]
        snapshot.sensors[0] = Sensor(id: sensor.id, name: "Renamed CPU", category: sensor.category,
                                     temperature: sensor.temperature)
        let fan = snapshot.fans[0]
        snapshot.fans[0] = Fan(id: fan.id, name: fan.name, minimumRPM: fan.minimumRPM,
                              maximumRPM: fan.maximumRPM + 100, currentRPM: fan.currentRPM,
                              targetRPM: fan.targetRPM, mode: fan.mode)
        presentation.publish(snapshot)

        XCTAssertTrue(invalidated.withLock { $0 })
        XCTAssertEqual(presentation.sensorInventory[0].name, "Renamed CPU")
        XCTAssertEqual(presentation.fanInventory[0].maximumRPM, fan.maximumRPM + 100)
    }

    func testStaleStateChangesInvalidateSensorPresentation() {
        let presentation = DashboardTelemetryPresentation()
        var snapshot = ThermalSnapshot.fixture
        presentation.publish(snapshot)
        let invalidated = Mutex(false)
        withObservationTracking {
            _ = presentation.sensorSections
        } onChange: {
            invalidated.withLock { $0 = true }
        }
        let sensor = snapshot.sensors[0]
        snapshot.sensors[0] = Sensor(id: sensor.id, name: sensor.name, category: sensor.category,
                                     temperature: sensor.temperature, isStale: true)
        presentation.publish(snapshot)

        XCTAssertTrue(invalidated.withLock { $0 })
        XCTAssertTrue(presentation.sensors[0].isStale)
    }

    func testPresentationSourcesMatchPreciseMonitoringReadings() {
        let snapshot = ThermalSnapshot.fixture
        let presentation = DashboardTelemetryPresentation()
        presentation.publish(snapshot)
        let resolver = ThermalSourceResolver()

        for source in [ThermalSource.smart, .cpu, .gpu, .hottest,
                       .sensor(snapshot.sensors[0].id), .sensor("missing")] {
            XCTAssertEqual(resolver.preview(for: source, in: presentation.sensors),
                           resolver.preview(for: source, in: snapshot))
        }
    }

    func testRawSnapshotRetainsFreshTimestampsAndHistoryWithoutNotifyingUI() async {
        let gateway = TestHardwareGateway()
        let controller = DashboardController(gateway: gateway, repository: InMemoryPresetRepository())
        await controller.bootstrap()
        let invalidated = Mutex(false)
        withObservationTracking {
            _ = controller.telemetry.sensors
        } onChange: {
            invalidated.withLock { $0 = true }
        }
        let sensor = gateway.snapshot.sensors[0]
        let date = sensor.sampledAt.addingTimeInterval(2)
        let history = [TemperatureSample(capturedAt: date, value: sensor.temperature)]
        gateway.snapshot.sensors[0] = Sensor(
            id: sensor.id, name: sensor.name, category: sensor.category,
            temperature: sensor.temperature, history: history, sampledAt: date
        )
        await controller.refresh()

        XCTAssertEqual(controller.snapshot.sensors[0].sampledAt, date)
        XCTAssertEqual(controller.snapshot.sensors[0].history, history)
        XCTAssertFalse(invalidated.withLock { $0 })
    }
}
