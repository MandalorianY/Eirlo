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
