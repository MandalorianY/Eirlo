import Foundation

/// The window process mirrors display state and sends user actions to its owner.
@MainActor
final class DashboardRemote {
    private struct PendingRequest {
        let continuation: CheckedContinuation<DashboardResult?, Never>
        let timeout: Task<Void, Never>
    }

    private let channel: DashboardChannel
    private var pending: [UUID: PendingRequest] = [:]
    var onMessage: ((DashboardMessage) -> Void)?
    var onClose: (() -> Void)?

    init(channel: DashboardChannel) {
        self.channel = channel
    }

    func start() {
        channel.onMessage = { [weak self] data in
            self?.receive(try JSONDecoder().decode(DashboardMessage.self, from: data))
        }
        channel.onClose = { [weak self] in self?.disconnected() }
        channel.start()
    }

    func send(_ action: DashboardAction) {
        channel.send(DashboardRequest(id: nil, action: action))
    }

    func request(_ action: DashboardAction) async -> DashboardResult? {
        guard !channel.isClosed, pending.count < 64 else { return nil }
        let id = UUID()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                guard !Task.isCancelled else { continuation.resume(returning: nil); return }
                let timeout = Task { [weak self] in
                    do { try await Task.sleep(for: .seconds(30)) }
                    catch { return }
                    self?.complete(id, with: nil)
                }
                pending[id] = PendingRequest(continuation: continuation, timeout: timeout)
                if !channel.send(DashboardRequest(id: id, action: action)) {
                    complete(id, with: nil)
                }
            }
        } onCancel: {
            Task { @MainActor [weak self] in self?.complete(id, with: nil) }
        }
    }

    func close() {
        channel.close()
    }

    private func receive(_ message: DashboardMessage) {
        if case .reply(let id, let result) = message {
            complete(id, with: result)
        } else {
            onMessage?(message)
        }
    }

    private func complete(_ id: UUID, with result: DashboardResult?) {
        guard let request = pending.removeValue(forKey: id) else { return }
        request.timeout.cancel()
        request.continuation.resume(returning: result)
    }

    private func disconnected() {
        for id in Array(pending.keys) { complete(id, with: nil) }
        onClose?()
    }
}

@MainActor
final class DashboardDisplayGateway: HardwareGateway {
    let sourceDescription = "Menu bar process"
    let controlAccess = HardwareControlAccess.unavailable

    func readTemperatures(scope: TemperatureReadScope, recordHistory: Bool) async throws -> TemperatureSnapshot {
        throw HardwareGatewayError.sensorUnavailable
    }

    func readFanTelemetry() async throws -> FanTelemetrySnapshot {
        throw HardwareGatewayError.fanTelemetryUnavailable
    }

    func setFan(id: String, command: FanCommand) async throws {
        throw HardwareGatewayError.privilegedHelperRequired
    }

    func restoreAutomaticControl() async -> Bool { false }
    func installBackgroundService() async throws { throw HardwareGatewayError.privilegedHelperRequired }
    func requestControlAccess() async throws { throw HardwareGatewayError.privilegedHelperRequired }
}
