import XCTest
@testable import Eirlo

@MainActor
final class BoundaryIntegrationTests: XCTestCase {
    func testSimulatedGatewayReadsEverySensorAndControlsFan() async throws {
        let gateway = SimulatedHardwareGateway()
        let first = try await gateway.readSnapshot()

        XCTAssertEqual(first.sensors.count, 9)
        XCTAssertEqual(first.fans.count, 1)
        XCTAssertFalse(first.sensors.flatMap(\.history).isEmpty)

        try await gateway.setFan(id: "fan-0", command: .fixed(targetRPM: 4_100))
        let second = try await gateway.readSnapshot()
        let fan = try XCTUnwrap(second.fans.first(where: { $0.id == "fan-0" }))

        XCTAssertEqual(fan.mode, .fixed)
        XCTAssertEqual(fan.targetRPM, 4_100)
        XCTAssertGreaterThan(fan.currentRPM, first.fans[0].currentRPM)
    }

    func testPresetRepositoryRoundTrip() {
        let repository = InMemoryPresetRepository()
        let expected = Preset.defaults(for: ThermalSnapshot.fixture.fans)

        repository.save(expected)

        XCTAssertEqual(repository.load(), expected)
    }
}
