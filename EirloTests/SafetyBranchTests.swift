import XCTest
@testable import Eirlo

final class SafetyBranchTests: XCTestCase {
    func testControlRequiresFreshSnapshotWithAtLeastOneValidSensor() {
        let now = Date(timeIntervalSince1970: 10_000)
        let policy = FanSafetyPolicy(maximumSnapshotAge: 3)
        var snapshot = ThermalSnapshot.fixture

        snapshot.capturedAt = now.addingTimeInterval(-3)
        for index in snapshot.sensors.indices {
            snapshot.sensors[index].sampledAt = snapshot.capturedAt
        }
        XCTAssertTrue(policy.canControl(snapshot: snapshot, now: now))

        snapshot.capturedAt = now.addingTimeInterval(-3.01)
        XCTAssertFalse(policy.canControl(snapshot: snapshot, now: now))

        snapshot.capturedAt = now.addingTimeInterval(1.01)
        XCTAssertFalse(policy.canControl(snapshot: snapshot, now: now))

        snapshot.capturedAt = now
        for index in snapshot.sensors.indices {
            snapshot.sensors[index].sampledAt = now.addingTimeInterval(-3.01)
        }
        XCTAssertFalse(policy.canControl(snapshot: snapshot, now: now))

        snapshot.sensors = snapshot.sensors.map {
            Sensor(id: $0.id, name: $0.name, category: $0.category, temperature: .nan, sampledAt: now)
        }
        XCTAssertFalse(policy.canControl(snapshot: snapshot, now: now))
    }

    func testEmergencyIgnoresInvalidSamplesAndUsesRecoveryHysteresis() {
        let policy = FanSafetyPolicy(emergencyTemperature: 95, emergencyRecoveryTemperature: 90)
        var snapshot = ThermalSnapshot.fixture
        snapshot.sensors[0].temperature = 1_000
        XCTAssertFalse(policy.isEmergency(snapshot: snapshot))

        snapshot.sensors[0].temperature = 95
        XCTAssertTrue(policy.isEmergency(snapshot: snapshot))
        XCTAssertTrue(policy.shouldUseEmergencyTarget(isLatched: false, hottestTemperature: 95))
        XCTAssertTrue(policy.shouldUseEmergencyTarget(isLatched: true, hottestTemperature: 95))
        XCTAssertFalse(policy.shouldUseEmergencyTarget(isLatched: true, hottestTemperature: 90))
    }

    func testResolverSupportsEverySourceAndFiltersInvalidSensors() {
        var snapshot = ThermalSnapshot.fixture
        snapshot.sensors.append(
            Sensor(id: "cpu-invalid", name: "Invalid CPU", category: .cpu, temperature: 500)
        )
        let resolver = ThermalSourceResolver()

        XCTAssertEqual(resolver.readings(for: .cpu, in: snapshot).first?.name, "CPU")
        XCTAssertEqual(resolver.readings(for: .gpu, in: snapshot).first?.name, "GPU")
        XCTAssertEqual(resolver.readings(for: .hottest, in: snapshot).first?.id, "cpu-package")
        XCTAssertEqual(resolver.readings(for: .sensor("gpu"), in: snapshot).first?.temperature, 48)
        XCTAssertTrue(resolver.readings(for: .sensor("missing"), in: snapshot).isEmpty)
        XCTAssertEqual(resolver.preview(for: .smart, in: snapshot)?.name, "CPU")
    }

    func testEmptyCurveAndMissingSourceFailClosed() {
        XCTAssertEqual(FanCurveEvaluator().targetRPM(for: 50, curve: FanCurve(source: .cpu, points: [])), 0)

        var snapshot = ThermalSnapshot.fixture
        snapshot.sensors.removeAll { $0.category == .gpu }
        var engine = FanControlEngine()
        XCTAssertNil(engine.evaluate(snapshot: snapshot, fan: snapshot.fans[0], curve: FanCurve(source: .gpu, points: [.init(temperature: 50, rpm: 3_000)])))
    }

    func testValidatorUsesSafeDefaultsForAnEmptyCurve() {
        let fan = ThermalSnapshot.fixture.fans[0]
        let normalized = FanCurveValidator().normalized(FanCurve(source: .gpu, points: []), for: fan)

        XCTAssertEqual(normalized.source, .gpu)
        XCTAssertEqual(normalized.points.count, FanCurve.balanced.points.count)
        XCTAssertTrue(normalized.points.allSatisfy { fan.minimumRPM...fan.maximumRPM ~= $0.rpm })
    }
}
