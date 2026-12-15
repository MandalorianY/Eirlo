import XCTest
@testable import Eirlo

@MainActor
final class ControllerFailureTests: XCTestCase {
    func testProfileRequestPresentsSelectionAndTargetSynchronouslyBeforeHardware() async throws {
        let gateway = TestHardwareGateway()
        gateway.refreshCapturedAtOnRead = true
        let controller = DashboardController(gateway: gateway, repository: InMemoryPresetRepository())
        await controller.bootstrap()
        gateway.commands.removeAll()
        gateway.setFanDelay = .milliseconds(300)
        let maxCooling = try XCTUnwrap(controller.presets.first { $0.name == "Max Cooling" })
        let measuredRPM = controller.telemetry.fans.first?.currentRPM

        let request = controller.requestPreset(maxCooling.id)

        // These assertions run in the click's actor turn, before any async work can start.
        XCTAssertEqual(controller.selectedPresetID, maxCooling.id)
        XCTAssertEqual(controller.appliedPreset?.kind, .system)
        XCTAssertEqual(controller.requestedFanSetting(for: "fan-left")?.targetRPM, 6_500)
        XCTAssertTrue(controller.isApplyingProfile)
        XCTAssertTrue(gateway.commands.isEmpty)
        XCTAssertEqual(controller.telemetry.fans.first?.currentRPM, measuredRPM)

        await request?.value
        XCTAssertFalse(controller.isApplyingProfile)
        XCTAssertEqual(controller.appliedPreset?.id, maxCooling.id)
        XCTAssertEqual(controller.telemetry.fans.first?.targetRPM, 6_500)
        XCTAssertEqual(controller.telemetry.fans.first?.currentRPM, measuredRPM)
        await controller.restoreAutomaticControl()
    }

    func testQueuedProfileIsVisibleWhileOlderHardwareCommandIsStillRunning() async throws {
        let gateway = TestHardwareGateway()
        gateway.refreshCapturedAtOnRead = true
        let controller = DashboardController(gateway: gateway, repository: InMemoryPresetRepository())
        await controller.bootstrap()
        gateway.setFanDelay = .milliseconds(400)
        let attemptsBeforeRequest = gateway.setFanAttemptCount
        let first = controller.requestFixedRPM(3_000, for: "fan-left")
        guard await fanWriteStarted(gateway, after: attemptsBeforeRequest) else {
            return XCTFail("The first fan write never started")
        }
        let maxCooling = try XCTUnwrap(controller.presets.first { $0.name == "Max Cooling" })

        let request = controller.requestPreset(maxCooling.id)

        XCTAssertEqual(controller.selectedPresetID, maxCooling.id)
        XCTAssertEqual(controller.requestedFanSetting(for: "fan-left")?.targetRPM, 6_500)
        await first?.value
        XCTAssertEqual(controller.selectedPresetID, maxCooling.id, "Older completion must not replace the latest click")
        await request?.value
        XCTAssertFalse(controller.isApplyingProfile)
        XCTAssertEqual(gateway.commands.last?.targetRPM, 6_500)
        await controller.restoreAutomaticControl()
    }

    func testFailedProfileRequestStopsProgressWithoutFakingMeasuredOrAppliedRPM() async throws {
        let gateway = TestHardwareGateway()
        gateway.refreshCapturedAtOnRead = true
        let controller = DashboardController(gateway: gateway, repository: InMemoryPresetRepository())
        await controller.bootstrap()
        let before = controller.telemetry.fans
        gateway.setError = HardwareGatewayError.privilegedHelperRequired
        let maxCooling = try XCTUnwrap(controller.presets.first { $0.name == "Max Cooling" })

        await controller.applyPresetAndRefresh(maxCooling.id)

        XCTAssertFalse(controller.isApplyingProfile)
        XCTAssertNil(controller.requestedFanSetting(for: "fan-left"))
        XCTAssertEqual(controller.telemetry.fans, before)
        XCTAssertEqual(controller.issue, .privilegedHelperRequired)
        XCTAssertEqual(controller.appliedPreset?.kind, .system)
        await controller.restoreAutomaticControl()
    }

    func testBackgroundServiceIsInstalledThroughController() async {
        let gateway = TestHardwareGateway()
        let controller = DashboardController(gateway: gateway, repository: InMemoryPresetRepository())

        await controller.installBackgroundService()

        XCTAssertEqual(gateway.backgroundServiceInstallCount, 1)
    }

