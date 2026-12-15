import XCTest
@testable import Eirlo

final class ControlUnitTests: XCTestCase {
    private let evaluator = FanCurveEvaluator()

    func testCurveUsesFirstAndLastPointOutsideRange() {
        let curve = FanCurve.balanced

        XCTAssertEqual(evaluator.targetRPM(for: 20, curve: curve), 1_800)
        XCTAssertEqual(evaluator.targetRPM(for: 110, curve: curve), 6_200)
    }

    func testCurveInterpolatesBetweenControlPoints() {
        let curve = FanCurve(
            source: .sensor("cpu"),
            points: [
                FanCurvePoint(temperature: 40, rpm: 2_000),
                FanCurvePoint(temperature: 60, rpm: 4_000)
            ]
        )

        XCTAssertEqual(evaluator.targetRPM(for: 50, curve: curve), 3_000)
    }

    func testCurveControlClampsAndOverridesEmergencyHeat() {
        var snapshot = ThermalSnapshot.fixture
        let fan = snapshot.fans[0]
        let curve = FanCurve(source: .cpu, points: [.init(temperature: 60, rpm: 800)])
        var engine = FanControlEngine(safetyPolicy: FanSafetyPolicy(emergencyTemperature: 90))

        XCTAssertEqual(engine.evaluate(snapshot: snapshot, fan: fan, curve: curve)?.targetRPM, fan.minimumRPM)

        snapshot.sensors[0].temperature = 95
        XCTAssertEqual(engine.evaluate(snapshot: snapshot, fan: fan, curve: curve)?.targetRPM, fan.maximumRPM)
    }

    func testSmartSourceKeepsCPUAndGPUAsIndependentCandidates() {
        let readings = ThermalSourceResolver().readings(for: .smart, in: .fixture)

        XCTAssertEqual(readings.map(\.name), ["CPU", "GPU"])
        XCTAssertEqual(readings.map(\.temperature), [60, 48])
    }

    func testSmartEngineLetsHigherGPUDemandWin() throws {
        var snapshot = ThermalSnapshot.fixture
        snapshot.sensors[0].temperature = 55
        snapshot.sensors[1].temperature = 80
        let fan = snapshot.fans[0]
        var engine = FanControlEngine()

        let decision = try XCTUnwrap(engine.evaluate(snapshot: snapshot, fan: fan, curve: .balanced))

        XCTAssertEqual(decision.controllingSource, "GPU")
        XCTAssertGreaterThan(decision.curveTargetRPM, fan.currentRPM)
        XCTAssertEqual(decision.targetRPM, decision.curveTargetRPM)
    }

    func testSharedCurveUsesHighestDemandAndRequiresEachSelectedSensor() throws {
        var snapshot = ThermalSnapshot.fixture
        snapshot.sensors[1].temperature = 80
        let fan = snapshot.fans[0]
        var curve = FanCurve.balanced
        curve.source = .cpu
        curve.additionalSensorIDs = [snapshot.sensors[1].id]
        var engine = FanControlEngine()

        let decision = try XCTUnwrap(engine.evaluate(snapshot: snapshot, fan: fan, curve: curve))

        XCTAssertEqual(decision.controllingSource, "GPU")
        XCTAssertEqual(decision.curveTargetRPM, evaluator.targetRPM(for: 80, curve: curve.resolved(in: fan.rpmRange)))

        snapshot.sensors[1].isStale = true
        XCTAssertNil(engine.evaluate(snapshot: snapshot, fan: fan, curve: curve))
    }

