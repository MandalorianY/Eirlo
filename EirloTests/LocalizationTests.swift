import XCTest
@testable import Eirlo

final class LocalizationTests: XCTestCase {
    func testLanguageOverrideIsScopedAndResetUsesSystemLanguage() throws {
        let domain = "EirloTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        XCTAssertEqual(AppLanguage.selection(in: defaults, domain: domain), .system)
        for language in [AppLanguage.english, .french, .simplifiedChinese] {
            language.save(in: defaults)
            XCTAssertEqual(AppLanguage.selection(in: defaults, domain: domain), language)
        }
        AppLanguage.system.save(in: defaults)
        XCTAssertNil(defaults.persistentDomain(forName: domain)?["AppleLanguages"])
    }

    func testBothAppsShipEveryLanguage() throws {
        let dashboard = Bundle.main.bundleURL.appending(path: "Contents/Helpers/EirloDashboard.app")
        for app in [Bundle.main, try XCTUnwrap(Bundle(url: dashboard))] {
            for (locale, title) in [("en", "Settings"), ("fr", "Réglages"), ("zh-Hans", "设置")] {
                let url = try XCTUnwrap(app.url(forResource: locale, withExtension: "lproj"))
                let bundle = try XCTUnwrap(Bundle(url: url))
                XCTAssertEqual(bundle.localizedString(forKey: "Settings", value: nil, table: nil), title)
            }
        }
    }

    func testTemperatureReadoutsUseTheRightUnitAndGrammar() {
        XCTAssertEqual(TemperatureUnit.celsius.accessibilityValue(0), "0 degrees Celsius")
        XCTAssertEqual(TemperatureUnit.celsius.accessibilityValue(1), "1 degree Celsius")
        XCTAssertEqual(TemperatureUnit.celsius.accessibilityValue(-1), "-1 degree Celsius")
        XCTAssertEqual(TemperatureUnit.fahrenheit.accessibilityValue(0), "32 degrees Fahrenheit")
        XCTAssertEqual(TemperatureUnit.fahrenheit.displayName, "Fahrenheit (°F)")
    }

    func testApprovalInstructionsUseTheSystemSectionName() {
        let title = HardwareControlAccess.backgroundActivityTitle
        XCTAssertTrue(HardwareControlAccess.approvalMessage.contains(title))
        XCTAssertFalse(HardwareControlAccess.approvalMessage.contains("Open at Login"))
    }

    func testCustomNamesAndHardwareIdentifiersRemainVerbatim() {
        for name in ["System", "Équilibré", "我的曲线"] {
            XCTAssertEqual(Preset(name: name, profiles: []).displayName, name)
        }
        XCTAssertEqual(HardwareLabel.sensor("Vendor Sensor 2"), "Vendor Sensor 2")
        XCTAssertEqual(HardwareLabel.fan("Vendor Fan 2"), "Vendor Fan 2")
    }

    func testDiagnosticsNeverIncludeFanIDsOrRawErrors() {
        let report = SupportReport(fanCount: 2, simulated: true, access: .requiresApproval,
                                   issue: .fanNotFound("/Users/example/private")).text
        XCTAssertTrue(report.contains("Issue: fan_not_found"))
        XCTAssertTrue(report.contains("Model: simulation"))
        XCTAssertTrue(report.contains("Control access: requires_approval"))
        XCTAssertFalse(report.contains("/Users/"))
    }
}
