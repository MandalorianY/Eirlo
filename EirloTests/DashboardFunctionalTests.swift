import XCTest
@testable import Eirlo

@MainActor
final class DashboardFunctionalTests: XCTestCase {
    func testIndividualPresetsApplyAndRestoreIndependently() async throws {
        var snapshot = ThermalSnapshot.fixture
        snapshot.fans.append(Fan(
            id: "fan-right", name: "Right fan", minimumRPM: 1_500, maximumRPM: 5_775,
            currentRPM: 1_880, targetRPM: 1_880, mode: .automatic
        ))
        let gateway = TestHardwareGateway(snapshot: snapshot)
        gateway.refreshCapturedAtOnRead = true
        let repository = InMemoryPresetRepository()
        let controller = DashboardController(gateway: gateway, repository: repository)
        await controller.bootstrap()
        let balanced = try XCTUnwrap(controller.presets.first { $0.kind == .balanced })
        let maximum = try XCTUnwrap(controller.presets.first { $0.kind == .maximum })

        await controller.requestPreset(balanced.id, for: "fan-left")?.value
        XCTAssertEqual(gateway.snapshot.fans.map(\.mode), [.curve, .automatic])
        await controller.requestPreset(maximum.id, for: "fan-right")?.value
        XCTAssertEqual(gateway.snapshot.fans.map(\.mode), [.curve, .fixed])
        XCTAssertEqual(controller.telemetry.fans.map { controller.appliedPreset(for: $0)?.id }, [balanced.id, maximum.id])
        XCTAssertNil(controller.appliedPreset)

        await controller.restoreAutomaticControl()
        let restarted = DashboardController(gateway: gateway, repository: repository)
        await restarted.bootstrap()
        await restarted.refresh()
        XCTAssertEqual(restarted.telemetry.fans.map { restarted.appliedPreset(for: $0)?.id }, [balanced.id, maximum.id])
        await restarted.restoreAutomaticControl()
    }

    func testBootstrapLoadsPresetsAndAppliesSystemControl() async {
        let gateway = TestHardwareGateway()
        let repository = InMemoryPresetRepository()
        let controller = DashboardController(gateway: gateway, repository: repository)

        await controller.bootstrap()

        XCTAssertFalse(controller.isMonitoring, "Hidden System mode must become idle after bootstrap")
        XCTAssertEqual(controller.presets.count, 4)
        XCTAssertEqual(controller.selectedPreset?.name, "System")
        XCTAssertEqual(gateway.commands.last?.mode, .automatic)
    }

    func testRestartReappliesLastSelectedPreset() async throws {
        let gateway = TestHardwareGateway()
        let repository = InMemoryPresetRepository()
        let firstController = DashboardController(gateway: gateway, repository: repository)
        await firstController.bootstrap()
        let performance = try XCTUnwrap(firstController.presets.first(where: { $0.name == "Performance" }))
        await firstController.applyPreset(performance.id)

        await firstController.restoreAutomaticControl()
        let restartedController = DashboardController(gateway: gateway, repository: repository)
        await restartedController.bootstrap()

        XCTAssertEqual(restartedController.selectedPreset?.name, "Performance")
        XCTAssertEqual(gateway.commands.last?.mode, .curve)
    }

