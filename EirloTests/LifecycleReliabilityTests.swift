import Observation
import Synchronization
import XCTest
@testable import Eirlo

@MainActor
final class LifecycleReliabilityTests: XCTestCase {
    func testModeChangesNotifyTheInterfaceWithoutAnotherTelemetryRead() async {
        let gateway = TestHardwareGateway()
        let controller = DashboardController(gateway: gateway, repository: InMemoryPresetRepository())
        await controller.bootstrap()
        let changed = Mutex(false)
        withObservationTracking {
            _ = controller.mode(for: "fan-left")
        } onChange: {
            changed.withLock { $0 = true }
        }

        await controller.setFixedRPM(4_200, for: "fan-left")

        XCTAssertTrue(changed.withLock { $0 })
        await controller.prepareForTermination()
    }

    func testConcurrentBootstrapAppliesSavedPresetOnce() async throws {
        let gateway = TestHardwareGateway()
        let presets = Preset.defaults(for: gateway.snapshot.fans)
        let balanced = try XCTUnwrap(presets.first { $0.kind == .balanced })
        let controller = DashboardController(
            gateway: gateway,
            repository: InMemoryPresetRepository(presets: presets, selectedPresetID: balanced.id)
        )
        gateway.setFanDelay = .milliseconds(80)
        let first = Task { await controller.bootstrap() }
        await waitUntil { gateway.setFanAttemptCount > 0 }
        let second = Task { await controller.bootstrap() }
        await first.value
        await second.value
        controller.stopMonitoring()

        XCTAssertEqual(gateway.setFanAttemptCount, 1)
        XCTAssertEqual(controller.selectedPresetID, balanced.id)
        await controller.restoreAutomaticControl()
    }

    func testMonitoringLoadsSelectionEvenAfterAnEarlierRefresh() async throws {
        let gateway = TestHardwareGateway()
        let presets = Preset.defaults(for: gateway.snapshot.fans)
        let balanced = try XCTUnwrap(presets.first { $0.kind == .balanced })
        let controller = DashboardController(
            gateway: gateway,
            repository: InMemoryPresetRepository(presets: presets, selectedPresetID: balanced.id)
        )
        await controller.refresh()
        controller.interfaceDidAppear("test")
        await waitUntil { controller.selectedPresetID == balanced.id }

        XCTAssertEqual(controller.selectedPresetID, balanced.id)
        XCTAssertEqual(gateway.commands.last?.mode, .curve)
        controller.interfaceDidDisappear("test")
        await controller.restoreAutomaticControl()
    }

    func testLaunchPublishesTelemetryBeforeVerifyingAndRefreshesStaleReadingsBeforeControl() async throws {
        let gateway = TestHardwareGateway()
        gateway.snapshot.capturedAt = .now.addingTimeInterval(-10)
        let presets = Preset.defaults(for: gateway.snapshot.fans)
        let balanced = try XCTUnwrap(presets.first { $0.kind == .balanced })
        let controller = DashboardController(
            gateway: gateway,
            repository: InMemoryPresetRepository(presets: presets, selectedPresetID: balanced.id)
        )

        await controller.bootstrap {
            XCTAssertFalse(controller.telemetry.sensors.isEmpty)
            XCTAssertTrue(controller.isPreparingFanControl)
            XCTAssertTrue(gateway.commands.isEmpty)
            gateway.refreshCapturedAtOnRead = true
        }
        controller.stopMonitoring()

        XCTAssertFalse(controller.isPreparingFanControl)
        XCTAssertGreaterThanOrEqual(gateway.readCount, 2)
        XCTAssertEqual(gateway.commands.first?.mode, .curve)
        await controller.prepareForTermination()
    }

    func testSleepFinishesInFlightWriteBeforeRestoringSystemControl() async {
        let gateway = TestHardwareGateway()
        let controller = DashboardController(gateway: gateway, repository: InMemoryPresetRepository())
        await controller.bootstrap()
        gateway.setFanDelay = .milliseconds(80)
        let attempts = gateway.setFanAttemptCount
        let request = controller.requestFixedRPM(4_200, for: "fan-left")
        await waitUntil { gateway.setFanAttemptCount > attempts }
        await controller.prepareForSleep()
        await request?.value

        XCTAssertEqual(gateway.snapshot.fans.first?.mode, .automatic)
        XCTAssertFalse(controller.isMonitoring)
    }