    func testSensorThresholdsOnlyUseTheirAssignedSensorAndActivateAtTheExactTemperature() throws {
        var snapshot = ThermalSnapshot.fixture
        let fan = snapshot.fans[0]
        let curve = FanCurve(source: .smart, points: [
            FanCurvePoint(temperature: 60, rpm: 3_000, source: .cpu),
            FanCurvePoint(temperature: 75, rpm: 5_000, source: .gpu)
        ])
        var engine = FanControlEngine()
        snapshot.sensors[0].temperature = 65
        snapshot.sensors[1].temperature = 70

        let cpu = try XCTUnwrap(engine.evaluate(snapshot: snapshot, fan: fan, curve: curve))
        XCTAssertEqual(cpu.controllingSource, "CPU")
        XCTAssertEqual(cpu.curveTargetRPM, 3_000)

        snapshot.sensors[1].temperature = 75
        let gpu = try XCTUnwrap(engine.evaluate(snapshot: snapshot, fan: fan, curve: curve))
        XCTAssertEqual(gpu.controllingSource, "GPU")
        XCTAssertEqual(gpu.curveTargetRPM, 5_000)

        snapshot.sensors[0].temperature = 59
        snapshot.sensors[1].temperature = 74
        let idle = try XCTUnwrap(engine.evaluate(snapshot: snapshot, fan: fan, curve: curve))
        XCTAssertEqual(idle.curveTargetRPM, fan.minimumRPM)
        XCTAssertGreaterThan(idle.targetRPM, idle.curveTargetRPM)

        snapshot.sensors[1].isStale = true
        XCTAssertNil(engine.evaluate(snapshot: snapshot, fan: fan, curve: curve))
    }

    func testSensorThresholdNormalizationPreservesIndependentTemperaturesAndRPMs() {
        let curve = FanCurve(source: .smart, points: [
            FanCurvePoint(temperature: 60, rpm: 5_000, source: .cpu),
            FanCurvePoint(temperature: 60, rpm: 3_000, source: .gpu)
        ])

        XCTAssertEqual(FanCurveValidator().normalized(curve, in: 1_500...6_000), curve)
    }

    func testChangingASensorSlotUpdatesItsPointsWithoutMonitoringUnusedSlots() {
        let memory = ThermalSource.sensor("memory")
        var curve = FanCurve(source: .smart, points: [
            FanCurvePoint(temperature: 60, rpm: 3_000, source: .cpu),
            FanCurvePoint(temperature: 70, rpm: 4_000, source: .cpu),
            FanCurvePoint(temperature: 75, rpm: 5_000, source: .gpu)
        ], additionalPointSources: [.cpu, .gpu, .hottest])

        curve.replaceSensor(.cpu, with: memory)

        XCTAssertEqual(curve.sensorSlots, [.smart, memory, .gpu, .hottest])
        XCTAssertEqual(curve.points.map(\.source), [memory, memory, .gpu])
        XCTAssertEqual(curve.temperatureSources, [memory, .gpu])

        let beforeDuplicate = curve
        curve.replaceSensor(.gpu, with: memory)

        XCTAssertEqual(curve, beforeDuplicate)
    }

    func testRemovingASensorPreservesPointsAndRequiresOneSource() {
        let memory = ThermalSource.sensor("memory")
        var curve = FanCurve(source: .smart, points: [
            FanCurvePoint(temperature: 50, rpm: 2_500),
            FanCurvePoint(temperature: 60, rpm: 3_000, source: .cpu),
            FanCurvePoint(temperature: 70, rpm: 4_000, source: memory)
        ], additionalSensorIDs: ["memory"], additionalPointSources: [.cpu, memory])
        let originalPoints = curve.points

        curve.removeSensor(memory)
        XCTAssertEqual(curve.sensorSlots, [.smart, .cpu])
        XCTAssertEqual(curve.points[2].source, .smart)
        XCTAssertTrue(curve.additionalSensorIDs.isEmpty)

        curve.removeSensor(.smart)
        XCTAssertEqual(curve.sensorSlots, [.cpu])
        XCTAssertEqual(curve.points.map { curve.source(for: $0) }, [.cpu, .cpu, .cpu])
        XCTAssertEqual(curve.points.map(\.id), originalPoints.map(\.id))
        XCTAssertEqual(curve.points.map(\.temperature), originalPoints.map(\.temperature))
        XCTAssertEqual(curve.points.map(\.rpm), originalPoints.map(\.rpm))

        let beforeLastRemoval = curve
        curve.removeSensor(.cpu)
        XCTAssertEqual(curve, beforeLastRemoval)
    }

