import Foundation
import XCTest
@testable import Eirlo

final class XPCClientIntegrationTests: XCTestCase {
    @MainActor
    func testInstalledLocalHelperStaysUnavailableUntilItResponds() async throws {
        let plist = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try Data().write(to: plist)
        defer { try? FileManager.default.removeItem(at: plist) }
        let fixture = XPCClientFixture { _ in XCTFail("Manual writes require a healthy helper") }
        defer { fixture.stop() }
        fixture.setAllowsPing(false)
        let gateway = SystemHardwareGateway(
            writer: fixture.makeClient(), recoveryJournalURL: nil, localHelperPlistPath: plist.path,
            makeHelperProbe: { fixture.makeClient() }
        )

        do {
            try await gateway.installBackgroundService()
            XCTFail("A rejected health check must fail")
        } catch {
            XCTAssertEqual(error as? HardwareGatewayError, .fanControlHelperUnavailable)
        }
        gateway.refreshControlAccess()
        XCTAssertEqual(gateway.controlAccess, .unavailable)
        do {
            try await gateway.setFan(id: "fan-0", command: .fixed(targetRPM: 3_000))
            XCTFail("An unavailable helper must block manual control")
        } catch {
            XCTAssertEqual(error as? HardwareGatewayError, .fanControlHelperUnavailable)
        }
        let systemConfirmed = await gateway.restoreAutomaticControl()
        XCTAssertTrue(systemConfirmed)
        XCTAssertEqual(fixture.connectionCount, 1, "A failed probe must not trigger fan writes")

        fixture.setAllowsPing(true)
        try await gateway.requestControlAccess()
        XCTAssertEqual(gateway.controlAccess, .enabled)
    }

    @MainActor
    func testLostSystemReplyWithoutPriorTelemetryIsNotConfirmedByAnEmptyFanCache() async throws {
        let fixture = XPCClientFixture(holdsAutomaticReplies: true) { _ in }
        defer { fixture.stop() }
        let client = fixture.makeClient(timeout: 0.1)
        defer { client.disconnect() }
        let gateway = SystemHardwareGateway(writer: client, controlAccess: .enabled, recoveryJournalURL: nil)
        do {
            try await gateway.setFan(id: "fan-0", command: .automatic)
            XCTFail("An unacknowledged System command must fail")
        } catch {}

        let restored = await gateway.restoreAutomaticControl()

        XCTAssertFalse(restored, "An empty telemetry cache cannot confirm a lost System command")
    }

    @MainActor
    func testLostManualReplyCannotBeReportedAsConfirmedSystemControl() async throws {
        let fixture = XPCClientFixture { _ in }
        defer { fixture.stop() }
        let client = fixture.makeClient(timeout: 0.1)
        defer { client.disconnect() }
        let gateway = SystemHardwareGateway(
            writer: client, controlAccess: .enabled, recoveryJournalURL: nil, localHelperPlistPath: nil
        )

        do {
            try await gateway.setFan(id: "fan-0", command: .fixed(targetRPM: 4_200))
            XCTFail("The unacknowledged write must fail")
        } catch {
            guard case HardwareGatewayError.fanControlHelperUnavailable = error else {
                return XCTFail("Unexpected transport failure: \(error)")
            }
        }

        let restored = await gateway.restoreAutomaticControl()
        XCTAssertFalse(restored, "Disconnecting XPC is not proof the fan returned to System")
        fixture.replyToHeldCommands()
        let restoredAfterLateReply = await gateway.restoreAutomaticControl()
        XCTAssertFalse(restoredAfterLateReply, "A late manual acknowledgement cannot confirm System mode")
    }

    @MainActor
    func testAcknowledgedSystemRestoreClearsUncertainty() async throws {
        let dispatched = expectation(description: "Manual request reached the fixture")
        let fixture = XPCClientFixture { _ in dispatched.fulfill() }
        defer { fixture.stop() }
        let client = fixture.makeClient()
        defer { client.disconnect() }
        let gateway = SystemHardwareGateway(writer: client, controlAccess: .enabled, recoveryJournalURL: nil)
        let request = Task {
            try await gateway.setFan(id: "fan-0", command: .fixed(targetRPM: 4_200))
        }
        await fulfillment(of: [dispatched], timeout: 3)
        fixture.replyToHeldCommands()
        try await request.value

        let restored = await gateway.restoreAutomaticControl()

        XCTAssertTrue(restored)
    }

    @MainActor
    func testPendingHelperJournalKeepsHandoffUnconfirmedWithoutLocalWrites() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let journal = FanRecoveryJournal(url: directory.appendingPathComponent("fans.plist"))
        let gateway = SystemHardwareGateway(controlAccess: .unavailable, recoveryJournalURL: journal.url)

        try journal.save([0])
        let pending = await gateway.restoreAutomaticControl()
        XCTAssertFalse(pending)