    func testSlowStartupHandoffKeepsOnlyTheLatestUserRequest() async throws {
        let gateway = TestHardwareGateway()
        gateway.setFanDelay = .milliseconds(550)
        let presets = Preset.defaults(for: gateway.snapshot.fans)
        let balanced = try XCTUnwrap(presets.first { $0.kind == .balanced })
        let controller = DashboardController(
            gateway: gateway,
            repository: InMemoryPresetRepository(presets: presets, selectedPresetID: balanced.id)
        )
        let launch = Task { await controller.bootstrap(prepareInitialControl: {}) }
        await waitUntil { gateway.setFanAttemptCount > 0 }

        XCTAssertFalse(controller.isPreparingFanControl)
        XCTAssertTrue(controller.isRestoringFanControl)
        XCTAssertEqual(controller.appliedPreset?.kind, .system)
        let superseded = controller.requestFixedRPM(4_200, for: "fan-left")
        try await Task.sleep(for: .milliseconds(220))
        let latest = controller.requestFixedRPM(4_500, for: "fan-left")
        XCTAssertEqual(gateway.setFanAttemptCount, 1, "User requests must wait for the in-flight startup write")
        gateway.setFanDelay = nil
        await launch.value
        await superseded?.value
        await latest?.value

        XCTAssertFalse(controller.isRestoringFanControl)
        XCTAssertFalse(gateway.commands.contains { $0.targetRPM == 4_200 })
        XCTAssertEqual(gateway.commands.last?.targetRPM, 4_500)
        await controller.prepareForTermination()
    }

    func testPersonalisedSettingsSurviveRestartWhilePresetIsSelected() async throws {
        let suiteName = "io.pelagia.eirlo.tests.restart.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let gateway = TestHardwareGateway()
        let controller = DashboardController(
            gateway: gateway, repository: UserDefaultsPresetRepository(defaults: defaults)
        )
        await controller.bootstrap()
        await controller.setFixedRPM(4_200, for: "fan-left")
        let balanced = try XCTUnwrap(controller.presets.first { $0.kind == .balanced })
        await controller.applyPreset(balanced.id)
        await controller.restoreAutomaticControl()

        let restarted = DashboardController(
            gateway: gateway, repository: UserDefaultsPresetRepository(defaults: defaults)
        )
        await restarted.bootstrap()
        XCTAssertEqual(restarted.selectedPresetID, balanced.id)
        XCTAssertEqual(restarted.personalisedProfiles.first?.fixedRPM, 4_200)
        await restarted.applyPersonalised()
        XCTAssertEqual(gateway.snapshot.fans.first?.mode, .fixed)
        XCTAssertEqual(gateway.snapshot.fans.first?.targetRPM, 4_200)
        await restarted.restoreAutomaticControl()
    }

    func testQuitDrainsWritesDiscardsQueuedChangesAndPreservesRestartSelection() async {
        let gateway = TestHardwareGateway()
        let repository = InMemoryPresetRepository()
        let controller = DashboardController(gateway: gateway, repository: repository)
        await controller.bootstrap()
        gateway.setFanDelay = .milliseconds(80)
        let attempts = gateway.setFanAttemptCount
        let first = controller.requestFixedRPM(4_200, for: "fan-left")
        await waitUntil { gateway.setFanAttemptCount > attempts }
        let queued = controller.requestFixedRPM(4_500, for: "fan-left")

        await controller.prepareForTermination()
        await first?.value
        await queued?.value
        await controller.resumeAfterWake(thermalCondition: .nominal)
        await controller.setFixedRPM(5_000, for: "fan-left")
        controller.interfaceDidAppear("late-interface")

        XCTAssertFalse(controller.isMonitoring)
        XCTAssertFalse(controller.isApplyingProfile)
        XCTAssertEqual(gateway.snapshot.fans.first?.mode, .automatic)
        XCTAssertFalse(gateway.commands.contains { $0.targetRPM == 4_500 || $0.targetRPM == 5_000 })

        gateway.setFanDelay = nil
        let restarted = DashboardController(gateway: gateway, repository: repository)
        await restarted.bootstrap()
        XCTAssertEqual(gateway.snapshot.fans.first?.mode, .fixed)
        XCTAssertEqual(gateway.snapshot.fans.first?.targetRPM, 4_200)
        await restarted.prepareForTermination()
    }

