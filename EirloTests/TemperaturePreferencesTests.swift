import XCTest
@testable import Eirlo

final class TemperaturePreferencesTests: XCTestCase {
    func testFahrenheitConversionAndFormatting() {
        XCTAssertEqual(TemperatureUnit.fahrenheit.value(fromCelsius: 0), 32, accuracy: 0.001)
        XCTAssertEqual(TemperatureUnit.fahrenheit.value(fromCelsius: 100), 212, accuracy: 0.001)
        XCTAssertEqual(TemperatureUnit.fahrenheit.formatted(57), "135°")
        XCTAssertEqual(TemperatureUnit.fahrenheit.formatted(57, includesUnit: true), "135°F")
    }

    func testCelsiusFormattingLeavesHardwareReadingUnchanged() {
        XCTAssertEqual(TemperatureUnit.celsius.value(fromCelsius: 57), 57, accuracy: 0.001)
        XCTAssertEqual(TemperatureUnit.celsius.formatted(57), "57°")
        XCTAssertEqual(TemperatureUnit.celsius.accessibilityValue(57), "57 degrees Celsius")
    }

    func testMenuTemperatureSourcesRoundTripInDisplayOrder() {
        let sources: [ThermalSource] = [
            .sensor("smc:Tp01"),
            .gpu,
            .hottest,
            .smart
        ]

        let encodedSources = MenuTemperaturePreferences.encoded(sources)

        XCTAssertEqual(MenuTemperaturePreferences.sources(from: encodedSources), sources)
    }

    func testMenuTemperatureSourcesFallBackToTwoSafeDefaults() {
        XCTAssertEqual(MenuTemperaturePreferences.sources(from: "not json"), [.cpu, .gpu])

        let singleSource = MenuTemperaturePreferences.encoded([.hottest])
        XCTAssertEqual(MenuTemperaturePreferences.sources(from: singleSource), [.hottest, .cpu])
    }

    func testMenuTemperatureBlocksStayBetweenTwoAndFour() {
        let recommendedSources: [ThermalSource] = [.smart, .cpu, .gpu, .hottest]
        let threeSources = MenuTemperaturePreferences.addingSource(
            to: [.cpu, .gpu],
            from: recommendedSources
        )
        let fourSources = MenuTemperaturePreferences.addingSource(
            to: threeSources,
            from: recommendedSources
        )
        let stillFourSources = MenuTemperaturePreferences.addingSource(
            to: fourSources,
            from: recommendedSources
        )

        XCTAssertEqual(threeSources, [.cpu, .gpu, .smart])
        XCTAssertEqual(fourSources, [.cpu, .gpu, .smart, .hottest])
        XCTAssertEqual(stillFourSources, fourSources)
        XCTAssertEqual(
            MenuTemperaturePreferences.removingSource(at: 0, from: [.cpu, .gpu]),
            [.cpu, .gpu]
        )
    }

    func testChoosingAnExistingSourceSwapsBlocksInsteadOfDuplicatingThem() {
        XCTAssertEqual(
            MenuTemperaturePreferences.replacing(
                sourceAt: 0,
                with: .gpu,
                in: [.cpu, .gpu, .hottest]
            ),
            [.gpu, .cpu, .hottest]
        )
    }
}