    func testReadFailureKeepsDesiredControlAndRecoversAutomatically() async throws {
        let gateway = TestHardwareGateway()
        let repository = InMemoryPresetRepository(presets: Preset.defaults(for: gateway.snapshot.fans))
        let controller = DashboardController(gateway: gateway, repository: repository)
        await controller.bootstrap()
        let performance = try XCTUnwrap(controller.presets.first { $0.name == "Performance" })
        await controller.applyPreset(performance.id)
        let appliedCommand = try XCTUnwrap(gateway.commands.last)
        let restoreCount = gateway.restoreCount
        gateway.readError = HardwareGatewayError.sensorUnavailable

        await controller.refresh()

        XCTAssertEqual(gateway.commands.last, appliedCommand)
        XCTAssertEqual(gateway.restoreCount, restoreCount)
        XCTAssertTrue(controller.isMonitoring)
        XCTAssertEqual(controller.selectedPreset?.name, "Performance")
        XCTAssertEqual(controller.issue, .temperatureControlDegraded)

        gateway.readError = nil
        gateway.snapshot.capturedAt = .now
        await controller.refresh()

        XCTAssertEqual(gateway.commands.last?.mode, .curve)
        XCTAssertNil(controller.issue)
        await controller.restoreAutomaticControl()
    }

    func testSlowTemperatureReadKeepsSendingTheAppliedTarget() async {
        let gateway = TestHardwareGateway()
        let controller = DashboardController(gateway: gateway, repository: InMemoryPresetRepository())
        await controller.bootstrap()
        await controller.setFixedRPM(4_600, for: "fan-left")
        controller.stopMonitoring()
        gateway.temperatureReadDelay = .seconds(10)
        let commandCount = gateway.commands.count
        let restoreCount = gateway.restoreCount

        await controller.refresh()

        XCTAssertEqual(gateway.commands.count, commandCount + 1)
        XCTAssertEqual(gateway.commands.last?.targetRPM, 4_600)
        XCTAssertEqual(gateway.restoreCount, restoreCount)
        XCTAssertEqual(controller.issue, .temperatureControlDegraded)
        await controller.restoreAutomaticControl()
    }

    func testSlowFanTelemetryDoesNotAgeOutTheNextTemperatureSample() async {
        let gateway = TestHardwareGateway()
        gateway.refreshCapturedAtOnRead = true
        let controller = DashboardController(
            gateway: gateway, repository: InMemoryPresetRepository(),
            safetyPolicy: FanSafetyPolicy(maximumSnapshotAge: 0.1)
        )
        await controller.bootstrap()
        await controller.setFixedRPM(3_200, for: "fan-left")
        controller.stopMonitoring()
        gateway.fanTelemetryReadDelay = .milliseconds(200)
        gateway.snapshot.sensors[0].temperature = 97

        await controller.refresh()

        XCTAssertEqual(gateway.commands.last?.targetRPM, gateway.snapshot.fans[0].maximumRPM)
        XCTAssertNil(controller.issue)
        await controller.restoreAutomaticControl()
    }

    func testFanTelemetryFailureStillPublishesTemperatures() async {
        let gateway = TestHardwareGateway()
        gateway.fanReadError = HardwareGatewayError.fanTelemetryUnavailable
        let controller = DashboardController(
            gateway: gateway,
            repository: InMemoryPresetRepository()
        )

        await controller.refresh()

        XCTAssertFalse(controller.snapshot.sensors.isEmpty)
        XCTAssertTrue(controller.snapshot.fans.isEmpty)
        XCTAssertEqual(controller.issue, .fanTelemetryUnavailable)
        XCTAssertFalse(gateway.didRestoreAutomatic)
    }

    func testFanTelemetryFailureRetainsLastKnownFansAndReportsDegradation() async {
        let gateway = TestHardwareGateway()
        let controller = DashboardController(
            gateway: gateway,
            repository: InMemoryPresetRepository()
        )
        await controller.bootstrap()
        gateway.snapshot.sensors[0].temperature = 73
        gateway.snapshot.capturedAt = .now
        gateway.fanReadError = HardwareGatewayError.fanTelemetryUnavailable

        await controller.refresh()

        XCTAssertEqual(controller.snapshot.sensors[0].temperature, 73)
        XCTAssertFalse(controller.snapshot.fans.isEmpty)
        XCTAssertEqual(controller.issue, .fanTelemetryUnavailable)
        XCTAssertFalse(gateway.didRestoreAutomatic)
    }

