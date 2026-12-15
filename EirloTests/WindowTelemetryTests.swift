import AppKit
import XCTest
@testable import Eirlo

@MainActor
final class WindowTelemetryTests: XCTestCase {
    func testOcclusionAndMinimizationSuspendDemandAndRestoreItWhenVisible() async throws {
        let controller = DashboardController(gateway: TestHardwareGateway(), repository: InMemoryPresetRepository())
        await controller.bootstrap()
        let window = VisibilityTestWindow()
        let view = TelemetryMonitoring.VisibilityView(controller: controller, id: "window", demand: .temperatures([.gpu]))
        window.contentView = view
        defer { view.stopMonitoring() }
        try await Task.sleep(for: .milliseconds(20))
        XCTAssertTrue(controller.isMonitoring)
        XCTAssertEqual(controller.temperatureReadScope(forceFull: false),
                       .targeted(categories: [.gpu], sensorIDs: []))

        window.testOcclusionState = []
        NotificationCenter.default.post(name: NSWindow.didChangeOcclusionStateNotification, object: window)
        try await Task.sleep(for: .milliseconds(20))
        XCTAssertFalse(controller.isMonitoring)

        window.testOcclusionState = .visible
        window.testIsMiniaturized = true
        NotificationCenter.default.post(name: NSWindow.didMiniaturizeNotification, object: window)
        try await Task.sleep(for: .milliseconds(20))
        XCTAssertFalse(controller.isMonitoring)

        window.testIsMiniaturized = false
        NotificationCenter.default.post(name: NSWindow.didDeminiaturizeNotification, object: window)
        try await Task.sleep(for: .milliseconds(20))
        XCTAssertTrue(controller.isMonitoring)
        XCTAssertEqual(controller.temperatureReadScope(forceFull: false),
                       .targeted(categories: [.gpu], sensorIDs: []))
    }

    func testClosingWindowCancelsQueuedVisibilityUpdates() async throws {
        let controller = DashboardController(gateway: TestHardwareGateway(), repository: InMemoryPresetRepository())
        await controller.bootstrap()
        let window = VisibilityTestWindow()
        let view = TelemetryMonitoring.VisibilityView(controller: controller, id: "window", demand: .full)
        window.contentView = view
        view.scheduleVisibilityUpdate()
        NotificationCenter.default.post(name: NSWindow.willCloseNotification, object: window)
        try await Task.sleep(for: .milliseconds(20))

        XCTAssertFalse(controller.isInterfaceVisible)
        XCTAssertFalse(controller.isMonitoring)
    }
}

@MainActor
private final class VisibilityTestWindow: NSWindow {
    var testOcclusionState: NSWindow.OcclusionState = .visible
    var testIsMiniaturized = false
    override var occlusionState: NSWindow.OcclusionState { testOcclusionState }
    override var isVisible: Bool { true }
    override var isMiniaturized: Bool { testIsMiniaturized }
}