    func testBuiltInCurvesScaleToEachFanAndSavedAbsoluteTargetsArePreserved() async throws {
        var snapshot = ThermalSnapshot.fixture
        snapshot.sensors[0].temperature = 82
        snapshot.fans = [
            Fan(id: "fan-left", name: "Left fan", minimumRPM: 2_100, maximumRPM: 7_000,
                currentRPM: 2_100, targetRPM: 2_100, mode: .automatic),
            Fan(id: "fan-right", name: "Right fan", minimumRPM: 1_500, maximumRPM: 5_500,
                currentRPM: 1_500, targetRPM: 1_500, mode: .automatic)
        ]
        let presets = Preset.defaults(for: snapshot.fans)
        let performance = try XCTUnwrap(presets.first { $0.kind == .performance })
        var saved = Preset(name: "Saved Performance", profiles: performance.profiles)
        for index in saved.profiles.indices {
            saved.profiles[index].curve.referenceRPMRange = nil
        }
        let repository = InMemoryPresetRepository(presets: presets + [saved], selectedPresetID: performance.id)
        let gateway = TestHardwareGateway(snapshot: snapshot)
        let controller = DashboardController(gateway: gateway, repository: repository)
        await controller.bootstrap()

        XCTAssertEqual(controller.selectedPresetID, performance.id)
        XCTAssertEqual(gateway.snapshot.fans.map(\.targetRPM), [7_000, 5_500])
        let rpmAt66 = snapshot.fans.map { fan in
            controller.curve(for: fan.id).resolved(in: fan.rpmRange).points.first { $0.temperature == 66 }?.rpm
        }
        XCTAssertEqual(rpmAt66, [5_296, 4_109])
        await controller.applyPreset(saved.id)
        XCTAssertEqual(controller.appliedPreset?.id, saved.id)
        for (fan, profile) in zip(snapshot.fans, saved.profiles) {
            XCTAssertEqual(controller.curve(for: fan.id).resolved(in: fan.rpmRange), profile.curve)
        }
        XCTAssertEqual(repository.load().first { $0.id == saved.id }, saved)
        await controller.restoreAutomaticControl()
    }

    func testFixedSpeedRequestFlowsFromControllerToBoundary() async {
        let gateway = TestHardwareGateway()
        let controller = DashboardController(gateway: gateway, repository: InMemoryPresetRepository())
        await controller.bootstrap()

        await controller.setFixedRPM(4_200, for: "fan-left")

        XCTAssertEqual(gateway.commands.last, .init(fanID: "fan-left", mode: .fixed, targetRPM: 4_200))
        XCTAssertNil(controller.selectedPresetID)
        XCTAssertEqual(controller.selectedPresetName, "Personalised")
    }

    func testSharedFixedSpeedUsesOneTargetWithinBothFansLimits() async throws {
        var snapshot = ThermalSnapshot.fixture
        snapshot.fans.append(Fan(
            id: "fan-right", name: "Right fan", minimumRPM: 2_000, maximumRPM: 5_400,
            currentRPM: 2_100, targetRPM: 2_100, mode: .automatic
        ))
        let gateway = TestHardwareGateway(snapshot: snapshot)
        let controller = DashboardController(gateway: gateway, repository: InMemoryPresetRepository())
        await controller.bootstrap()

        XCTAssertNil(controller.requestFixedRPMForAllFans(1_900))
        XCTAssertNil(controller.requestFixedRPMForAllFans(5_500))
        let request = try XCTUnwrap(controller.requestFixedRPMForAllFans(4_200))
        await request.value

        XCTAssertEqual(gateway.snapshot.fans.map(\.mode), [.fixed, .fixed])
        XCTAssertEqual(gateway.snapshot.fans.map(\.targetRPM), [4_200, 4_200])
        XCTAssertEqual(controller.personalisedProfiles.map(\.fixedRPM), [4_200, 4_200])
        await controller.restoreAutomaticControl()
    }

    func testBatchCurvesApplySharedThenIndependentSettingsToBothFans() async {
        var snapshot = ThermalSnapshot.fixture
        snapshot.fans.append(Fan(
            id: "fan-right", name: "Right fan", minimumRPM: 2_000, maximumRPM: 5_400,
            currentRPM: 2_100, targetRPM: 2_100, mode: .automatic
        ))
        let gateway = TestHardwareGateway(snapshot: snapshot)
        let repository = InMemoryPresetRepository()
        let controller = DashboardController(gateway: gateway, repository: repository)
        await controller.bootstrap()

        let shared = FanCurve(source: .smart, points: [
            FanCurvePoint(temperature: 50, rpm: 3_600),
            FanCurvePoint(temperature: 90, rpm: 3_600)
        ])
        await controller.updateCurves(["fan-left": shared, "fan-right": shared])
        XCTAssertEqual(gateway.snapshot.fans.map(\.mode), [.curve, .curve])
        XCTAssertEqual(gateway.snapshot.fans.map(\.targetRPM), [3_600, 3_600])

        var right = shared
        right.source = .cpu
        right.points[1].rpm = 6_000
        await controller.updateCurves(["fan-left": shared, "fan-right": right])
        XCTAssertEqual(controller.curve(for: "fan-left"), shared)
        XCTAssertEqual(controller.curve(for: "fan-right").source, .cpu)
        XCTAssertEqual(controller.curve(for: "fan-right").points.last?.rpm, 5_400)
        XCTAssertEqual(repository.controlSelection, .personalised(controller.personalisedProfiles))
        await controller.restoreAutomaticControl()
    }