    func testWriteFailureRequiringSetupDoesNotShowCriticalWarning() async {
        let gateway = TestHardwareGateway()
        let controller = DashboardController(gateway: gateway, repository: InMemoryPresetRepository())
        await controller.bootstrap()
        gateway.setError = HardwareGatewayError.privilegedHelperRequired

        await controller.setFixedRPM(4_000, for: "fan-left")

        XCTAssertEqual(controller.issue, .privilegedHelperRequired)
        XCTAssertNil(controller.criticalWarningMessage)
    }

    func testUnavailableHelperPausesCommandsWithoutRetryingOrRestoringThroughDeadXPC() async {
        let gateway = TestHardwareGateway()
        let controller = DashboardController(
            gateway: gateway,
            repository: InMemoryPresetRepository()
        )
        await controller.bootstrap()
        gateway.setError = HardwareGatewayError.fanControlHelperUnavailable
        gateway.controlAccess = .unavailable

        await controller.setFixedRPM(4_000, for: "fan-left")

        XCTAssertFalse(gateway.didRestoreAutomatic)
        XCTAssertEqual(controller.controlAccess, .unavailable)
        XCTAssertEqual(controller.issue, .fanControlHelperUnavailable)
        XCTAssertNil(controller.criticalWarningMessage)

        let failedAttemptCount = gateway.setFanAttemptCount
        gateway.snapshot.capturedAt = .now
        await controller.refresh()

        XCTAssertEqual(gateway.setFanAttemptCount, failedAttemptCount)
    }

    func testFanControlTimeoutKeepsDesiredControlAndRecoversAutomatically() async {
        let gateway = TestHardwareGateway()
        let controller = DashboardController(
            gateway: gateway,
            repository: InMemoryPresetRepository(),
            controlRetryDelay: .milliseconds(20)
        )
        await controller.bootstrap()
        gateway.setError = HardwareGatewayError.fanControlTimedOut

        await controller.setFixedRPM(4_000, for: "fan-left")

        XCTAssertTrue(gateway.didRestoreAutomatic)
        XCTAssertNil(controller.selectedPreset)
        XCTAssertEqual(controller.mode(for: "fan-left"), .fixed)
        XCTAssertTrue(controller.isMonitoring)
        XCTAssertEqual(controller.issue, .fanControlTimedOutRestoredSystem)
        XCTAssertNil(controller.criticalWarningMessage)

        let failedAttemptCount = gateway.setFanAttemptCount
        for _ in 0..<3 {
            gateway.snapshot.capturedAt = .now
            await controller.refresh()
        }
        XCTAssertEqual(gateway.setFanAttemptCount, failedAttemptCount)

        gateway.setError = nil
        gateway.snapshot.capturedAt = .now
        try? await Task.sleep(for: .milliseconds(25))
        await controller.refresh()

        XCTAssertEqual(
            gateway.commands.last,
            .init(fanID: "fan-left", mode: .fixed, targetRPM: 4_000)
        )
        XCTAssertNil(controller.issue)
        await controller.restoreAutomaticControl()
    }

    func testManualWriteFailureStopsPresetAndRefreshBeforeNextFan() async throws {
        for failsDuringRefresh in [false, true] {
            var snapshot = ThermalSnapshot.fixture
            snapshot.fans.append(Fan(
                id: "fan-right", name: "Right fan", minimumRPM: 2_000, maximumRPM: 5_400,
                currentRPM: 2_100, targetRPM: 2_100, mode: .automatic
            ))
            let gateway = TestHardwareGateway(snapshot: snapshot)
            gateway.refreshCapturedAtOnRead = true
            let controller = DashboardController(gateway: gateway, repository: InMemoryPresetRepository())
            await controller.bootstrap()
            let maxCooling = try XCTUnwrap(controller.presets.first { $0.kind == .maximum })

            if failsDuringRefresh {
                await controller.applyPreset(maxCooling.id)
                XCTAssertEqual(gateway.snapshot.fans.map(\.targetRPM), [6_500, 5_400])
            }
            let attemptsBeforeFailure = gateway.setFanAttemptCount
            gateway.setError = HardwareGatewayError.fanControlTimedOut
            gateway.setErrorFanID = "fan-left"

            if failsDuringRefresh {
                await controller.refresh()
            } else {
                await controller.applyPresetAndRefresh(maxCooling.id)
            }

            XCTAssertEqual(gateway.setFanAttemptCount - attemptsBeforeFailure, 1)
            XCTAssertTrue(gateway.didRestoreAutomatic)
            XCTAssertEqual(gateway.snapshot.fans.map(\.mode), [.automatic, .automatic])
            XCTAssertEqual(controller.issue, .fanControlTimedOutRestoredSystem)
            await controller.restoreAutomaticControl()
        }
    }

