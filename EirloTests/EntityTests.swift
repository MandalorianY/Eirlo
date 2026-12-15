import XCTest
@testable import Eirlo

final class EntityTests: XCTestCase {
    func testSnapshotFindsHottestSensorAndAverage() {
        let snapshot = ThermalSnapshot.fixture

        XCTAssertEqual(snapshot.hottestSensor?.id, "cpu-package")
        XCTAssertEqual(snapshot.averageTemperature, 54, accuracy: 0.001)
    }

    func testFanClampsTargetsToHardwareRange() {
        let fan = ThermalSnapshot.fixture.fans[0]

        XCTAssertEqual(fan.clamped(900), 1_700)
        XCTAssertEqual(fan.clamped(3_000), 3_000)
        XCTAssertEqual(fan.clamped(9_000), 6_500)
    }

    func testPresetsProvideFourSafeDefaults() {
        let presets = Preset.defaults(for: ThermalSnapshot.fixture.fans)

        XCTAssertEqual(presets.map(\.name), ["System", "Balanced", "Performance", "Max Cooling"])
        XCTAssertTrue(presets.allSatisfy(\.isBuiltIn))
        XCTAssertEqual(presets[0].profiles.first?.mode, .automatic)
        XCTAssertEqual(presets[1].profiles.first?.curve.source, .smart)
        XCTAssertEqual(presets[3].profiles.first?.fixedRPM, ThermalSnapshot.fixture.fans[0].maximumRPM)
    }

    func testThermalSourceStoredIDsUseOnlyCurrentSchema() {
        let sources: [ThermalSource] = [.smart, .cpu, .gpu, .hottest, .sensor("cpu-package")]

        XCTAssertEqual(sources.compactMap { ThermalSource(storedID: $0.id) }, sources)
        XCTAssertNil(ThermalSource(storedID: "cpu-package"))
        XCTAssertNil(ThermalSource(storedID: "source.sensor."))
    }

    func testFanProfileIdentityComesFromFanID() {
        let profile = Preset.defaults(for: ThermalSnapshot.fixture.fans)[1].profiles[0]

        XCTAssertEqual(profile.id, profile.fanID)
    }

    func testEntityLayerContainsNoBoundaryOrPresentationConcerns() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let entities = root.appendingPathComponent("Eirlo/Entities")
        let files = try FileManager.default.contentsOfDirectory(
            at: entities,
            includingPropertiesForKeys: nil
        ).filter { $0.pathExtension == "swift" }
        let forbidden = [
            "import SwiftUI", "import AppKit", "Codable", "DashboardSection",
            "var symbol", "var colorName", "var tintName", "var displayName",
            "formattedTemperature"
        ]

        for file in files {
            let source = try String(contentsOf: file, encoding: .utf8)
            for token in forbidden {
                XCTAssertFalse(
                    source.contains(token),
                    "\(file.lastPathComponent) leaks boundary concern: \(token)"
                )
            }
        }
    }

    func testControlAndUIBoundaryDependencyDirectionsStayEnforced() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let controls = try swiftSources(in: root.appendingPathComponent("Eirlo/Controls"))
        let controlForbidden = [
            "import SwiftUI", "import AppKit", "import IOKit", "import ServiceManagement",
            "import SMCKit", "import SMCFanKit", "formattedTemperature", "var symbol"
        ]
        for file in controls {
            let source = try String(contentsOf: file, encoding: .utf8)
            for token in controlForbidden {
                XCTAssertFalse(
                    source.contains(token),
                    "\(file.lastPathComponent) leaks boundary concern: \(token)"
                )
            }
        }

        let ui = try swiftSources(in: root.appendingPathComponent("Eirlo/Boundaries/UI"))
        let concreteBoundaryTypes = [
            "SystemHardwareGateway", "SMCTemperatureReader", "SMCFanTelemetryReader",
            "EirloFanXPCClient", "AppComposition.controller"
        ]
        for file in ui {
            let source = try String(contentsOf: file, encoding: .utf8)
            for token in concreteBoundaryTypes {
                XCTAssertFalse(
                    source.contains(token),
                    "\(file.lastPathComponent) bypasses the controller: \(token)"
                )
            }
        }
    }

    private func swiftSources(in directory: URL) throws -> [URL] {
        guard let enumerator = FileManager.default.enumerator(
            at: directory,
            includingPropertiesForKeys: nil
        ) else { return [] }
        return enumerator.compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" }
    }
}