    func testRestartFromFixedSpeedRestoresPersonalisedMode() async {
        let gateway = TestHardwareGateway()
        let repository = InMemoryPresetRepository()
        let firstController = DashboardController(gateway: gateway, repository: repository)
        await firstController.bootstrap()
        await firstController.setFixedRPM(4_200, for: "fan-left")
        XCTAssertEqual(
            repository.controlSelection,
            .personalised([
                FanProfile(
                    fanID: "fan-left",
                    mode: .fixed,
                    fixedRPM: 4_200,
                    curve: .balanced
                )
            ])
        )

        let restartedController = DashboardController(gateway: gateway, repository: repository)
        await restartedController.bootstrap()

        XCTAssertNil(restartedController.selectedPresetID)
        XCTAssertEqual(restartedController.selectedPresetName, "Personalised")
        XCTAssertEqual(restartedController.mode(for: "fan-left"), .fixed)
        XCTAssertEqual(gateway.commands.last, .init(fanID: "fan-left", mode: .fixed, targetRPM: 4_200))
    }

    func testBeginningSliderAdjustmentImmediatelySwitchesToPersonalised() async throws {
        let gateway = TestHardwareGateway()
        let controller = DashboardController(gateway: gateway, repository: InMemoryPresetRepository())
        await controller.bootstrap()
        let performance = try XCTUnwrap(controller.presets.first(where: { $0.name == "Performance" }))
        await controller.applyPreset(performance.id)

        controller.beginPersonalisedAdjustment()

        XCTAssertNil(controller.selectedPresetID)
        XCTAssertEqual(controller.selectedPresetName, "Personalised")
    }

    func testFixedSpeedAfterBeginningSliderAdjustmentUpdatesPersonalisedProfile() async throws {
        let gateway = TestHardwareGateway()
        let repository = InMemoryPresetRepository()
        let controller = DashboardController(gateway: gateway, repository: repository)
        await controller.bootstrap()
        let performance = try XCTUnwrap(controller.presets.first(where: { $0.name == "Performance" }))
        await controller.applyPreset(performance.id)

        controller.beginPersonalisedAdjustment()
        await controller.setFixedRPM(6_550, for: "fan-left")

        XCTAssertEqual(controller.personalisedSummary, "\(6_500.formatted()) RPM")
        XCTAssertEqual(controller.personalisedProfiles.first?.mode, .fixed)
        XCTAssertEqual(controller.personalisedProfiles.first?.fixedRPM, 6_500)
        XCTAssertEqual(
            repository.controlSelection,
            .personalised([
                FanProfile(
                    fanID: "fan-left",
                    mode: .fixed,
                    fixedRPM: 6_500,
                    curve: .performance
                )
            ])
        )
    }

    func testPersonalisedControlRetainsLastManualRPMWhenSwitchingPresets() async throws {
        let gateway = TestHardwareGateway()
        let repository = InMemoryPresetRepository()
        let controller = DashboardController(gateway: gateway, repository: repository)
        await controller.bootstrap()

        await controller.setFixedRPM(4_200, for: "fan-left")

        XCTAssertEqual(controller.personalisedSummary, "\(4_200.formatted()) RPM")
        let balanced = try XCTUnwrap(controller.presets.first(where: { $0.name == "Balanced" }))
        await controller.applyPreset(balanced.id)

        await controller.applyPersonalised()

        XCTAssertNil(controller.selectedPresetID)
        XCTAssertEqual(controller.selectedPresetName, "Personalised")
        XCTAssertEqual(controller.mode(for: "fan-left"), .fixed)
        XCTAssertEqual(gateway.commands.last, .init(fanID: "fan-left", mode: .fixed, targetRPM: 4_200))
    }

