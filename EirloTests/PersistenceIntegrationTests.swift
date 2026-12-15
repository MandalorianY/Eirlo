import XCTest
@testable import Eirlo

final class PersistenceIntegrationTests: XCTestCase {
    private let suiteName = "io.pelagia.eirlo.tests.presets"

    override func tearDown() {
        UserDefaults.standard.removePersistentDomain(forName: suiteName)
        super.tearDown()
    }

    func testUserDefaultsRepositoryRoundTripUsesIsolatedStore() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        let repository = UserDefaultsPresetRepository(defaults: defaults)
        var expected = Preset.defaults(for: ThermalSnapshot.fixture.fans)
        expected[1].profiles[0].curve.additionalSensorIDs = ["cpu-package", "gpu"]
        expected[2].profiles[0].curve.points[0].source = .cpu
        expected[2].profiles[0].curve.points[1].source = .sensor("gpu")
        expected[2].profiles[0].curve.additionalPointSources = [.cpu, .sensor("gpu"), .hottest]

        repository.save(expected)
        repository.saveControlSelection(.preset(expected[2].id))

        XCTAssertEqual(repository.load(), expected)
        XCTAssertEqual(repository.loadControlSelection(), .preset(expected[2].id))

        repository.saveControlSelection(.personalised(expected[2].profiles))
        XCTAssertEqual(repository.loadControlSelection(), .personalised(expected[2].profiles))
        XCTAssertEqual(repository.loadPersonalisedProfiles(), expected[2].profiles)
    }

    func testLegacyCustomCurveWithoutPerPointSourcesSurvivesUpgrade() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        let repository = UserDefaultsPresetRepository(defaults: defaults)
        let legacy = """
        [{"id":"0DA63826-76BB-4C8D-9C9C-100000000001","name":"Bureau","kind":"custom","isBuiltIn":false,
          "profiles":[{"fanID":"fan-0","mode":"Curve","fixedRPM":2400,
          "curve":{"source":"source.cpu","points":[
            {"id":"0DA63826-76BB-4C8D-9C9C-100000000002","temperature":40,"rpm":1800},
            {"id":"0DA63826-76BB-4C8D-9C9C-100000000003","temperature":85,"rpm":4800}]}}]}]
        """
        defaults.set(Data(legacy.utf8), forKey: "eirlo.presets.v4")
        let presets = repository.load()
        let preset = try XCTUnwrap(presets.first)
        XCTAssertEqual(preset.name, "Bureau")
        let curve = try XCTUnwrap(preset.profiles.first?.curve)
        XCTAssertEqual(curve.points.map { curve.source(for: $0) }, [.cpu, .cpu])
        XCTAssertEqual(curve.points.map { $0.rpm }, [1800, 4800])
        repository.save(presets)
        XCTAssertEqual(repository.load(), presets)
    }

    func testUserDefaultsRepositoryFailsClosedForMissingOrCorruptData() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        let repository = UserDefaultsPresetRepository(defaults: defaults)
        XCTAssertTrue(repository.load().isEmpty)
        XCTAssertNil(repository.loadControlSelection())

        defaults.set(Data("not-json".utf8), forKey: "eirlo.presets.v4")
        defaults.set(Data("not-json".utf8), forKey: "eirlo.controlSelection.v1")
        XCTAssertTrue(repository.load().isEmpty)
        XCTAssertNil(repository.loadControlSelection())
    }

    func testInvalidCurveCannotOverwriteLastValidProfilesOrSelection() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        let repository = UserDefaultsPresetRepository(defaults: defaults)
        let valid = Preset.defaults(for: ThermalSnapshot.fixture.fans)
        repository.save(valid)
        repository.saveControlSelection(.preset(valid[1].id))
        var invalid = valid[1]
        invalid.profiles[0].curve.points[0].temperature = .nan

        repository.save([invalid])
        repository.saveControlSelection(.personalised(invalid.profiles))

        XCTAssertEqual(repository.load(), valid)
        XCTAssertEqual(repository.loadControlSelection(), .preset(valid[1].id))
    }
}
