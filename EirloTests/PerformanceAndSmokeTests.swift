import XCTest
@testable import Eirlo

final class PerformanceAndSmokeTests: XCTestCase {
    func testCurveEvaluationPerformance() {
        let evaluator = FanCurveEvaluator()
        let curve = FanCurve.balanced

        measure(metrics: [XCTClockMetric(), XCTCPUMetric(), XCTMemoryMetric()]) {
            for sample in 0..<100_000 {
                _ = evaluator.targetRPM(for: Double(sample % 110), curve: curve)
            }
        }
    }

    func testThermalSourceResolutionPerformance() {
        let resolver = ThermalSourceResolver()
        let snapshot = ThermalSnapshot.fixture

        measure(metrics: [XCTClockMetric(), XCTCPUMetric(), XCTMemoryMetric()]) {
            for _ in 0..<100_000 {
                _ = resolver.preview(for: .smart, in: snapshot)
                _ = resolver.preview(for: .hottest, in: snapshot)
            }
        }
    }

    func testControlDecisionPerformance() {
        var engine = FanControlEngine()
        let snapshot = ThermalSnapshot.fixture
        let fan = snapshot.fans[0]

        measure(metrics: [XCTClockMetric(), XCTCPUMetric(), XCTMemoryMetric()]) {
            for _ in 0..<50_000 {
                _ = engine.evaluate(snapshot: snapshot, fan: fan, curve: .balanced)
            }
        }
    }

    @MainActor
    func testSmokeBootstrapHasCoreDashboardData() async {
        let controller = DashboardController(
            gateway: SimulatedHardwareGateway(),
            repository: InMemoryPresetRepository()
        )

        await controller.bootstrap()

        XCTAssertFalse(controller.snapshot.sensors.isEmpty)
        XCTAssertFalse(controller.snapshot.fans.isEmpty)
        XCTAssertFalse(controller.presets.isEmpty)
        XCTAssertNotNil(controller.hottestSensor)
    }
}