        try journal.save([])
        let restored = await gateway.restoreAutomaticControl()
        XCTAssertTrue(restored)
    }

    func testCancellationReportsHelperLossToOtherRequestsAndReconnects() async throws {
        let dispatched = expectation(description: "Both requests reached the fake helper")
        dispatched.expectedFulfillmentCount = 2
        let fixture = XPCClientFixture { _ in dispatched.fulfill() }
        defer { fixture.stop() }
        let client = fixture.makeClient()
        defer { client.disconnect() }
        let cancelled = Task { try await client.setFanRPM(0, rpm: 2_000) }
        let other = Task { try await client.setFanRPM(1, rpm: 2_000) }
        await fulfillment(of: [dispatched], timeout: 3)

        cancelled.cancel()
        do {
            try await cancelled.value
            XCTFail("The cancelled request must fail")
        } catch {
            XCTAssertTrue(error is CancellationError)
        }
        do {
            try await other.value
            XCTFail("The other request lost its transport")
        } catch {
            guard case FanControlClientError.helperUnavailable = error else {
                return XCTFail("Helper loss must not be reported as cancellation: \(error)")
            }
        }
        XCTAssertFalse(other.isCancelled)

        // Late replies cannot resume either continuation twice or replay a write.
        fixture.replyToHeldCommands()
        try await client.setFanAutomatic(0)
        XCTAssertEqual(fixture.connectionCount, 2)
        XCTAssertEqual(fixture.commandCount, 2)
    }

    func testDisconnectReportsHelperLossAndIgnoresLateReply() async throws {
        let dispatched = expectation(description: "Request reached the fake helper")
        let fixture = XPCClientFixture { _ in dispatched.fulfill() }
        defer { fixture.stop() }
        let client = fixture.makeClient()
        defer { client.disconnect() }
        let request = Task { try await client.setFanRPM(0, rpm: 2_000) }
        await fulfillment(of: [dispatched], timeout: 3)

        client.disconnect()
        do {
            try await request.value
            XCTFail("Disconnected requests must fail")
        } catch {
            guard case FanControlClientError.helperUnavailable = error else {
                return XCTFail("Unexpected disconnect error: \(error)")
            }
        }
        fixture.replyToHeldCommands()
        try await client.setFanAutomatic(0)
        XCTAssertEqual(fixture.connectionCount, 2)
        XCTAssertEqual(fixture.commandCount, 1)
    }

    func testTimeoutDoesNotReplayFanWriteAndAllowsReconnection() async throws {
        let dispatched = expectation(description: "Request reached the fake helper")
        let fixture = XPCClientFixture { _ in dispatched.fulfill() }
        defer { fixture.stop() }
        let client = fixture.makeClient(timeout: 0.5)
        defer { client.disconnect() }
        let request = Task { try await client.setFanRPM(0, rpm: 2_000) }
        await fulfillment(of: [dispatched], timeout: 3)

        do {
            try await request.value
            XCTFail("A helper that never replies must time out")
        } catch {
            guard case FanControlClientError.requestTimedOut = error else {
                return XCTFail("Unexpected timeout error: \(error)")
            }
        }
        fixture.replyToHeldCommands()
        try await client.setFanAutomatic(0)
        XCTAssertEqual(fixture.connectionCount, 2)
        XCTAssertEqual(fixture.commandCount, 1)
    }
}

// Anonymous in-process XPC exercises the real transport without installing a
// privileged helper or sending any command to physical fans.
private final class XPCClientFixture: NSObject, NSXPCListenerDelegate,
    EirloFanHelperProtocol, @unchecked Sendable {
    private let listener = NSXPCListener.anonymous()
    private let lock = NSLock()
    private let onCommand: @Sendable (Int) -> Void
    private let holdsAutomaticReplies: Bool
    private var connections: [NSXPCConnection] = []
    private var replies: [@Sendable (Bool, String?) -> Void] = []
    private var receivedCommands = 0
    private var allowsPing = true

    init(holdsAutomaticReplies: Bool = false, onCommand: @escaping @Sendable (Int) -> Void) {
        self.holdsAutomaticReplies = holdsAutomaticReplies
        self.onCommand = onCommand
        super.init()
        listener.delegate = self
        listener.resume()
    }

    var connectionCount: Int { lock.withLock { connections.count } }
    var commandCount: Int { lock.withLock { receivedCommands } }

    func setAllowsPing(_ allowed: Bool) {
        lock.withLock { allowsPing = allowed }
    }

    func makeClient(timeout: TimeInterval = 5) -> EirloFanXPCClient {
        EirloFanXPCClient(requestTimeout: timeout) {
            NSXPCConnection(listenerEndpoint: self.listener.endpoint)
        }
    }

    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        connection.exportedInterface = NSXPCInterface(with: EirloFanHelperProtocol.self)
        connection.exportedObject = self
        lock.withLock { connections.append(connection) }
        connection.resume()
        return true
    }

    func ping(reply: @escaping @Sendable (Bool, String?) -> Void) {
        reply(lock.withLock { allowsPing }, nil)
    }

    func setFanRPM(_ index: Int, rpm: Double, reply: @escaping @Sendable (Bool, String?) -> Void) {
        lock.withLock {
            receivedCommands += 1
            replies.append(reply)
        }
        onCommand(index)
    }

    func setFanAutomatic(_ index: Int, reply: @escaping @Sendable (Bool, String?) -> Void) {
        if holdsAutomaticReplies {
            lock.withLock { replies.append(reply) }
        } else {
            reply(true, nil)
        }
    }

    func replyToHeldCommands() {
        let held = lock.withLock {
            let held = replies
            replies.removeAll()
            return held
        }
        held.forEach { $0(true, nil) }
    }

    func stop() {
        listener.invalidate()
        let accepted = lock.withLock {
            let accepted = connections
            connections.removeAll()
            replies.removeAll()
            return accepted
        }
        accepted.forEach { $0.invalidate() }
    }
}