    func testPersonalisedSummarizesAndRestoresEachFansMode() async throws {
        var snapshot = ThermalSnapshot.fixture
        snapshot.fans.append(Fan(
            id: "fan-right", name: "Right fan", minimumRPM: 1_500, maximumRPM: 5_775,
            currentRPM: 1_880, targetRPM: 1_880, mode: .automatic
        ))
        let gateway = TestHardwareGateway(snapshot: snapshot)
        let controller = DashboardController(gateway: gateway, repository: InMemoryPresetRepository())
        await controller.bootstrap()
        await controller.setFixedRPM(4_200, for: "fan-left")
        XCTAssertEqual(controller.personalisedSummary, "Left fan · \(4_200.formatted()) RPM\nRight fan · System")

        await controller.updateCurve(.balanced, for: "fan-right")
        let system = try XCTUnwrap(controller.presets.first { $0.kind == .system })
        await controller.applyPreset(system.id)
        XCTAssertEqual(controller.personalisedSummary, "Left fan · \(4_200.formatted()) RPM\nRight fan · Curve")
        await controller.applyPersonalised()

        XCTAssertEqual(gateway.snapshot.fans.map(\.mode), [.fixed, .curve])
        XCTAssertEqual(gateway.snapshot.fans.first?.targetRPM, 4_200)
        await controller.setMode(.automatic, for: "fan-right")
        XCTAssertEqual(gateway.snapshot.fans.map(\.mode), [.fixed, .automatic])
        XCTAssertEqual(controller.personalisedSummary, "Left fan · \(4_200.formatted()) RPM\nRight fan · System")
        await controller.restoreAutomaticControl()
    }

    func testSavingCustomPresetPersistsCurrentProfiles() async {
        let gateway = TestHardwareGateway()
        let repository = InMemoryPresetRepository()
        let controller = DashboardController(gateway: gateway, repository: repository)
        await controller.bootstrap()

        controller.saveCurrentAsPreset(named: "Rendering")

        XCTAssertEqual(controller.presets.last?.name, "Rendering")
        XCTAssertEqual(repository.load().last?.name, "Rendering")
    }

    func testSavedCurvePreservesItsPositionInTheFanRangeAfterRestart() async throws {
        let suiteName = "io.pelagia.eirlo.tests.curve-range.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let repository = UserDefaultsPresetRepository(defaults: defaults)
        let controller = DashboardController(gateway: TestHardwareGateway(), repository: repository)
        await controller.bootstrap()
        let curve = FanCurve(source: .cpu, points: [FanCurvePoint(temperature: 60, rpm: 4_100)])
        await controller.updateCurve(curve, for: "fan-left")
        let savedID = controller.saveCurrentAsPreset(named: "Rendering")
        XCTAssertEqual(controller.appliedPreset?.id, savedID)
        await controller.restoreAutomaticControl()

        var snapshot = ThermalSnapshot.fixture
        snapshot.fans = [Fan(id: "fan-left", name: "Left fan", minimumRPM: 2_000, maximumRPM: 8_000,
                             currentRPM: 2_100, targetRPM: 2_100, mode: .automatic)]
        let gateway = TestHardwareGateway(snapshot: snapshot)
        let restarted = DashboardController(gateway: gateway, repository: UserDefaultsPresetRepository(defaults: defaults))
        await restarted.bootstrap()

        XCTAssertEqual(restarted.appliedPreset?.id, savedID)
        XCTAssertEqual(gateway.commands.last?.targetRPM, 5_000)
        XCTAssertEqual(repository.load().last?.profiles.first?.curve.referenceRPMRange, 1_700...6_500)
        await restarted.restoreAutomaticControl()
    }

    func testSavingCurveDraftUpdatesExistingPresetWithoutChangingFanControl() async throws {
        let gateway = TestHardwareGateway()
        let repository = InMemoryPresetRepository()
        let controller = DashboardController(gateway: gateway, repository: repository)
        await controller.bootstrap()
        let selection = repository.loadControlSelection()
        let commands = gateway.commands
        let fan = try XCTUnwrap(gateway.snapshot.fans.first)
        let validator = FanCurveValidator()

        XCTAssertTrue(controller.saveCurvePreset(named: "Rendering", curves: [fan.id: .balanced], replacing: nil))
        let saved = try XCTUnwrap(repository.load().last)
        XCTAssertEqual(saved.profiles.first?.mode, .curve)
        XCTAssertEqual(saved.profiles.first?.curve.referenceRPMRange, fan.rpmRange)
        XCTAssertEqual(saved.profiles.first?.curve.resolved(in: fan.rpmRange), validator.normalized(.balanced, for: fan))

        XCTAssertTrue(controller.saveCurvePreset(named: "Rendering", curves: [fan.id: .performance], replacing: saved.id))
        let matches = repository.load().filter { $0.name == "Rendering" }
        XCTAssertEqual(matches.map(\.id), [saved.id])
        XCTAssertEqual(matches.first?.profiles.first?.curve.referenceRPMRange, fan.rpmRange)
        XCTAssertEqual(matches.first?.profiles.first?.curve.resolved(in: fan.rpmRange), validator.normalized(.performance, for: fan))
        XCTAssertEqual(repository.loadControlSelection(), selection)
        XCTAssertEqual(gateway.commands, commands)
    }

