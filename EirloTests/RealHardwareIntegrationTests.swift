import XCTest
@testable import Eirlo

@MainActor
final class RealHardwareIntegrationTests: XCTestCase {
    func testAppleSMCReadOnlySnapshotMatchesPhysicalHardware() async throws {
        try XCTSkipUnless(
            ProcessInfo.processInfo.environment["EIRLO_REAL_HARDWARE_TESTS"] == "1",
            "Set EIRLO_REAL_HARDWARE_TESTS=1 to run the read-only physical SMC check."
        )

        let gateway = SystemHardwareGateway()
        let snapshot = try await gateway.readSnapshot()

        print("EIRLO_SENSORS " + snapshot.sensors.map { sensor in
            "\(sensor.id)=\(sensor.name):" + String(format: "%.1fC", sensor.temperature)
        }.joined(separator: ", "))

        XCTAssertFalse(snapshot.sensors.isEmpty)
        XCTAssertFalse(snapshot.fans.isEmpty)
        XCTAssertEqual(Set(snapshot.sensors.map(\.id)).count, snapshot.sensors.count)
        XCTAssertEqual(Set(snapshot.fans.map(\.id)).count, snapshot.fans.count)
        XCTAssertTrue(snapshot.sensors.allSatisfy { $0.temperature.isFinite && (1...115).contains($0.temperature) })
        XCTAssertTrue(snapshot.fans.allSatisfy {
            $0.minimumRPM >= 0 && $0.maximumRPM > $0.minimumRPM && $0.currentRPM >= 0
        })
    }

    func testCachedAppleSMCSnapshotLatency() async throws {
        try XCTSkipUnless(
            ProcessInfo.processInfo.environment["EIRLO_REAL_HARDWARE_TESTS"] == "1",
            "Set EIRLO_REAL_HARDWARE_TESTS=1 to run the read-only physical SMC benchmark."
        )

        let gateway = SystemHardwareGateway()
        let clock = ContinuousClock()
        let coldStart = clock.now
        let reference = try await gateway.readSnapshot()
        let coldSeconds = seconds(coldStart.duration(to: clock.now))
        var durations: [Double] = []

        for _ in 0..<10 {
            let start = clock.now
            let snapshot = try await gateway.readSnapshot()
            durations.append(seconds(start.duration(to: clock.now)))
            XCTAssertEqual(snapshot.sensors.map(\.id), reference.sensors.map(\.id))
            XCTAssertEqual(snapshot.fans.map(\.id), reference.fans.map(\.id))
        }

        let average = durations.reduce(0, +) / Double(durations.count)
        let maximum = durations.max() ?? 0
        print(String(
            format: "EIRLO_SMC_LATENCY cold=%.4fs warm_avg=%.4fs warm_max=%.4fs",
            coldSeconds, average, maximum
        ))
        XCTAssertLessThan(average, 0.2, "Warm SMC snapshots must stay well below the 1 s poll interval.")
    }

    func testTargetedCPUAndGPUReadOnPhysicalHardware() async throws {
        try XCTSkipUnless(
            ProcessInfo.processInfo.environment["EIRLO_REAL_HARDWARE_TESTS"] == "1",
            "Set EIRLO_REAL_HARDWARE_TESTS=1 to run the read-only scoped sensor benchmark."
        )

        let gateway = SystemHardwareGateway()
        let scope = TemperatureReadScope.targeted(
            categories: [.cpu, .gpu],
            sensorIDs: []
        )
        let clock = ContinuousClock()

        // Warm both discovery paths before comparing steady-state reads.
        _ = try await gateway.readTemperatures(scope: .all, recordHistory: false)
        _ = try await gateway.readTemperatures(scope: scope, recordHistory: false)

        var fullDurations: [Double] = []
        var targetedDurations: [Double] = []
        var latestTargeted: TemperatureSnapshot?

        for _ in 0..<10 {
            let fullStart = clock.now
            _ = try await gateway.readTemperatures(scope: .all, recordHistory: false)
            fullDurations.append(seconds(fullStart.duration(to: clock.now)))

            let targetedStart = clock.now
            latestTargeted = try await gateway.readTemperatures(scope: scope, recordHistory: false)
            targetedDurations.append(seconds(targetedStart.duration(to: clock.now)))
        }

        let targeted = try XCTUnwrap(latestTargeted)
        XCTAssertFalse(targeted.sensors.isEmpty)
        XCTAssertTrue(targeted.sensors.allSatisfy { $0.category == .cpu || $0.category == .gpu })

        let fullAverage = fullDurations.reduce(0, +) / Double(fullDurations.count)
        let targetedAverage = targetedDurations.reduce(0, +) / Double(targetedDurations.count)
        print(String(
            format: "EIRLO_SENSOR_SCOPE_LATENCY full_avg=%.4fs targeted_avg=%.4fs sensors=%d",
            fullAverage, targetedAverage, targeted.sensors.count
        ))
        XCTAssertLessThan(targetedAverage, 0.2, "Scoped safety reads must stay below the control interval.")
    }

    private func seconds(_ duration: Duration) -> Double {
        let components = duration.components
        return Double(components.seconds) + Double(components.attoseconds) / 1e18
    }
}
