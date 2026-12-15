import Foundation
import OSLog
import Synchronization

final class EirloFanXPCClient: @unchecked Sendable {
    private let lock = NSLock()
    private let requestTimeout: TimeInterval
    private let connectionFactory: @Sendable () -> NSXPCConnection
    private var connection: NSXPCConnection?
    private var pendingRequests: [ObjectIdentifier: [UUID: XPCCompletionGate]] = [:]

    init(
        requestTimeout: TimeInterval = FanControlTiming.xpcRequestTimeout,
        connectionFactory: @escaping @Sendable () -> NSXPCConnection = {
            NSXPCConnection(machServiceName: eirloHelperBundleID, options: .privileged)
        }
    ) {
        self.requestTimeout = max(0.1, requestTimeout)
        self.connectionFactory = connectionFactory
    }

    func checkAvailability() async throws {
        try await HelperHealthCheck.run {
            try await self.perform(timeout: FanControlTiming.helperHealthCheckTimeout) { helper, reply in
                helper.ping(reply: reply)
            }
        }
    }

    func setFanRPM(_ index: Int, rpm: Double) async throws {
        try await perform { helper, reply in
            helper.setFanRPM(index, rpm: rpm, reply: reply)
        }
    }

    func setFanAutomatic(_ index: Int) async throws {
        try await perform { helper, reply in
            helper.setFanAutomatic(index, reply: reply)
        }
    }

    func disconnect() {
        lock.lock()
        let currentConnection = connection
        connection = nil
        let pending: [XPCCompletionGate]
        if let currentConnection,
           let requests = pendingRequests.removeValue(
               forKey: ObjectIdentifier(currentConnection)
           ) {
            pending = Array(requests.values)
        } else {
            pending = []
        }
        lock.unlock()
        pending.forEach {
            $0.complete(Result<Void, Error>.failure(FanControlClientError.helperUnavailable))
        }
        currentConnection?.invalidate()
        if currentConnection != nil {
            AppLog.hardware.debug("Disconnected from fan helper")
        }
    }

    private func perform(
        timeout: TimeInterval? = nil,
        _ request: @escaping @Sendable (
            EirloFanHelperProtocol,
            @escaping @Sendable (Bool, String?) -> Void
        ) -> Void
    ) async throws {
        let effectiveTimeout = max(0.1, timeout ?? requestTimeout)
        let connection = activeConnection()
        let connectionID = ObjectIdentifier(connection)
        let requestID = UUID()

        return try await withTaskCancellationHandler {
            try Task.checkCancellation()
            return try await withCheckedThrowingContinuation { continuation in
                let gate = XPCCompletionGate(continuation: continuation)
                guard register(gate, requestID: requestID, connectionID: connectionID) else {
                    gate.complete(Result<Void, Error>.failure(FanControlClientError.helperUnavailable))
                    return
                }

                gate.scheduleTimeout(after: effectiveTimeout) { [weak self] in
                    guard let self, failConnectionRequest(
                        requestID,
                        connectionID: connectionID,
                        error: FanControlClientError.requestTimedOut
                    ) else { return }
                    AppLog.hardware.error(
                        "Fan-helper request timed out after \(effectiveTimeout, privacy: .public)s"
                    )
                }
                guard !Task.isCancelled else {
                    completeRequest(
                        requestID,
                        connectionID: connectionID,
                        with: .failure(CancellationError())
                    )
                    return
                }

                let proxy = connection.remoteObjectProxyWithErrorHandler { [weak self] error in
                    guard let self else { return }
                    let errorType = AppLog.errorType(error)
                    let underlyingError = error as NSError
                    let clientError = FanControlClientError.helperUnavailable
                    AppLog.hardware.error(
                        "Fan-helper proxy failed errorType=\(errorType, privacy: .public) domain=\(underlyingError.domain, privacy: .public) code=\(underlyingError.code) error=\(error.localizedDescription, privacy: .private)"
                    )
                    failConnectionRequest(requestID, connectionID: connectionID, error: clientError)
                }
                guard let helper = proxy as? EirloFanHelperProtocol else {
                    AppLog.hardware.error("Fan-helper proxy did not conform to its protocol")
                    failConnectionRequest(
                        requestID,
                        connectionID: connectionID,
                        error: FanControlClientError.helperUnavailable
                    )
                    return
                }
                request(helper) { [weak self] success, message in
                    guard let self else { return }
                    if success {
                        completeRequest(
                            requestID,
                            connectionID: connectionID,
                            with: .success(())
                        )
                    } else {
                        AppLog.hardware.error(
                            "Fan-helper command failed message=\(message ?? "none", privacy: .private)"
                        )
                        completeRequest(
                            requestID,
                            connectionID: connectionID,
                            with: .failure(FanControlClientError(message: message))
                        )
                    }
                }
            }
        } onCancel: { [weak self] in
            self?.failConnectionRequest(requestID, connectionID: connectionID, error: CancellationError())
        }
    }

    @discardableResult
    private func failConnectionRequest(
        _ requestID: UUID,
        connectionID: ObjectIdentifier,
        error: any Error
    ) -> Bool {
        lock.lock()
        guard let failedConnection = connection,
              ObjectIdentifier(failedConnection) == connectionID,
              var pending = pendingRequests[connectionID],
              let gate = pending.removeValue(forKey: requestID) else {
            lock.unlock()
            return false
        }
        // Detach before resuming callers so their next request uses a fresh connection.
        connection = nil
        pendingRequests[connectionID] = nil
        lock.unlock()

        failedConnection.invalidate()
        gate.complete(Result<Void, Error>.failure(error))
        for otherGate in pending.values {
            otherGate.complete(Result<Void, Error>.failure(FanControlClientError.helperUnavailable))
        }
        return true
    }