    func testRestoreAutomaticDelegatesToHardwareBoundary() async {
        let gateway = TestHardwareGateway()
        let controller = DashboardController(gateway: gateway, repository: InMemoryPresetRepository())

        await controller.restoreAutomaticControl()

        XCTAssertTrue(gateway.didRestoreAutomatic)
    }

    func testBalancedPresetCreatesExplainableSmartDecision() async throws {
        let gateway = TestHardwareGateway()
        let controller = DashboardController(gateway: gateway, repository: InMemoryPresetRepository())
        await controller.bootstrap()
        let balanced = try XCTUnwrap(controller.presets.first(where: { $0.name == "Balanced" }))

        await controller.applyPreset(balanced.id)

        XCTAssertEqual(gateway.commands.last?.mode, .curve)
        XCTAssertEqual(controller.primaryDecision?.controllingSource, "CPU")
        XCTAssertNotNil(controller.primaryDecision?.targetRPM)
    }

    func testStaleSnapshotUsesSystemUntilFreshDataReappliesSelectedCurve() async throws {
        var stale = ThermalSnapshot.fixture
        stale.capturedAt = Date().addingTimeInterval(-10)
        let gateway = TestHardwareGateway(snapshot: stale)
        let controller = DashboardController(gateway: gateway, repository: InMemoryPresetRepository())
        await controller.bootstrap()
        let balanced = try XCTUnwrap(controller.presets.first(where: { $0.name == "Balanced" }))

        await controller.applyPreset(balanced.id)

        XCTAssertEqual(gateway.commands.last?.mode, .automatic)
        XCTAssertNil(controller.primaryDecision)
        XCTAssertEqual(controller.selectedPreset?.name, "Balanced")
        XCTAssertEqual(controller.issue, .temperatureControlDegraded)
        XCTAssertNil(controller.criticalWarningMessage)

        let commandCount = gateway.commands.count
        gateway.snapshot.capturedAt = .now
        await controller.refresh()
        XCTAssertGreaterThan(gateway.commands.count, commandCount)
        XCTAssertEqual(gateway.commands.last?.mode, .curve)
        XCTAssertNil(controller.issue)
        await controller.restoreAutomaticControl()
    }

    func testFixedModeIsRecheckedAndEmergencyHeatWins() async {
        let gateway = TestHardwareGateway()
        let controller = DashboardController(gateway: gateway, repository: InMemoryPresetRepository())
        await controller.bootstrap()
        await controller.setFixedRPM(2_000, for: "fan-left")

        gateway.snapshot.sensors[1].temperature = 96
        gateway.snapshot.capturedAt = .now
        await controller.refresh()

        XCTAssertEqual(gateway.commands.last?.mode, .fixed)
        XCTAssertEqual(gateway.commands.last?.targetRPM, gateway.snapshot.fans[0].maximumRPM)

        gateway.snapshot.sensors[1].temperature = 93
        gateway.snapshot.capturedAt = .now
        await controller.refresh()
        XCTAssertEqual(
            gateway.commands.last?.targetRPM,
            gateway.snapshot.fans[0].maximumRPM,
            "Emergency cooling must remain latched near the threshold"
        )

        gateway.snapshot.sensors[0].temperature = 89
        gateway.snapshot.sensors[1].temperature = 89
        gateway.snapshot.capturedAt = .now
        await controller.refresh()
        XCTAssertEqual(gateway.commands.last?.targetRPM, 2_000)
    }
}
