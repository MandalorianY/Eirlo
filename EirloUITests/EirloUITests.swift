import AppKit
import XCTest

@MainActor
final class EirloUITests: XCTestCase {
    private var dashboardApp: XCUIApplication {
        let dashboardURL = Bundle.main.bundleURL.deletingLastPathComponent()
            .appendingPathComponent("Eirlo.app/Contents/Helpers/EirloDashboard.app", isDirectory: true)
        return XCUIApplication(url: dashboardURL)
    }

    private func launchApp(opensDashboard: Bool = true, arguments: [String] = []) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--uitesting"]
        if !arguments.contains("-AppleLanguages") {
            app.launchArguments += ["-AppleLanguages", "(en)"]
        }
        app.launchArguments.append(contentsOf: arguments)
        if !opensDashboard {
            app.launchArguments.append("--uitesting-menu-bar-only")
        }
        app.launch()
        guard opensDashboard else { return app }

        let dashboard = dashboardApp
        XCTAssertTrue(dashboard.windows["dashboard"].waitForExistence(timeout: 7))
        return dashboard
    }

    func testFrenchMenuAndDashboardUseTheSameLanguage() {
        let app = launchApp(opensDashboard: false, arguments: ["-AppleLanguages", "(fr)"])
        defer { app.terminate() }
        let icon = app.menuBars.statusItems["Eirlo"]
        XCTAssertTrue(icon.waitForExistence(timeout: 5))
        icon.click()
        let open = app.menuItems["menubar.openDashboard"]
        XCTAssertTrue(open.waitForExistence(timeout: 3))
        XCTAssertEqual(open.title, "Ouvrir le tableau de bord")
        XCTAssertFalse(app.staticTexts["Cible"].exists)
        XCTAssertFalse(app.staticTexts["Ventilateur"].exists)
        XCTAssertTrue(app.menuItems["menubar.preset"].title.hasPrefix("Profil"))
        XCTAssertFalse(app.menuItems["menubar.checkForUpdates"].isEnabled)
        open.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).click()
        let dashboard = dashboardApp
        XCTAssertTrue(dashboard.staticTexts["Températures et ventilation"].waitForExistence(timeout: 7))
        XCTAssertTrue(dashboard.staticTexts["Capteurs"].exists)
        XCTAssertEqual(dashboard.buttons["preset.balanced"].label, "Équilibré")
        dashboard.staticTexts["sidebar.settings"].click()
        let language = dashboard.menuButtons["settings.language"]
        XCTAssertTrue(language.waitForExistence(timeout: 3))
        XCTAssertTrue(dashboard.staticTexts["Ouvrir avec la session"].exists)
        let window = dashboard.windows["dashboard"]
        XCTAssertTrue(window.frame.contains(language.frame))
        XCTAssertFalse(language.frame.intersects(dashboard.staticTexts["sidebar.settings"].frame))
        captureScreenshot(window, name: "Settings-French")
        language.click()
        language.menuItems["简体中文"].click()
        let selected = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", "简体中文"), object: language)
        XCTAssertEqual(XCTWaiter.wait(for: [selected], timeout: 3), .completed)
    }

    func testChineseQuickStartAndSettings() {
        let app = launchApp(arguments: ["-AppleLanguages", "(zh-Hans)", "--uitesting-quick-start"])
        defer { app.terminate() }
        XCTAssertTrue(app.staticTexts["在菜单栏中找到 Eirlo"].waitForExistence(timeout: 5))
        for _ in 0..<4 { app.buttons["guide.next"].click() }
        XCTAssertTrue(app.staticTexts["温度概览"].waitForExistence(timeout: 3))
        app.staticTexts["sidebar.settings"].click()
        XCTAssertTrue(app.staticTexts["语言"].waitForExistence(timeout: 3))
        app.staticTexts["sidebar.about"].click()
        XCTAssertTrue(app.staticTexts["此版本已停用更新检查。"].waitForExistence(timeout: 3))
        app.buttons["about.reviewReport"].click()
        let copy = app.buttons["about.copyReport"]
        XCTAssertTrue(copy.waitForExistence(timeout: 3))
        XCTAssertEqual(copy.label, "拷贝诊断信息")
        let report = app.descendants(matching: .any).matching(identifier: "about.reportContent").firstMatch
        XCTAssertTrue(report.waitForExistence(timeout: 3))
        let content = report.value as? String ?? report.label
        XCTAssertTrue(content.contains("机型：模拟环境"), content)
        let cancel = app.buttons["取消"]
        XCTAssertFalse(copy.frame.intersects(cancel.frame))
        XCTAssertTrue(app.windows["dashboard"].frame.contains(copy.frame))
        captureScreenshot(app.windows["dashboard"], name: "Diagnostics-Chinese")
        cancel.click()
        XCTAssertTrue(copy.waitForNonExistence(timeout: 3))
    }

    func testMenuBarAcceptsFanSettingsWhileFirmwareHandoffIsPending() {
        let app = launchApp(
            opensDashboard: false, arguments: ["--uitesting-slow-fan-handoff", "--uitesting-two-fans"]
        )
        let statusItem = app.menuBars.statusItems["Eirlo"]
        guard statusItem.waitForExistence(timeout: 3) else { return XCTFail("Missing Eirlo menu") }
        statusItem.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).click()
        let disclosure = app.buttons["menubar.fans.individual"]
        waitForHittable(disclosure)
        disclosure.click()

        let fanSpeed = app.sliders["menubar.fan.fan-0.speed"]
        let startupProgress = app.activityIndicators["Starting fan control…"]
        XCTAssertTrue(startupProgress.exists)
        XCTAssertEqual(app.activityIndicators.count, 1)
        XCTAssertTrue(app.staticTexts.matching(identifier: "System controlled").firstMatch.exists)
        let startupProgressFrame = startupProgress.frame
        XCTAssertTrue(app.menuItems["menubar.preset"].exists)
        XCTAssertTrue(fanSpeed.isEnabled)
        dragMenuSlider(fanSpeed, to: 0.75)
        XCTAssertTrue(app.staticTexts["Change queued"].waitForExistence(timeout: 2))
        captureScreenshot(app, name: "UX-fan-control-handoff-menu")
        XCTAssertTrue(startupProgress.waitForNonExistence(timeout: 18))

        let rightFanSpeed = app.sliders["menubar.fan.fan-1.speed"]
        dragMenuSlider(rightFanSpeed, to: 0.75)
        let updateProgress = app.activityIndicators["Updating fan control…"]
        XCTAssertTrue(updateProgress.waitForExistence(timeout: 2))
        XCTAssertEqual(app.activityIndicators.count, 1)
        XCTAssertEqual(updateProgress.frame.midX, startupProgressFrame.midX, accuracy: 3)
        XCTAssertEqual(updateProgress.frame.midY, startupProgressFrame.midY, accuracy: 3)
        app.menuItems["menubar.openDashboard"].coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).click()
        let dashboard = dashboardApp.windows["dashboard"]
        XCTAssertTrue(dashboard.activityIndicators["Updating fan control…"].waitForExistence(timeout: 4))
        XCTAssertEqual(dashboard.activityIndicators.count, 1)
    }

    func testFrenchQuickStartSkip() {
        let app = launchApp(arguments: ["-AppleLanguages", "(fr)", "--uitesting-quick-start"])
        defer { app.terminate() }
        let skip = app.buttons["guide.skip"]
        XCTAssertTrue(skip.waitForExistence(timeout: 5))
        XCTAssertEqual(skip.label, "Passer")
        skip.click()
        XCTAssertTrue(app.buttons["guide.next"].waitForNonExistence(timeout: 3))
    }

    func testLocalHelperSetupCannotBeSkipped() {
        let app = launchApp(arguments: ["--uitesting-quick-start", "--uitesting-local-helper-unavailable"])
        defer { app.terminate() }
        let next = app.buttons["guide.next"]
        let install = app.buttons["guide.enableControl"]
        XCTAssertTrue(install.waitForExistence(timeout: 7))
        captureScreenshot(app.windows["dashboard"], name: "Required-helper-setup")
        XCTAssertEqual(install.label, "Install Helper")
        XCTAssertFalse(next.exists)
        XCTAssertFalse(app.descendants(matching: .any)["guide.skip"].exists)
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(install.exists)
        install.click()
        XCTAssertTrue(install.wait(for: \.label, toEqual: "Open System Settings", timeout: 3))
        XCTAssertFalse(next.exists)
        install.click()
        XCTAssertTrue(app.staticTexts["Fan control is available"].waitForExistence(timeout: 5))
        XCTAssertTrue(next.isEnabled)
        waitForHittable(next)
        app.typeKey(.return, modifierFlags: [])
        XCTAssertTrue(app.buttons["guide.replay"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.buttons["guide.skip"].exists)
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(next.waitForNonExistence(timeout: 3))
    }

    func testSetupGuideReflectsSimulatedApproval() {
        let app = launchApp(arguments: ["--uitesting-control-setup"])
        let enable = app.buttons["guide.enableControl"]
        XCTAssertTrue(enable.waitForExistence(timeout: 2))
        enable.click()
        XCTAssertTrue(app.staticTexts["Fan control is available"].waitForExistence(timeout: 3))
        XCTAssertTrue(enable.waitForNonExistence(timeout: 3))
        XCTAssertFalse(app.buttons["Open System Settings"].exists)
        XCTAssertTrue(app.staticTexts["Eirlo can control your fans. You don’t need to change anything in System Settings."].exists)
        app.buttons["guide.next"].click()
        XCTAssertTrue(app.staticTexts["Find Eirlo in the menu bar"].waitForExistence(timeout: 2))
        app.buttons["guide.back"].click()
        XCTAssertTrue(app.staticTexts["Fan control is available"].waitForExistence(timeout: 2))
        app.buttons["guide.next"].click()
        XCTAssertTrue(app.staticTexts["Find Eirlo in the menu bar"].waitForExistence(timeout: 2))
        app.buttons["guide.next"].click()
        XCTAssertTrue(app.staticTexts["Profiles"].waitForExistence(timeout: 2))
        app.buttons["guide.next"].click()
        XCTAssertTrue(app.sliders["guide.temperature"].waitForExistence(timeout: 2))
        app.buttons["guide.next"].click()
        XCTAssertTrue(app.sliders["guide.temperature"].waitForNonExistence(timeout: 2))
        XCTAssertTrue(app.buttons["preset.performance"].wait(for: \.isEnabled, toEqual: true, timeout: 3))
        XCTAssertTrue(app.buttons["preset.system"].wait(for: \.isSelected, toEqual: true, timeout: 3))
    }

    func testCurveEditorAssignsSensorsToIndividualPoints() {
        let app = launchApp()
        defer { app.terminate() }
        XCTAssertTrue(app.staticTexts["Thermal overview"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["preset.system"].wait(for: \.isEnabled, toEqual: true, timeout: 5))
        app.staticTexts["Fan curves"].click()

        let add = app.buttons["curve.addPoint"]
        let addSensor = app.buttons["curve.addSensor"]
        let pointCount = app.staticTexts["curve.pointCount"]
        let cpuPoint = app.buttons["curve.sensorPoint.source.cpu"]
        let gpuPoint = app.buttons["curve.sensorPoint.source.gpu"]
        let cpu = app.menuButtons["curve.sensorSlot.source.cpu"]
        let gpu = app.menuButtons["curve.sensorSlot.source.gpu"]
        let pointSensor = app.menuButtons["curve.pointSensor"]
        XCTAssertTrue(addSensor.waitForExistence(timeout: 3))
        XCTAssertFalse(app.menuButtons["curve.selectedPoint"].exists)
        XCTAssertFalse(pointSensor.exists)
        addSensor.click()
        addSensor.click()
        XCTAssertEqual(cpu.value as? String, "Highest CPU temperature")
        XCTAssertEqual(gpu.value as? String, "Highest GPU temperature")

        cpuPoint.click()
        XCTAssertEqual(pointCount.value as? String, "5 of 25 points")
        XCTAssertEqual(cpuPoint.value as? String, "Selected")
        XCTAssertTrue(app.staticTexts["curve.liveSensor.source.cpu"].exists)

        gpuPoint.click()
        XCTAssertEqual(pointCount.value as? String, "6 of 25 points")
        XCTAssertEqual(gpuPoint.value as? String, "Selected")
        add.click()
        XCTAssertEqual(pointCount.value as? String, "7 of 25 points")
        XCTAssertEqual(gpuPoint.value as? String, "Selected")
        XCTAssertTrue(app.staticTexts["curve.liveSensor.source.gpu"].exists)

        XCTAssertEqual(pointSensor.value as? String, "Highest GPU temperature")
        pointSensor.click()
        pointSensor.menuItems["Highest CPU temperature"].click()
        XCTAssertEqual(pointSensor.value as? String, "Highest CPU temperature")
        XCTAssertEqual(cpuPoint.value as? String, "Selected")
        XCTAssertTrue(app.staticTexts["curve.liveSensor.source.gpu"].exists)
        XCTAssertEqual(pointCount.value as? String, "7 of 25 points")

        cpu.click()
        XCTAssertFalse(cpu.menuItems["Highest GPU temperature"].exists)
        cpu.menuItems["Wi-Fi proximity"].click()
        let wifi = app.menuButtons["curve.sensorSlot.source.sensor.airport"]
        let wifiLegend = app.staticTexts["curve.liveSensor.source.sensor.airport"]
        XCTAssertEqual(wifi.value as? String, "Wi-Fi proximity")
        XCTAssertTrue(wifiLegend.exists)
        XCTAssertEqual(pointCount.value as? String, "7 of 25 points")
        XCTAssertEqual(pointSensor.value as? String, "Wi-Fi proximity")
        captureScreenshot(app, name: "UX-curve-sensor-thresholds")

        let apply = app.buttons["curve.apply"]
        apply.click()
        XCTAssertTrue(apply.wait(for: \.isEnabled, toEqual: true, timeout: 3))
        app.staticTexts["sidebar.overview"].click()
        app.staticTexts["Fan curves"].click()
        XCTAssertTrue(wifi.waitForExistence(timeout: 3))
        XCTAssertTrue(wifiLegend.exists)
    }

    func testKeyboardNavigationShowsCoreDashboardScreens() {
        let app = launchApp()
        XCTAssertTrue(app.staticTexts["Thermal overview"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["CPU package"].waitForExistence(timeout: 2))
        XCTAssertTrue(app.staticTexts["GPU cluster"].exists)
        XCTAssertTrue(app.staticTexts["Fan"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["sidebar.sensors"].exists)
        app.staticTexts["sidebar.overview"].click()
        app.typeKey(.downArrow, modifierFlags: [])
        XCTAssertTrue(app.staticTexts["Fan curve editor"].waitForExistence(timeout: 2))
        XCTAssertTrue(app.buttons["curve.apply"].isEnabled)
        app.typeKey(.downArrow, modifierFlags: [])
        XCTAssertTrue(app.descendants(matching: .any)["screen.settings"].waitForExistence(timeout: 3))
        app.typeKey(.downArrow, modifierFlags: [])
        XCTAssertTrue(app.descendants(matching: .any)["screen.about"].waitForExistence(timeout: 3))
    }

    func testMenuBarSwitchesBetweenSharedAndIndividualFanControls() {
        let app = launchApp(opensDashboard: false, arguments: ["--uitesting-two-fans"])
        let statusItem = app.menuBars.statusItems["Eirlo"]
        XCTAssertTrue(statusItem.waitForExistence(timeout: 5))
        statusItem.click()

        let disclosure = app.buttons["menubar.fans.individual"]
        let shared = app.sliders["menubar.fans.speed"]
        let left = app.sliders["menubar.fan.fan-0.speed"]
        let right = app.sliders["menubar.fan.fan-1.speed"]
        waitForHittable(shared)
        XCTAssertFalse(app.staticTexts["Both fans"].exists)
        XCTAssertFalse(left.exists)
        XCTAssertFalse(right.exists)
        captureScreenshot(app, name: "UX-menu-shared-fan-control")

        // Test the menu layout here. DashboardFunctionalTests verifies shared RPM propagation.
        waitForHittable(disclosure)
        disclosure.click()
        waitForHittable(left)
        waitForHittable(right)
        XCTAssertTrue(app.staticTexts["Left"].exists)
        XCTAssertTrue(app.staticTexts["Right"].exists)
        XCTAssertFalse(shared.exists)
        XCTAssertTrue(left.isEnabled)
        XCTAssertTrue(right.isEnabled)
        captureScreenshot(app, name: "UX-menu-individual-fan-controls")

        disclosure.click()
        waitForHittable(shared)
        XCTAssertFalse(left.exists)
        XCTAssertFalse(right.exists)
    }

    private func waitForHittable(_ element: XCUIElement) {
        let hittable = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "isHittable == true"), object: element
        )
        XCTAssertEqual(XCTWaiter.wait(for: [hittable], timeout: 5), .completed)
    }

    private func captureScreenshot(_ app: XCUIElement, name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    // Start on the native thumb, not a track coordinate that can move during menu layout.
    private func dragMenuSlider(_ slider: XCUIElement, to fraction: Double) {
        let thumb = slider.descendants(matching: .valueIndicator).firstMatch
        let thumbIsVisible = XCTNSPredicateExpectation(
            predicate: NSPredicate { _, _ in slider.isHittable && slider.isEnabled && thumb.exists && !thumb.frame.isEmpty },
            object: thumb
        )
        XCTAssertEqual(XCTWaiter.wait(for: [thumbIsVisible], timeout: 5), .completed)
        thumb.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            .click(
                forDuration: 0.1,
                thenDragTo: slider.coordinate(withNormalizedOffset: CGVector(dx: fraction, dy: 0.5)),
                withVelocity: .default,
                thenHoldForDuration: 0.2
            )
    }
}
