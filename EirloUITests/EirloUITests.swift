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
        continueAfterFailure = false
        let app = launchApp(opensDashboard: false, arguments: ["-AppleLanguages", "(fr)"])
        defer { app.terminate() }
        let icon = app.menuBars.statusItems["Eirlo"]
        XCTAssertTrue(icon.waitForExistence(timeout: 5))
        icon.click()
        let open = app.menuItems["menubar.openDashboard"]
        XCTAssertTrue(open.waitForExistence(timeout: 3))
        XCTAssertEqual(open.title, "Ouvrir le tableau de bord")
        XCTAssertFalse(app.menuItems["menubar.checkForUpdates"].isEnabled)
        open.click()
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
        continueAfterFailure = false
        let app = launchApp(arguments: ["-AppleLanguages", "(zh-Hans)", "--uitesting-quick-start"])
        defer { app.terminate() }
        XCTAssertTrue(app.staticTexts["在菜单栏中找到 Eirlo"].waitForExistence(timeout: 5))
        app.descendants(matching: .any)["guide.skip"].click()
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

    func testDashboardWindowOpensAndClosesIndependentlyOfStatusMenu() {
        continueAfterFailure = false
        let app = launchApp(opensDashboard: false)
        let statusItem = app.menuBars.statusItems["Eirlo"]
        let openDashboard = app.menuItems["menubar.openDashboard"]
        let windowApp = dashboardApp
        let dashboards = windowApp.windows.matching(identifier: "dashboard")
        let dashboard = dashboards.firstMatch
        XCTAssertTrue(statusItem.waitForExistence(timeout: 5))
        XCTAssertEqual(windowApp.state, .notRunning)

        statusItem.click()
        openDashboard.click()
        XCTAssertTrue(dashboard.waitForExistence(timeout: 5))
        XCTAssertTrue(openDashboard.frame.isEmpty)
        XCTAssertTrue(dashboard.staticTexts["Thermal overview"].exists)

        dashboard.staticTexts["sidebar.settings"].click()
        let settings = dashboard.descendants(matching: .any)["screen.settings"]
        XCTAssertTrue(settings.waitForExistence(timeout: 2))
        dashboard.buttons[XCUIIdentifierMinimizeWindow].click()
        statusItem.click()
        openDashboard.click()
        XCTAssertTrue(openDashboard.frame.isEmpty)
        XCTAssertEqual(dashboards.count, 1)
        XCTAssertTrue(settings.exists)

        dashboard.buttons[XCUIIdentifierCloseWindow].click()
        XCTAssertTrue(windowApp.wait(for: .notRunning, timeout: 5))
        XCTAssertNotEqual(app.state, .notRunning)
        statusItem.click()
        openDashboard.click()
        XCTAssertTrue(dashboard.staticTexts["Thermal overview"].waitForExistence(timeout: 5))
    }

    func testMenuBarShowsReadingsWhileFanHelperIsStarting() {
        let app = launchApp(opensDashboard: false, arguments: ["--uitesting-slow-helper"])
        let statusItem = app.menuBars.statusItems["Eirlo"]
        guard statusItem.waitForExistence(timeout: 3) else {
            return XCTFail("The menu bar icon should appear before the fan helper finishes starting")
        }
        statusItem.click()
        let cpu = app.descendants(matching: .any)["CPU"]
        XCTAssertTrue(cpu.exists)
        XCTAssertNotEqual(cpu.value as? String, "Temperature unavailable")
        XCTAssertTrue(app.descendants(matching: .any)["GPU"].exists)
        XCTAssertTrue(app.menuItems["menubar.checkForUpdates"].exists)
        let progress = app.activityIndicators["Starting fan control…"]
        XCTAssertTrue(progress.waitForExistence(timeout: 2))
        XCTAssertEqual(app.activityIndicators.count, 1)
        let fanName = app.staticTexts["Fan"]
        XCTAssertGreaterThan(progress.frame.midX, fanName.frame.maxX)
        XCTAssertEqual(progress.frame.midY, fanName.frame.midY, accuracy: 3)
        let fanSpeed = app.sliders["menubar.fan.fan-0.speed"]
        XCTAssertTrue(fanSpeed.exists)
        XCTAssertFalse(fanSpeed.isEnabled)
        let openDashboard = app.menuItems["menubar.openDashboard"]
        XCTAssertTrue(openDashboard.isEnabled)
        openDashboard.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).click()
        let windowApp = dashboardApp
        let dashboard = windowApp.windows["dashboard"]
        XCTAssertTrue(dashboard.activityIndicators["Starting fan control…"].waitForExistence(timeout: 4))
        captureScreenshot(windowApp, name: "UX-fan-control-startup-dashboard")
    }

    func testMenuBarAcceptsFanSettingsWhileFirmwareHandoffIsPending() {
        let app = launchApp(
            opensDashboard: false, arguments: ["--uitesting-slow-fan-handoff", "--uitesting-two-fans"]
        )
        let statusItem = app.menuBars.statusItems["Eirlo"]
        guard statusItem.waitForExistence(timeout: 3) else { return XCTFail("Missing Eirlo menu") }
        statusItem.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).click()
        let disclosure = app.buttons["menubar.fans.individual"]
        guard disclosure.waitForExistence(timeout: 3) else { return XCTFail("Missing individual fan controls") }
        disclosure.click()

        let fanSpeed = app.sliders["menubar.fan.fan-0.speed"]
        let startupProgress = app.activityIndicators["Starting fan control…"]
        XCTAssertTrue(startupProgress.exists)
        XCTAssertEqual(app.activityIndicators.count, 1)
        XCTAssertTrue(app.staticTexts.matching(identifier: "System controlled").firstMatch.exists)
        let startupProgressFrame = startupProgress.frame
        XCTAssertTrue(app.menuItems["menubar.preset"].exists)
        XCTAssertTrue(fanSpeed.isEnabled)
        fanSpeed.coordinate(withNormalizedOffset: CGVector(dx: 0.75, dy: 0.5)).click()
        XCTAssertTrue(app.staticTexts["Change queued"].waitForExistence(timeout: 2))
        captureScreenshot(app, name: "UX-fan-control-handoff-menu")
        XCTAssertTrue(startupProgress.waitForNonExistence(timeout: 18))

        let rightFanSpeed = app.sliders["menubar.fan.fan-1.speed"]
        rightFanSpeed.coordinate(withNormalizedOffset: CGVector(dx: 0.75, dy: 0.5)).click()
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

    func testOpeningStoppedSystemFanDoesNotSendAnImplicitManualAdjustment() async throws {
        let app = launchApp(opensDashboard: false, arguments: ["--uitesting-stopped-fan"])
        app.menuBars.statusItems["Eirlo"].click()
        let preset = app.menuItems["menubar.preset"]
        XCTAssertTrue(preset.waitForExistence(timeout: 3))
        XCTAssertEqual(preset.label, "Preset: System")
        try await Task.sleep(for: .milliseconds(700))
        XCTAssertEqual(preset.label, "Preset: System")
        XCTAssertFalse(app.progressIndicators.firstMatch.exists)
    }

    func testQuickStartSkipsOnceAndReplaysFromSettings() {
        continueAfterFailure = false
        let app = launchApp(arguments: ["--uitesting-quick-start", "--uitesting-control-setup"])
        let skip = app.descendants(matching: .any)["guide.skip"]
        let next = app.buttons["guide.next"]
        XCTAssertTrue(skip.waitForExistence(timeout: 4))
        let temperature = app.descendants(matching: .any)["guide.liveTemperature"]
        XCTAssertTrue(temperature.exists)
        temperature.click()
        captureScreenshot(app, name: "Quick-start-menu")
        skip.click()
        XCTAssertTrue(skip.waitForNonExistence(timeout: 2))
        XCTAssertFalse(app.buttons["preset.performance"].isEnabled)

        app.windows["dashboard"].buttons[XCUIIdentifierCloseWindow].click()
        XCTAssertTrue(app.wait(for: .notRunning, timeout: 5))
        let menu = XCUIApplication()
        menu.menuBars.statusItems["Eirlo"].click()
        menu.menuItems["menubar.openDashboard"].click()
        XCTAssertTrue(app.buttons["overview.enableControl"].waitForExistence(timeout: 5))
        XCTAssertFalse(skip.exists)
        app.staticTexts["sidebar.settings"].click()
        app.buttons["settings.quickStart"].click()
        XCTAssertTrue(next.waitForExistence(timeout: 2))
        XCTAssertEqual((temperature.value as? NSNumber)?.intValue, 1)
        next.click()
        XCTAssertTrue(app.buttons["guide.enableControl"].waitForExistence(timeout: 2))
        XCTAssertTrue(app.descendants(matching: .any)["guide.accessStatus"].exists)
        captureScreenshot(app, name: "Quick-start-approval")
        XCTAssertEqual(next.label, "Skip setup")
        next.click()

        let slider = app.sliders["guide.temperature"]
        XCTAssertTrue(slider.waitForExistence(timeout: 2))
        let output = app.staticTexts["guide.output"]
        let initialValue = output.value as? String
        XCTAssertNotNil(initialValue)
        slider.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.5)).click()
        XCTAssertNotEqual(output.value as? String, initialValue)
        let adjusted = output.value as? String
        app.typeKey(.leftArrow, modifierFlags: [])
        XCTAssertNotEqual(output.value as? String, adjusted)
        let keyboardValue = output.value as? String
        // The example plot sits between the fan gauge and the slider.
        app.sheets.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: 0.57)).click()
        let chartValue = output.value as? String
        XCTAssertNotEqual(chartValue, keyboardValue)
        captureScreenshot(app, name: "Quick-start-curve")
        app.buttons["guide.back"].click()
        XCTAssertTrue(app.buttons["guide.enableControl"].waitForExistence(timeout: 2))
        next.click()
        XCTAssertTrue(output.waitForExistence(timeout: 2))
        XCTAssertEqual(output.value as? String, chartValue)
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(slider.waitForNonExistence(timeout: 2))
        app.staticTexts["sidebar.overview"].click()
        XCTAssertFalse(app.buttons["preset.performance"].isEnabled)
    }

    func testQuickStartClosesWhenMenuBarAppQuits() {
        continueAfterFailure = false
        let app = launchApp(arguments: ["--uitesting-quick-start"])
        XCTAssertTrue(app.buttons["guide.skip"].waitForExistence(timeout: 4))
        XCUIApplication().terminate()
        XCTAssertTrue(app.wait(for: .notRunning, timeout: 5))
    }

    func testSetupGuideReflectsSimulatedApproval() {
        continueAfterFailure = false
        let app = launchApp(arguments: ["--uitesting-control-setup"])
        app.buttons["overview.setupGuide"].click()
        let enable = app.buttons["guide.enableControl"]
        XCTAssertTrue(enable.waitForExistence(timeout: 2))
        enable.click()
        XCTAssertTrue(app.staticTexts["Fan control is available"].waitForExistence(timeout: 3))
        XCTAssertFalse(enable.exists)
        app.buttons["guide.permissionLocation"].click()
        XCTAssertEqual(app.buttons["guide.permissionLocation"].label, "Show presets")
        app.buttons["guide.next"].click()
        XCTAssertTrue(app.sliders["guide.temperature"].waitForExistence(timeout: 2))
        app.buttons["guide.next"].click()
        XCTAssertTrue(app.sliders["guide.temperature"].waitForNonExistence(timeout: 2))
        XCTAssertTrue(app.buttons["preset.performance"].isEnabled)
        XCTAssertTrue(app.buttons["preset.system"].isSelected)
    }

    func testFanControlSetupKeepsMonitoringAvailable() {
        let app = launchApp(arguments: ["--uitesting-control-setup"])
        let enableControl = app.buttons["overview.enableControl"]
        XCTAssertTrue(enableControl.waitForExistence(timeout: 5))
        XCTAssertEqual(enableControl.label, "Enable fan control")
        XCTAssertTrue(app.staticTexts["CPU package"].exists)
        let performance = app.buttons["preset.performance"]
        XCTAssertFalse(performance.isEnabled)
        XCTAssertTrue(app.buttons["preset.system"].isEnabled)

        enableControl.click()

        let performanceEnabled = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "isEnabled == true"), object: performance
        )
        XCTAssertEqual(XCTWaiter.wait(for: [performanceEnabled], timeout: 3), .completed)
        XCTAssertFalse(enableControl.exists)
    }

    func testCurveSetupUnlocksActionsWithoutDiscardingEdits() {
        continueAfterFailure = false
        let app = launchApp(arguments: ["--uitesting-control-setup"])
        app.staticTexts["Fan curves"].click()
        let apply = app.buttons["curve.apply"]
        let save = app.buttons["preset.save"]
        XCTAssertTrue(apply.waitForExistence(timeout: 3))
        XCTAssertFalse(apply.isEnabled)
        XCTAssertFalse(save.isEnabled)
        let preset = app.menuButtons["curve.preset"]
        preset.click()
        XCTAssertTrue(preset.menuItems["System"].isEnabled)
        XCTAssertFalse(preset.menuItems["Performance"].isEnabled)
        app.typeKey(.escape, modifierFlags: [])

        app.buttons["curve.addPoint"].click()
        let count = app.staticTexts["curve.pointCount"]
        XCTAssertEqual(count.value as? String, "5 of 25 points")
        app.buttons["curve.setup"].click()
        app.buttons["guide.enableControl"].click()
        XCTAssertTrue(app.staticTexts["Fan control is available"].waitForExistence(timeout: 3))
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(apply.wait(for: \.isEnabled, toEqual: true, timeout: 2))
        XCTAssertTrue(save.isEnabled)
        XCTAssertEqual(count.value as? String, "5 of 25 points")
        XCTAssertEqual(preset.value as? String, "System")
    }

    func testLocalFanControlDoesNotOfferInAppSetup() {
        let app = launchApp(arguments: ["--uitesting-local-helper-unavailable"])
        XCTAssertTrue(app.staticTexts["CPU package"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["overview.enableControl"].exists)
        XCTAssertTrue(app.buttons["preset.system"].isEnabled)
        XCTAssertFalse(app.buttons["preset.performance"].isEnabled)
        let unavailable = "Install the local fan helper to enable fan control."
        XCTAssertTrue(app.windows["dashboard"].staticTexts[unavailable].exists)
        let menuApp = XCUIApplication()
        menuApp.menuBars.statusItems["Eirlo"].click()
        XCTAssertTrue(menuApp.staticTexts.matching(identifier: unavailable).firstMatch.exists)
        menuApp.menuItems["menubar.preset"].click()
        let performance = menuApp.buttons["menubar.preset.option.Performance"]
        XCTAssertTrue(performance.waitForExistence(timeout: 2))
        XCTAssertFalse(performance.isEnabled)
        XCTAssertTrue(menuApp.buttons["menubar.preset.option.System"].isEnabled)
    }

    func testCurveResetKeepsTheStartingPreset() {
        continueAfterFailure = false
        let app = launchApp()
        defer { app.terminate() }
        XCTAssertTrue(app.staticTexts["Thermal overview"].waitForExistence(timeout: 5))
        app.staticTexts["Fan curves"].click()

        let preset = app.menuButtons["curve.preset"]
        XCTAssertTrue(preset.waitForExistence(timeout: 3))

        let starter = app.menuButtons["curve.starter"]
        starter.click()
        starter.menuItems["Performance"].click()
        XCTAssertEqual(preset.value as? String, "System")

        let smartReading = app.staticTexts["curve.liveSensor.source.smart"]
        let smartDot = app.descendants(matching: .any)["curve.liveDot.source.smart"].firstMatch
        let cpuDot = app.descendants(matching: .any)["curve.liveDot.source.cpu"].firstMatch
        let gpuDot = app.descendants(matching: .any)["curve.liveDot.source.gpu"].firstMatch
        XCTAssertTrue(smartReading.exists)
        XCTAssertTrue(smartDot.exists)
        XCTAssertFalse(cpuDot.exists)
        XCTAssertFalse(gpuDot.exists)

        let source = app.menuButtons["curve.sensorSlot.source.smart"]
        source.click()
        source.menuItems["Highest CPU temperature"].click()
        let cpu = app.menuButtons["curve.sensorSlot.source.cpu"]
        XCTAssertEqual(cpu.value as? String, "Highest CPU temperature")
        XCTAssertTrue(cpuDot.exists)
        XCTAssertFalse(smartDot.exists)
        XCTAssertFalse(gpuDot.exists)

        preset.click()
        preset.menuItems["Balanced"].click()
        let selectionApplies = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "value == %@", "Balanced"), object: preset
        )
        XCTAssertEqual(XCTWaiter.wait(for: [selectionApplies], timeout: 3), .completed)

        let reset = app.buttons["curve.reset"]
        XCTAssertTrue(reset.waitForExistence(timeout: 2))
        let editorReady = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "isEnabled == true"), object: reset
        )
        XCTAssertEqual(XCTWaiter.wait(for: [editorReady], timeout: 3), .completed)
        XCTAssertEqual(cpu.value as? String, "Highest CPU temperature")
        XCTAssertEqual(reset.label, "Reset to Performance")
        app.buttons["curve.apply"].click()
        XCTAssertEqual(reset.label, "Reset to Performance")
    }

    func testCanvasButtonsAddAndRemoveCurvePoints() {
        continueAfterFailure = false
        let app = launchApp()
        defer { app.terminate() }
        XCTAssertTrue(app.staticTexts["Thermal overview"].waitForExistence(timeout: 5))
        app.staticTexts["Fan curves"].click()

        let chart = app.descendants(matching: .any)["curve.chart"].firstMatch
        let add = app.buttons["curve.addPoint"]
        let remove = app.buttons["curve.removePoint"]
        let pointCount = app.staticTexts["curve.pointCount"]
        XCTAssertTrue(add.waitForExistence(timeout: 3))
        XCTAssertEqual(add.label, "Add point")
        XCTAssertEqual(remove.label, "Remove point")
        XCTAssertFalse(remove.isEnabled)
        XCTAssertTrue(chart.frame.contains(add.frame))
        XCTAssertTrue(chart.frame.contains(remove.frame))
        XCTAssertTrue(chart.frame.contains(pointCount.frame))
        XCTAssertEqual(pointCount.value as? String, "4 of 25 points")
        XCTAssertEqual(add.value as? String, "4 points")

        add.click()
        XCTAssertEqual(add.value as? String, "5 points")
        add.click()
        XCTAssertEqual(add.value as? String, "6 points")
        remove.click()
        XCTAssertEqual(add.value as? String, "5 points")
        add.click()
        XCTAssertEqual(add.value as? String, "6 points")

        let apply = app.buttons["curve.apply"]
        apply.click()
        let applied = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "isEnabled == true"), object: apply
        )
        XCTAssertEqual(XCTWaiter.wait(for: [applied], timeout: 3), .completed)
        app.staticTexts["sidebar.overview"].click()
        app.staticTexts["Fan curves"].click()
        XCTAssertEqual(add.value as? String, "6 points")

        add.click()
        XCTAssertEqual(add.value as? String, "7 points")
        for remainingCount in stride(from: 6, through: 2, by: -1) {
            remove.click()
            XCTAssertEqual(add.value as? String, "\(remainingCount) points")
        }
        XCTAssertFalse(remove.isEnabled)

        let reset = app.buttons["curve.reset"]
        reset.click()
        XCTAssertEqual(pointCount.value as? String, "4 of 25 points")

        for _ in 5...25 {
            add.click()
        }
        XCTAssertEqual(pointCount.value as? String, "25 of 25 points")
        XCTAssertFalse(add.isEnabled)
        let smart = app.buttons["curve.sensorPoint.source.smart"]
        XCTAssertFalse(smart.isEnabled)
        XCTAssertTrue(app.menuButtons["curve.sensorSlot.source.smart"].isEnabled)
        captureScreenshot(app, name: "UX-curve-canvas-controls")

        remove.click()
        XCTAssertEqual(pointCount.value as? String, "24 of 25 points")
        XCTAssertTrue(add.isEnabled)
        XCTAssertTrue(smart.isEnabled)
    }

    func testCurveEditorAssignsSensorsToIndividualPoints() {
        continueAfterFailure = false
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

        app.buttons["curve.removeSensor.source.sensor.airport"].click()
        XCTAssertFalse(wifi.exists)
        XCTAssertFalse(wifiLegend.exists)
        XCTAssertEqual(pointCount.value as? String, "7 of 25 points")

        app.buttons["curve.removeSensor.source.gpu"].click()
        XCTAssertFalse(gpu.exists)
        XCTAssertEqual(pointCount.value as? String, "7 of 25 points")
        XCTAssertFalse(app.buttons["curve.removeSensor.source.smart"].exists)
    }

    func testCurveEditorSwitchesBetweenAllFansAndSeparateCurves() {
        continueAfterFailure = false
        let app = launchApp(arguments: ["--uitesting-two-fans"])
        defer { app.terminate() }
        XCTAssertTrue(app.staticTexts["Thermal overview"].waitForExistence(timeout: 5))
        app.staticTexts["Fan curves"].click()
        XCTAssertTrue(app.staticTexts["Fan curve editor"].waitForExistence(timeout: 3))

        let chart = app.descendants(matching: .any)["curve.chart"].firstMatch
        let apply = app.buttons["curve.apply"]
        let starter = app.menuButtons["curve.starter"]
        XCTAssertTrue(chart.waitForExistence(timeout: 3))
        XCTAssertTrue(apply.isHittable)
        XCTAssertEqual(starter.value as? String, "System")
        let chartFrame = chart.frame
        let applyFrame = apply.frame
        captureScreenshot(app, name: "Curve-editor-all-fans")

        app.radioButtons["Separate curves"].click()
        XCTAssertEqual(starter.value as? String, "System")
        let fanPicker = app.descendants(matching: .any)["curve.fan"].firstMatch
        XCTAssertTrue(fanPicker.waitForExistence(timeout: 2))
        let rightFan = fanPicker.radioButtons["Right fan"]
        rightFan.click()
        XCTAssertEqual(starter.value as? String, "System")
        XCTAssertEqual(chart.frame, chartFrame)
        XCTAssertEqual(apply.frame, applyFrame)

        let preset = app.descendants(matching: .any)["curve.preset"].firstMatch
        preset.click()
        preset.menuItems["Balanced"].click()
        let presetApplied = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", "Balanced"), object: preset)
        XCTAssertEqual(XCTWaiter.wait(for: [presetApplied], timeout: 3), .completed)
        XCTAssertEqual(String(describing: rightFan.value ?? ""), "1")
        XCTAssertEqual(chart.frame, chartFrame)
        XCTAssertEqual(apply.frame, applyFrame)
        captureScreenshot(app, name: "Curve-editor-separate-fans")

        starter.click()
        starter.menuItems["Performance"].click()
        XCTAssertEqual(starter.value as? String, "Performance")
        app.radioButtons["All fans"].click()
        XCTAssertEqual(starter.value as? String, "Performance")
        app.radioButtons["Separate curves"].click()
        XCTAssertEqual(starter.value as? String, "Performance")

        let addPoint = app.buttons["curve.addPoint"]
        addPoint.click()
        XCTAssertEqual(starter.value as? String, "My curve")

        app.typeKey("s", modifierFlags: .command)
        let nameField = app.textFields["preset.name"]
        XCTAssertTrue(nameField.waitForExistence(timeout: 2))
        nameField.click()
        app.typeKey("a", modifierFlags: .command)
        nameField.typeText("Rendering")
        app.buttons["Apply and save"].click()
        let presetSaved = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "value == %@", "Rendering"), object: preset
        )
        let editorPresetSaved = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "isEnabled == true AND value == %@", "Rendering"), object: starter
        )
        XCTAssertEqual(XCTWaiter.wait(for: [presetSaved, editorPresetSaved], timeout: 3), .completed)

        let reset = app.buttons["curve.reset"]
        let savedPointCount = addPoint.value as? String
        addPoint.click()
        XCTAssertEqual(starter.value as? String, "Rendering")
        XCTAssertEqual(reset.label, "Reset to Rendering")
        reset.click()
        XCTAssertEqual(addPoint.value as? String, savedPointCount)

        addPoint.click()
        let updatedPointCount = addPoint.value as? String
        XCTAssertNotEqual(updatedPointCount, savedPointCount)
        app.radioButtons["All fans"].click()
        starter.click()
        starter.menuItems["System"].click()
        let saveChanges = app.buttons["Save"]
        XCTAssertTrue(saveChanges.waitForExistence(timeout: 3))
        saveChanges.click()
        XCTAssertEqual(starter.value as? String, "System")
        starter.click()
        starter.menuItems["Rendering"].click()
        XCTAssertEqual(reset.label, "Reset to Rendering")
        XCTAssertEqual(addPoint.value as? String, updatedPointCount)
        app.radioButtons["All fans"].click()
        XCTAssertEqual(chart.frame, chartFrame)
        XCTAssertEqual(apply.frame, applyFrame)
    }

    func testSwitchingCurvePresetCanSaveDiscardOrKeepNewEdits() {
        continueAfterFailure = false
        let app = launchApp()
        defer { app.terminate() }
        XCTAssertTrue(app.staticTexts["Thermal overview"].waitForExistence(timeout: 5))
        app.staticTexts["Fan curves"].click()

        let starter = app.menuButtons["curve.starter"]
        let addPoint = app.buttons["curve.addPoint"]
        XCTAssertTrue(addPoint.waitForExistence(timeout: 3))
        addPoint.click()
        starter.click()
        starter.menuItems["Performance"].click()
        let cancel = app.buttons["Cancel"]
        XCTAssertTrue(cancel.waitForExistence(timeout: 3))
        cancel.click()
        XCTAssertEqual(starter.value as? String, "My curve")
        XCTAssertEqual(addPoint.value as? String, "5 points")

        starter.click()
        starter.menuItems["Performance"].click()
        app.buttons["Discard Changes"].click()
        XCTAssertEqual(starter.value as? String, "Performance")
        XCTAssertEqual(addPoint.value as? String, "4 points")

        addPoint.click()
        starter.click()
        starter.menuItems["Balanced"].click()
        let nameField = app.textFields.firstMatch
        XCTAssertTrue(nameField.waitForExistence(timeout: 3))
        nameField.click()
        app.typeKey("a", modifierFlags: .command)
        nameField.typeText("Quiet curve")
        app.buttons["Save"].click()
        let showsSavedStarter = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "value == %@", "Balanced"), object: starter
        )
        XCTAssertEqual(XCTWaiter.wait(for: [showsSavedStarter], timeout: 5), .completed)
        XCTAssertEqual(app.menuButtons["curve.preset"].value as? String, "System")

        starter.click()
        starter.menuItems["Quiet curve"].click()
        XCTAssertEqual(starter.value as? String, "Quiet curve")
        XCTAssertEqual(addPoint.value as? String, "5 points")
    }

    func testLiveTemperatureSourceFollowsSwitch() {
        continueAfterFailure = false
        let app = launchApp()
        app.staticTexts["sidebar.settings"].click()
        let toggle = app.descendants(matching: .any)["settings.liveTemperature"]
        let source = app.descendants(matching: .any)["settings.liveTemperatureSource"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 2))
        XCTAssertFalse(source.exists)
        toggle.click()
        XCTAssertTrue(source.waitForExistence(timeout: 2))
        toggle.click()
        XCTAssertTrue(source.waitForNonExistence(timeout: 2))
    }

    func testKeyboardNavigationShowsCoreDashboardScreens() {
        continueAfterFailure = false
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
        XCTAssertTrue(app.buttons["preset.save"].exists)
        XCTAssertFalse(app.staticTexts["Presets"].exists)

        app.typeKey(.downArrow, modifierFlags: [])
        let settingsPage = app.descendants(matching: .any)["screen.settings"]
        XCTAssertTrue(settingsPage.waitForExistence(timeout: 2))
        XCTAssertTrue(app.descendants(matching: .any)["settings.temperatureUnit"].waitForExistence(timeout: 2))
        XCTAssertTrue(app.descendants(matching: .any)["settings.liveTemperature"].exists)
        XCTAssertTrue(app.staticTexts["Temperature beside the menu bar icon"].exists)
        XCTAssertTrue(app.descendants(matching: .any)["settings.launchAtLogin"].exists)
        let temperatureBlocks = app.descendants(matching: .any)["settings.temperatureBlocks"]
        XCTAssertTrue(temperatureBlocks.exists)
        XCTAssertTrue(app.descendants(matching: .any)["settings.temperatureBlocks.source.1"].exists)
        XCTAssertTrue(app.descendants(matching: .any)["settings.temperatureBlocks.source.2"].exists)
        XCTAssertTrue(app.buttons["settings.temperatureBlocks.add"].exists)
        let settingsFrame = settingsPage.firstMatch.frame
        let blocksFrame = temperatureBlocks.firstMatch.frame
        XCTAssertEqual(
            blocksFrame.minX - settingsFrame.minX,
            settingsFrame.maxX - blocksFrame.maxX,
            accuracy: 2,
            "Settings should fill the detail pane with equal horizontal margins"
        )
        captureScreenshot(app, name: "UX-settings")

        let preset = app.menuButtons["curve.preset"]
        XCTAssertTrue(preset.isEnabled)

        app.typeKey(.downArrow, modifierFlags: [])
        XCTAssertTrue(app.descendants(matching: .any)["screen.about"].waitForExistence(timeout: 2))
        XCTAssertTrue(preset.isEnabled)
        XCTAssertTrue(app.staticTexts["Monitor temperatures and adjust your Mac’s fans."].waitForExistence(timeout: 2))
        XCTAssertTrue(app.descendants(matching: .any)["about.version"].exists)
        XCTAssertTrue(app.descendants(matching: .any)["settings.checkForUpdates"].waitForExistence(timeout: 2))
        captureScreenshot(app, name: "UX-keyboard-about")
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

    func testMenuBarSwitchesBetweenSharedAndIndividualFanControls() throws {
        continueAfterFailure = false
        let app = launchApp(opensDashboard: false, arguments: ["--uitesting-two-fans"])
        let statusItem = app.menuBars.statusItems["Eirlo"]
        XCTAssertTrue(statusItem.waitForExistence(timeout: 5))
        statusItem.click()

        let disclosure = app.buttons["menubar.fans.individual"]
        let shared = app.sliders["menubar.fans.speed"]
        let left = app.sliders["menubar.fan.fan-0.speed"]
        let right = app.sliders["menubar.fan.fan-1.speed"]
        waitForHittable(shared)
        XCTAssertTrue(app.staticTexts["Both fans"].exists)
        XCTAssertFalse(left.exists)
        XCTAssertFalse(right.exists)
        captureScreenshot(app, name: "UX-menu-shared-fan-control")

        shared.coordinate(withNormalizedOffset: CGVector(dx: 0.75, dy: 0.5)).click()
        let sharedRPM = try XCTUnwrap(shared.value as? NSNumber).intValue
        XCTAssertTrue((1_700...5_775).contains(sharedRPM))
        disclosure.click()
        waitForHittable(right)
        XCTAssertFalse(shared.exists)
        XCTAssertEqual((left.value as? NSNumber)?.intValue, sharedRPM)
        XCTAssertEqual((right.value as? NSNumber)?.intValue, sharedRPM)
        captureScreenshot(app, name: "UX-menu-individual-fan-controls")

        left.coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: 0.5)).click()
        let leftRPM = try XCTUnwrap(left.value as? NSNumber).intValue
        XCTAssertNotEqual(leftRPM, sharedRPM)
        XCTAssertEqual((right.value as? NSNumber)?.intValue, sharedRPM)
        disclosure.click()
        waitForHittable(shared)
        XCTAssertFalse(right.exists)
        XCTAssertTrue(app.staticTexts["Different settings"].exists)

        disclosure.click()
        waitForHittable(right)
        XCTAssertFalse(shared.exists)
        XCTAssertEqual((left.value as? NSNumber)?.intValue, leftRPM)
        XCTAssertEqual((right.value as? NSNumber)?.intValue, sharedRPM)
    }

    func testMenuSliderDragsRepeatedlyWithInactiveControls() {
        continueAfterFailure = false
        let app = launchApp(opensDashboard: false, arguments: ["--uitesting-two-fans"])
        let statusItem = app.menuBars.statusItems["Eirlo"]
        XCTAssertTrue(statusItem.waitForExistence(timeout: 5))
        statusItem.click()
        app.buttons["menubar.fans.individual"].click()
        let leftFan = app.sliders["menubar.fan.fan-0.speed"]
        let rightFan = app.sliders["menubar.fan.fan-1.speed"]
        let drags: [(slider: XCUIElement, fraction: Double, expectedRPM: ClosedRange<Double>)] = [
            (leftFan, 1.10, 6_550...6_550),
            (rightFan, 1.10, 5_775...5_775),
            (leftFan, 0.25, 2_700...3_100),
            (rightFan, 0.25, 2_370...2_770)
        ]
        for (slider, fraction, expectedRPM) in drags {
            let thumb = slider.descendants(matching: .valueIndicator).firstMatch
            let thumbIsVisible = XCTNSPredicateExpectation(
                predicate: NSPredicate { _, _ in slider.isHittable && !thumb.frame.isEmpty },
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
            let changesValue = XCTNSPredicateExpectation(
                predicate: NSPredicate { _, _ in
                    guard slider.isHittable, let rpm = (slider.value as? NSNumber)?.doubleValue else {
                        return false
                    }
                    return expectedRPM.contains(rpm)
                },
                object: slider
            )
            XCTAssertEqual(
                XCTWaiter.wait(for: [changesValue], timeout: 3), .completed,
                "Slider ignored drag to \(fraction): \(slider.debugDescription)"
            )
        }
        captureScreenshot(app, name: "UX-menu-repeated-slider-drags")
    }

    func testDashboardShowsSharedSpeedAboveIndividualFans() throws {
        continueAfterFailure = false
        let app = launchApp(arguments: ["--uitesting-two-fans"])
        let dashboard = app.windows["dashboard"]
        let shared = dashboard.sliders["overview.fans.speed"]
        let left = dashboard.sliders["fan.fan-0.speed"]
        let right = dashboard.sliders["fan.fan-1.speed"]

        waitForHittable(shared)
        XCTAssertTrue(dashboard.staticTexts["Both fans"].exists)
        XCTAssertTrue(left.isHittable)
        XCTAssertTrue(right.isHittable)
        XCTAssertLessThan(shared.frame.maxY, min(left.frame.minY, right.frame.minY))
        XCTAssertGreaterThan(shared.frame.width, max(left.frame.width, right.frame.width))
        captureScreenshot(app, name: "UX-dashboard-shared-and-individual-fan-controls")

        shared.coordinate(withNormalizedOffset: CGVector(dx: 0.75, dy: 0.5)).click()
        let sharedRPM = try XCTUnwrap(shared.value as? NSNumber).intValue
        XCTAssertTrue((1_700...5_775).contains(sharedRPM))
        XCTAssertEqual((left.value as? NSNumber)?.intValue, sharedRPM)
        XCTAssertEqual((right.value as? NSNumber)?.intValue, sharedRPM)

        let rpm = dashboard.textFields["overview.fans.rpm"]
        let setSpeed = dashboard.buttons["overview.fans.setSpeed"]
        rpm.click()
        rpm.typeText("6000")
        XCTAssertFalse(setSpeed.isEnabled)
        rpm.typeKey("a", modifierFlags: .command)
        rpm.typeText("4200")
        setSpeed.click()
        XCTAssertEqual((shared.value as? NSNumber)?.intValue, 4_200)
        XCTAssertEqual((left.value as? NSNumber)?.intValue, 4_200)
        XCTAssertEqual((right.value as? NSNumber)?.intValue, 4_200)
    }

    func testDashboardSliderCommitsKeyboardAdjustment() throws {
        continueAfterFailure = false
        let app = launchApp()
        let dashboardSlider = app.windows["dashboard"].sliders["fan.fan-0.speed"]
        XCTAssertTrue(dashboardSlider.waitForExistence(timeout: 5))
        dashboardSlider.coordinate(withNormalizedOffset: CGVector(dx: 0.75, dy: 0.5)).click()
        let becomesPersonalised = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "isSelected == true"), object: app.buttons["preset.personalised"]
        )
        XCTAssertEqual(XCTWaiter.wait(for: [becomesPersonalised], timeout: 3), .completed)
        let previousRPM = try XCTUnwrap(dashboardSlider.value as? NSNumber).doubleValue
        app.typeKey(.rightArrow, modifierFlags: [])
        let keyboardChangesValue = XCTNSPredicateExpectation(
            predicate: NSPredicate { _, _ in
                (dashboardSlider.value as? NSNumber)?.doubleValue ?? 0 > previousRPM
            },
            object: dashboardSlider
        )
        XCTAssertEqual(
            XCTWaiter.wait(for: [keyboardChangesValue], timeout: 3), .completed,
            "Before: \(previousRPM); after: \(dashboardSlider.debugDescription)"
        )

        app.typeKey("w", modifierFlags: .command)
        XCTAssertTrue(app.wait(for: .notRunning, timeout: 5))

        let menuApp = XCUIApplication()
        menuApp.menuBars.statusItems["Eirlo"].click()
        let menuSlider = menuApp.sliders["menubar.fan.fan-0.speed"]
        XCTAssertTrue(menuSlider.waitForExistence(timeout: 5))
        let committedKeyboardTarget = XCTNSPredicateExpectation(
            predicate: NSPredicate { _, _ in
                (menuSlider.value as? NSNumber)?.doubleValue ?? 0 > previousRPM
            }, object: menuSlider
        )
        XCTAssertEqual(XCTWaiter.wait(for: [committedKeyboardTarget], timeout: 3), .completed)
    }

    func testPresetChangesRestoreManualTargetAndColorWithoutClosingMenu() throws {
        continueAfterFailure = false
        let app = launchApp(opensDashboard: false)
        let statusItem = app.menuBars.statusItems["Eirlo"]
        XCTAssertTrue(statusItem.waitForExistence(timeout: 5))
        statusItem.click()
        let slider = app.sliders["menubar.fan.fan-0.speed"]
        waitForHittable(slider)
        slider.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.5)).click()
        let preset = app.menuItems["menubar.preset"]
        let manualSelection = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "label == %@", "Preset: Personalised"), object: preset
        )
        XCTAssertEqual(XCTWaiter.wait(for: [manualSelection], timeout: 3), .completed)
        let manualRPM = try XCTUnwrap(slider.value as? NSNumber).doubleValue

        preset.click()
        let maxCooling = app.buttons["menubar.preset.option.Max Cooling"]
        XCTAssertTrue(maxCooling.waitForExistence(timeout: 2))
        maxCooling.click()
        let reachesMax = XCTNSPredicateExpectation(
            predicate: NSPredicate { _, _ in (slider.value as? NSNumber)?.intValue == 6_550 },
            object: slider
        )
        XCTAssertEqual(XCTWaiter.wait(for: [reachesMax], timeout: 3), .completed)

        let manual = app.buttons["menubar.preset.option.Personalised"]
        XCTAssertTrue(manual.waitForExistence(timeout: 2))
        manual.click()
        let restoresManual = XCTNSPredicateExpectation(
            predicate: NSPredicate { _, _ in
                guard let rpm = slider.value as? NSNumber else { return false }
                return abs(rpm.doubleValue - manualRPM) < 2 && self.sliderHasBlueTint(slider)
            }, object: slider
        )
        XCTAssertEqual(XCTWaiter.wait(for: [restoresManual], timeout: 3), .completed)
        captureScreenshot(app, name: "UX-preset-target-and-inactive-menu-color")
    }

    private func sliderHasBlueTint(_ slider: XCUIElement) -> Bool {
        guard let bitmap = NSBitmapImageRep(data: slider.screenshot().pngRepresentation) else {
            return false
        }

        var bluePixelCount = 0
        for y in stride(from: 0, to: bitmap.pixelsHigh, by: 2) {
            for x in stride(from: 0, to: bitmap.pixelsWide, by: 2) {
                guard let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else {
                    continue
                }
                if color.blueComponent > 0.65,
                   color.blueComponent > color.redComponent + 0.25,
                   color.blueComponent > color.greenComponent + 0.08 {
                    bluePixelCount += 1
                    if bluePixelCount >= 8 { return true }
                }
            }
        }
        return false
    }
}