    func testQuitDuringBootstrapCannotReapplySavedCustomMode() async throws {
        let gateway = TestHardwareGateway()
        let presets = Preset.defaults(for: gateway.snapshot.fans)
        let balanced = try XCTUnwrap(presets.first { $0.kind == .balanced })
        let repository = InMemoryPresetRepository(presets: presets, selectedPresetID: balanced.id)
        let controller = DashboardController(gateway: gateway, repository: repository)
        gateway.temperatureReadDelay = .milliseconds(80)
        let launch = Task { await controller.bootstrap() }
        await waitUntil { gateway.readCount > 0 }

        await controller.prepareForTermination()
        await launch.value

        XCTAssertTrue(gateway.commands.isEmpty)
        XCTAssertEqual(repository.controlSelection, .preset(balanced.id))
        XCTAssertFalse(controller.isMonitoring)
        XCTAssertEqual(gateway.snapshot.fans.first?.mode, .automatic)
    }

    func testWakeWaitsForSleepRestorationBeforeReapplyingCustomMode() async {
        let gateway = TestHardwareGateway()
        let controller = DashboardController(gateway: gateway, repository: InMemoryPresetRepository())
        await controller.bootstrap()
        await controller.setFixedRPM(4_200, for: "fan-left")
        gateway.restoreDelay = .milliseconds(80)
        let restores = gateway.restoreCount
        let sleep = Task { await controller.prepareForSleep() }
        await waitUntil { gateway.restoreCount > restores }
        await controller.resumeAfterWake(thermalCondition: .nominal)
        await sleep.value

        XCTAssertEqual(gateway.snapshot.fans.first?.mode, .fixed)
        XCTAssertEqual(gateway.snapshot.fans.first?.targetRPM, 4_200)
        XCTAssertTrue(controller.isMonitoring)
        await controller.prepareForTermination()
    }

    func testCriticalLaunchRemainsProtectedWhenInitialReadNeedsRetry() async throws {
        let gateway = TestHardwareGateway()
        let presets = Preset.defaults(for: gateway.snapshot.fans)
        let balanced = try XCTUnwrap(presets.first { $0.kind == .balanced })
        let controller = DashboardController(
            gateway: gateway,
            repository: InMemoryPresetRepository(presets: presets, selectedPresetID: balanced.id)
        )
        controller.updateInterval = .milliseconds(10)
        gateway.readError = HardwareGatewayError.sensorUnavailable
        await controller.bootstrap(initialThermalCondition: .critical)
        let failedReads = gateway.readCount
        await waitUntil { gateway.readCount >= failedReads + 2 }
        gateway.readError = nil
        await waitUntil { controller.selectedPresetID == balanced.id }

        XCTAssertFalse(gateway.commands.contains { $0.mode != .automatic })
        XCTAssertEqual(controller.issue, .systemThermalProtectionRestoredSystem)
        await controller.prepareForTermination()
    }

    func testMissingPersonalisedProfilesRestoreSystemOnStartup() async throws {
        let suiteName = "io.pelagia.eirlo.tests.missing-profiles.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let repository = UserDefaultsPresetRepository(defaults: defaults)
        let profile = FanProfile(fanID: "fan-left", mode: .fixed, fixedRPM: 4_200, curve: .balanced)
        repository.saveControlSelection(.personalised([profile]))
        defaults.removeObject(forKey: "eirlo.personalisedProfiles.v1")
        let gateway = TestHardwareGateway()
        let controller = DashboardController(gateway: gateway, repository: repository)
        await controller.bootstrap()
        XCTAssertEqual(controller.selectedPreset?.kind, .system)
        XCTAssertTrue(controller.personalisedProfiles.isEmpty)
        XCTAssertFalse(gateway.commands.contains { $0.mode != .automatic })
        await controller.prepareForTermination()
    }

    private func waitUntil(_ condition: () -> Bool) async {
        let deadline = ContinuousClock.now + .seconds(1)
        while !condition(), ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(5))
        }
        XCTAssertTrue(condition(), "Timed out waiting for the operation to start")
    }
}