    func testSmartEngineSpeedsUpImmediatelyAndLimitsSlowdown() throws {
        let configuration = FanControlConfiguration(
            temperatureHysteresis: 0,
            risingSmoothing: 1,
            fallingSmoothing: 1,
            rampDownRPMPerSecond: 1_000,
            rpmDeadband: 0
        )
        var engine = FanControlEngine(configuration: configuration)
        let start = Date()
        var snapshot = ThermalSnapshot.fixture
        snapshot.sensors[0].temperature = 90
        snapshot.sensors[1].temperature = 90
        snapshot.capturedAt = start
        let first = try XCTUnwrap(engine.evaluate(snapshot: snapshot, fan: snapshot.fans[0], curve: .balanced, now: start))

        snapshot.sensors[0].temperature = 40
        snapshot.sensors[1].temperature = 40
        snapshot.capturedAt = start.addingTimeInterval(1)
        let second = try XCTUnwrap(
            engine.evaluate(snapshot: snapshot, fan: snapshot.fans[0], curve: .balanced, now: start.addingTimeInterval(1))
        )

        XCTAssertEqual(first.targetRPM, first.curveTargetRPM)
        XCTAssertEqual(first.targetRPM - second.targetRPM, 1_000)
    }

    func testSmartEngineIgnoresSmallTemperatureOscillation() throws {
        let configuration = FanControlConfiguration(
            temperatureHysteresis: 2,
            risingSmoothing: 1,
            fallingSmoothing: 1,
            rampDownRPMPerSecond: 10_000,
            rpmDeadband: 0
        )
        var engine = FanControlEngine(configuration: configuration)
        let start = Date()
        var snapshot = ThermalSnapshot.fixture
        snapshot.capturedAt = start
        let first = try XCTUnwrap(engine.evaluate(snapshot: snapshot, fan: snapshot.fans[0], curve: .balanced, now: start))

        snapshot.sensors[0].temperature += 1
        snapshot.capturedAt = start.addingTimeInterval(1)
        let second = try XCTUnwrap(
            engine.evaluate(snapshot: snapshot, fan: snapshot.fans[0], curve: .balanced, now: start.addingTimeInterval(1))
        )

        XCTAssertEqual(first.temperature, second.temperature)
        XCTAssertEqual(first.curveTargetRPM, second.curveTargetRPM)
    }

    func testSmartEngineKeepsSmallRPMIncreasesInsideDeadband() throws {
        let snapshot = ThermalSnapshot.fixture
        let curve = FanCurve(
            source: .cpu,
            points: [FanCurvePoint(temperature: 60, rpm: 2_140)]
        )
        var engine = FanControlEngine()

        let decision = try XCTUnwrap(
            engine.evaluate(snapshot: snapshot, fan: snapshot.fans[0], curve: curve)
        )

        XCTAssertEqual(decision.curveTargetRPM, 2_140)
        XCTAssertEqual(decision.targetRPM, snapshot.fans[0].currentRPM)
    }

    func testSmartEngineRejectsStaleSnapshots() {
        var snapshot = ThermalSnapshot.fixture
        snapshot.capturedAt = Date().addingTimeInterval(-10)
        var engine = FanControlEngine()

        XCTAssertNil(engine.evaluate(snapshot: snapshot, fan: snapshot.fans[0], curve: .balanced))
    }