    func testRepeatedPresetApplicationDoesNotQueueStaleSystemReset() async throws {
        let gateway = TestHardwareGateway()
        gateway.refreshCapturedAtOnRead = true
        let controller = DashboardController(
            gateway: gateway,
            repository: InMemoryPresetRepository(),
            safetyPolicy: FanSafetyPolicy(maximumSnapshotAge: 0.04)
        )
        await controller.bootstrap()
        let performance = try XCTUnwrap(controller.presets.first { $0.name == "Performance" })
        gateway.snapshot.capturedAt = .now
        await controller.refresh()
        gateway.commands.removeAll()
        gateway.setFanDelay = .milliseconds(80)
        let readCountBeforeBurst = gateway.readCount

        let firstApplication = Task {
            await controller.applyPreset(performance.id)
        }
        try await Task.sleep(for: .milliseconds(50))
        let repeatedApplications = (0..<8).map { _ in
            Task {
                await controller.applyPreset(performance.id)
            }
        }
        await firstApplication.value
        for application in repeatedApplications {
            await application.value
        }

        XCTAssertEqual(gateway.commands.filter { $0.mode == .curve }.count, 1)
        XCTAssertFalse(gateway.commands.contains { $0.mode == .automatic })
        XCTAssertLessThanOrEqual(gateway.readCount, readCountBeforeBurst + 1)
        XCTAssertEqual(controller.selectedPreset?.name, "Performance")
        await controller.restoreAutomaticControl()
    }

    func testRapidSliderChangesCoalesceIndependentlyPerFan() async {
        var snapshot = ThermalSnapshot.fixture
        snapshot.fans.append(Fan(
            id: "fan-right", name: "Right fan", minimumRPM: 1_700, maximumRPM: 6_500,
            currentRPM: 2_100, targetRPM: 2_100, mode: .automatic
        ))
        let gateway = TestHardwareGateway(snapshot: snapshot)
        let controller = DashboardController(gateway: gateway, repository: InMemoryPresetRepository())
        await controller.bootstrap()

        let replaced = controller.requestFixedRPM(3_500, for: "fan-left")
        let right = controller.requestFixedRPM(4_000, for: "fan-right")
        let left = controller.requestFixedRPM(4_500, for: "fan-left")

        XCTAssertEqual(controller.requestedFanSetting(for: "fan-left")?.targetRPM, 4_500)
        XCTAssertEqual(controller.requestedFanSetting(for: "fan-right")?.targetRPM, 4_000)
        await replaced?.value
        await right?.value
        await left?.value

        XCTAssertFalse(controller.isApplyingProfile)
        XCTAssertFalse(gateway.commands.contains { $0.targetRPM == 3_500 })
        XCTAssertEqual(controller.telemetry.fans.map(\.targetRPM), [4_500, 4_000])
        await controller.restoreAutomaticControl()
    }

    func testQueuedSliderChangeIsDiscardedWhenMacSleeps() async {
        let gateway = TestHardwareGateway()
        let controller = DashboardController(gateway: gateway, repository: InMemoryPresetRepository())
        await controller.bootstrap()
        gateway.setFanDelay = .milliseconds(100)
        let attemptsBeforeRequest = gateway.setFanAttemptCount

        let first = controller.requestFixedRPM(3_000, for: "fan-left")
        guard await fanWriteStarted(gateway, after: attemptsBeforeRequest) else {
            return XCTFail("The first fan write never started")
        }
        let queued = controller.requestFixedRPM(4_500, for: "fan-left")
        await controller.prepareForSleep()
        await first?.value
        await queued?.value

        XCTAssertFalse(gateway.commands.contains { $0.targetRPM == 4_500 })
    }