    private func register(
        _ gate: XPCCompletionGate,
        requestID: UUID,
        connectionID: ObjectIdentifier
    ) -> Bool {
        lock.withLock {
            guard let connection, ObjectIdentifier(connection) == connectionID else { return false }
            pendingRequests[connectionID, default: [:]][requestID] = gate
            return true
        }
    }

    private func completeRequest(
        _ requestID: UUID,
        connectionID: ObjectIdentifier,
        with result: Result<Void, Error>
    ) {
        let gate = lock.withLock {
            let gate = pendingRequests[connectionID]?.removeValue(forKey: requestID)
            if pendingRequests[connectionID]?.isEmpty == true {
                pendingRequests[connectionID] = nil
            }
            return gate
        }
        gate?.complete(result)
    }

    private func endConnection(
        _ endedConnection: NSXPCConnection,
        pendingError: any Error,
        invalidate: Bool
    ) {
        let connectionID = ObjectIdentifier(endedConnection)
        lock.lock()
        if connection === endedConnection { connection = nil }
        let pending = pendingRequests.removeValue(forKey: connectionID).map {
            Array($0.values)
        } ?? []
        lock.unlock()
        pending.forEach {
            $0.complete(Result<Void, Error>.failure(pendingError))
        }
        if invalidate { endedConnection.invalidate() }
    }

    private func activeConnection() -> NSXPCConnection {
        lock.lock()
        defer { lock.unlock() }
        if let connection { return connection }
        let newConnection = connectionFactory()
        newConnection.remoteObjectInterface = NSXPCInterface(with: EirloFanHelperProtocol.self)
        newConnection.interruptionHandler = { [weak self, weak newConnection] in
            AppLog.hardware.warning("Fan-helper connection interrupted")
            guard let self, let newConnection else { return }
            endConnection(
                newConnection,
                pendingError: FanControlClientError.helperUnavailable,
                invalidate: true
            )
        }
        newConnection.invalidationHandler = { [weak self, weak newConnection] in
            guard let self, let newConnection else { return }
            AppLog.hardware.notice("Fan-helper connection invalidated")
            endConnection(
                newConnection,
                pendingError: FanControlClientError.helperUnavailable,
                invalidate: false
            )
        }
        newConnection.resume()
        connection = newConnection
        AppLog.hardware.debug("Connected to fan helper")
        return newConnection
    }
}

enum HelperHealthCheck {
    // Allow launchd to restart a crashed/idle helper; never replay fan-write commands.
    static func run(
        pause: (UInt64) async throws -> Void = { try await Task.sleep(nanoseconds: $0) },
        probe: () async throws -> Void
    ) async throws {
        for attempt in 0..<3 {
            try Task.checkCancellation()
            do {
                try await probe()
                AppLog.hardware.notice("Fan-helper health check succeeded attempt=\(attempt + 1)")
                return
            } catch let error as FanControlClientError {
                switch error {
                case .helperUnavailable, .requestTimedOut:
                    guard attempt < 2 else { throw error }
                    AppLog.hardware.warning("Fan-helper health check retry attempt=\(attempt + 1); preserving registration")
                    try await pause(UInt64(attempt + 1) * 1_000_000_000)
                default:
                    throw error
                }
            }
        }
    }
}

private final class XPCCompletionGate: Sendable {
    private struct Pending {
        let continuation: CheckedContinuation<Void, Error>
        var timeoutWorkItem: DispatchWorkItem?
    }

    private let pending: Mutex<Pending?>

    init(continuation: CheckedContinuation<Void, Error>) {
        pending = Mutex(Pending(continuation: continuation))
    }

    func scheduleTimeout(after delay: TimeInterval, action: @escaping @Sendable () -> Void) {
        pending.withLock { pending in
            guard pending != nil else { return }
            let workItem = DispatchWorkItem(block: action)
            pending?.timeoutWorkItem = workItem
            DispatchQueue.global(qos: .utility).asyncAfter(
                deadline: .now() + delay,
                execute: workItem
            )
        }
    }

    @discardableResult
    func complete(_ result: Result<Void, Error>) -> Bool {
        let pending = pending.withLock { pending in
            defer { pending = nil }
            return pending
        }
        pending?.timeoutWorkItem?.cancel()
        pending?.continuation.resume(with: result)
        return pending != nil
    }
}

enum FanControlClientError: LocalizedError, Sendable {
    case helperUnavailable
    case manualModeTimedOut
    case requestTimedOut
    case commandFailed(String?)

    init(message: String?) {
        if EirloFanHelperFailureCode.parse(message)?.code == .manualModeTimedOut {
            self = .manualModeTimedOut
        } else {
            self = .commandFailed(message)
        }
    }

    var errorDescription: String? {
        switch self {
        case .helperUnavailable: String(localized: "Eirlo’s fan control helper is unavailable.")
        case .manualModeTimedOut:
            String(localized: "AppleSMC didn’t accept manual fan control in time.")
        case .requestTimedOut:
            String(localized: "Eirlo’s fan control helper didn’t respond within the safety time limit.")
        case .commandFailed(let message): message ?? String(localized: "The fan-control command failed.")
        }
    }
}