    func testEmergencyHeatBypassesRampAndRequestsMaximum() throws {
        var snapshot = ThermalSnapshot.fixture
        snapshot.sensors[1].temperature = 96
        var engine = FanControlEngine()

        let decision = try XCTUnwrap(engine.evaluate(snapshot: snapshot, fan: snapshot.fans[0], curve: .balanced))

        XCTAssertTrue(decision.isEmergency)
        XCTAssertEqual(decision.targetRPM, snapshot.fans[0].maximumRPM)
    }

    func testEmergencyStaysLatchedUntilTemperatureHasSafelyRecovered() throws {
        let policy = FanSafetyPolicy(emergencyTemperature: 95, emergencyRecoveryTemperature: 90)
        var engine = FanControlEngine(safetyPolicy: policy)
        var snapshot = ThermalSnapshot.fixture
        let fan = snapshot.fans[0]

        snapshot.sensors[0].temperature = 96
        XCTAssertTrue(try XCTUnwrap(engine.evaluate(snapshot: snapshot, fan: fan, curve: .balanced)).isEmergency)

        snapshot.sensors[0].temperature = 93
        XCTAssertTrue(try XCTUnwrap(engine.evaluate(snapshot: snapshot, fan: fan, curve: .balanced)).isEmergency)

        snapshot.sensors[0].temperature = 89
        snapshot.sensors[1].temperature = 89
        XCTAssertFalse(try XCTUnwrap(engine.evaluate(snapshot: snapshot, fan: fan, curve: .balanced)).isEmergency)
    }

    func testEmergencyCannotRecoverFromTargetedSensorRead() throws {
        let policy = FanSafetyPolicy(emergencyTemperature: 95, emergencyRecoveryTemperature: 90)
        var engine = FanControlEngine(safetyPolicy: policy)
        var snapshot = ThermalSnapshot.fixture
        let fan = snapshot.fans[0]

        snapshot.sensors[0].temperature = 96
        XCTAssertTrue(try XCTUnwrap(
            engine.evaluate(snapshot: snapshot, fan: fan, curve: .balanced)
        ).isEmergency)

        snapshot.sensors[0].temperature = 80
        snapshot.sensors[1].temperature = 80
        XCTAssertTrue(try XCTUnwrap(
            engine.evaluate(
                snapshot: snapshot,
                fan: fan,
                curve: .balanced,
                allowsEmergencyRecovery: false
            )
        ).isEmergency)

        XCTAssertFalse(try XCTUnwrap(
            engine.evaluate(snapshot: snapshot, fan: fan, curve: .balanced)
        ).isEmergency)
    }

    func testDecisionExplainsNormalAndEmergencyCooling() {
        let normal = FanControlDecision(
            fanID: "fan-0",
            controllingSource: "GPU",
            temperature: 71.6,
            curveTargetRPM: 4_200,
            targetRPM: 3_300,
            isEmergency: false
        )
        let emergency = FanControlDecision(
            fanID: "fan-0",
            controllingSource: "CPU",
            temperature: 96,
            curveTargetRPM: 6_200,
            targetRPM: 6_500,
            isEmergency: true
        )

        XCTAssertEqual(normal.title, "GPU is driving cooling")
        XCTAssertTrue(normal.detail.hasPrefix("72° · target "))
        XCTAssertTrue(normal.detail.hasSuffix(" RPM"))
        XCTAssertEqual(emergency.title, "Critical heat protection")
    }

    func testCurveValidatorMakesTemperatureAndRPMMonotonic() {
        let curve = FanCurve(
            source: .smart,
            points: [
                FanCurvePoint(temperature: 70, rpm: 5_000),
                FanCurvePoint(temperature: 60, rpm: 1_000),
                FanCurvePoint(temperature: 60, rpm: 3_000)
            ]
        )

        let normalized = FanCurveValidator().normalized(curve, for: ThermalSnapshot.fixture.fans[0])

        XCTAssertEqual(normalized.points.map(\.temperature), [60, 61, 70])
        XCTAssertEqual(normalized.points.map(\.rpm), [1_700, 3_000, 5_000])
    }
}