    func testRapidProfilesKeepLastSelectionWithoutSwitchingThroughSystem() async throws {
        let gateway = TestHardwareGateway()
        gateway.refreshCapturedAtOnRead = true
        let controller = DashboardController(gateway: gateway, repository: InMemoryPresetRepository())
        await controller.bootstrap()
        gateway.commands.removeAll()
        gateway.setFanDelay = .milliseconds(500)
        let system = try XCTUnwrap(controller.presets.first { $0.kind == .system })
        let maxCooling = try XCTUnwrap(controller.presets.first { $0.name == "Max Cooling" })
        let attemptsBeforeRequest = gateway.setFanAttemptCount
        let first = controller.requestFixedRPM(3_000, for: "fan-left")
        guard await fanWriteStarted(gateway, after: attemptsBeforeRequest) else {
            return XCTFail("The first fan write never started")
        }

        let intermediate = controller.requestPreset(system.id)
        let last = controller.requestPreset(maxCooling.id)
        await first?.value
        await intermediate?.value
        await last?.value

        XCTAssertEqual(controller.selectedPresetID, maxCooling.id)
        XCTAssertEqual(gateway.commands.last?.targetRPM, 6_500)
        XCTAssertFalse(gateway.commands.contains { $0.mode == .automatic })
        let commandCount = gateway.commands.count
        await controller.applyPresetAndRefresh(maxCooling.id)
        XCTAssertEqual(gateway.commands.count, commandCount, "Reselecting a profile must not rewrite hardware")
        await controller.restoreAutomaticControl()
    }

    private func fanWriteStarted(_ gateway: TestHardwareGateway, after attemptCount: Int) async -> Bool {
        let deadline = ContinuousClock.now + .seconds(2)
        while gateway.setFanAttemptCount == attemptCount, ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(10))
        }
        return gateway.setFanAttemptCount > attemptCount
    }

    func testHelperFailureCodeMapsTimeoutAcrossXPCBoundary() {
        let message = EirloFanHelperFailureCode.message(
            for: .manualModeTimedOut,
            detail: "Operation timed out"
        )

        guard case .manualModeTimedOut = FanControlClientError(message: message) else {
            return XCTFail("Expected the stable helper code to map to a timeout")
        }
        XCTAssertEqual(
            FanControlClientError.requestTimedOut.localizedDescription,
            "Eirlo’s fan control helper didn’t respond within the safety time limit."
        )
    }

    func testAccessRequestReportsFailureAndRefreshesAfterSuccess() async {
        let gateway = TestHardwareGateway()
        let controller = DashboardController(gateway: gateway, repository: InMemoryPresetRepository())
        gateway.accessError = HardwareGatewayError.helperApprovalRequired

        await controller.requestControlAccess()
        XCTAssertEqual(gateway.accessRequestCount, 1)
        XCTAssertEqual(controller.issue, .helperApprovalRequired)
        XCTAssertNil(controller.criticalWarningMessage)

        gateway.accessError = nil
        await controller.requestControlAccess()
        XCTAssertEqual(gateway.accessRequestCount, 2)
        XCTAssertFalse(controller.isMonitoring)
        XCTAssertFalse(controller.snapshot.fans.isEmpty)
        XCTAssertNil(controller.issue)
    }

    func testControlAccessPublishesBoundaryChangesExplicitly() async {
        let gateway = TestHardwareGateway()
        gateway.controlAccess = .notRegistered
        let controller = DashboardController(gateway: gateway, repository: InMemoryPresetRepository())

        XCTAssertEqual(controller.controlAccess, .notRegistered)

        gateway.controlAccess = .enabled
        await controller.requestControlAccess()

        XCTAssertEqual(controller.controlAccess, .enabled)
    }

    func testUnknownSelectionsNeverReachHardwareBoundary() async {
        let gateway = TestHardwareGateway()
        let controller = DashboardController(gateway: gateway, repository: InMemoryPresetRepository())
        await controller.bootstrap()
        let commandCount = gateway.commands.count

        await controller.applyPreset(UUID())
        await controller.setMode(.fixed, for: "missing")
        await controller.setFixedRPM(4_000, for: "missing")
        await controller.updateCurve(.balanced, for: "missing")

        XCTAssertEqual(gateway.commands.count, commandCount)
    }

    func testCustomPresetCanBeDeletedButBuiltInCannot() async throws {
        let gateway = TestHardwareGateway()
        let controller = DashboardController(gateway: gateway, repository: InMemoryPresetRepository())
        await controller.bootstrap()
        let builtIn = try XCTUnwrap(controller.presets.first)
        controller.deletePreset(builtIn)
        XCTAssertEqual(controller.presets.count, 4)

        controller.saveCurrentAsPreset(named: "Test")
        let custom = try XCTUnwrap(controller.presets.last)
        controller.deletePreset(custom)
        XCTAssertEqual(controller.presets.count, 4)
    }
}
