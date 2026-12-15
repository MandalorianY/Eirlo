import XCTest
@testable import Eirlo

@MainActor
final class DashboardConnectionTests: XCTestCase {
    func testWindowRequestAndReplyUseThePrivateConnection() async throws {
        let listener = try DashboardListener()
        defer { listener.close() }
        var server: DashboardChannel?
        let presetID = UUID()
        listener.accept(from: getpid()) { channel in
            server = channel
            channel.onMessage = { [weak channel] data in
                let request = try JSONDecoder().decode(DashboardRequest.self, from: data)
                guard case .saveCurrentPreset("Quiet") = request.action,
                      let requestID = request.id else { XCTFail("Unexpected dashboard request"); return }
                channel?.send(DashboardMessage.reply(requestID, .preset(presetID)))
            }
            channel.start()
        }

        let remote = DashboardRemote(channel: try DashboardSocket.connect(to: listener.path, owner: getpid()))
        defer {
            remote.close()
            server?.close()
        }
        remote.start()
        guard case .preset(let returnedID) = await remote.request(.saveCurrentPreset("Quiet")) else {
            return XCTFail("The dashboard did not receive a preset ID")
        }
        XCTAssertEqual(returnedID, presetID)
    }

    func testWindowRefusesTheWrongOwnerPID() throws {
        let listener = try DashboardListener()
        defer { listener.close() }
        XCTAssertThrowsError(try DashboardSocket.connect(to: listener.path, owner: getpid() + 1))
    }

    func testDashboardStateAndCurveRequestRoundTrip() async throws {
        let controller = DashboardController(
            gateway: TestHardwareGateway(), repository: InMemoryPresetRepository()
        )
        await controller.bootstrap()
        let state = DashboardWindowState(controller: controller)
        let encodedState = try JSONEncoder().encode(DashboardMessage.state(state))
        guard case .state(let decodedState) = try JSONDecoder().decode(DashboardMessage.self, from: encodedState) else {
            return XCTFail("Expected dashboard state")
        }
        XCTAssertEqual(decodedState, state)
        XCTAssertEqual(decodedState.snapshot.fans, controller.telemetry.fans)
        XCTAssertEqual(decodedState.snapshot.sensors.map(\.id), controller.telemetry.sensors.map(\.id))

        var curve = FanCurve.balanced
        curve.points[0].source = .sensor("cpu-package")
        let request = DashboardRequest(id: UUID(), action: .curves(["fan-left": curve]))
        let encodedRequest = try JSONEncoder().encode(request)
        let decodedRequest = try JSONDecoder().decode(DashboardRequest.self, from: encodedRequest)
        guard case .curves(let curves) = decodedRequest.action else {
            return XCTFail("Expected a curve request")
        }
        XCTAssertEqual(decodedRequest.id, request.id)
        XCTAssertEqual(curves, ["fan-left": curve])
    }
}
