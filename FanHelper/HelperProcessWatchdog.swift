import Darwin
import Foundation
import LightweightCodeRequirements
import OSLog

/// A separate process can kill a stopped helper or a thread stuck inside SMC.
/// Neither side may continue indefinitely without hearing from the other.
final class HelperProcessWatchdog: @unchecked Sendable {
    private let process: Process
    private let socket: Int32
    private let queue: DispatchQueue
    private let timer: DispatchSourceTimer
    private let responseTimeout: TimeInterval
    private let progressLock = NSLock()
    private var madeProgress = false
    private var lastReply = uptime()

    private init(process: Process, socket: Int32, responseTimeout: TimeInterval) {
        self.process = process
        self.socket = socket
        self.responseTimeout = responseTimeout
        let queue = DispatchQueue(label: "io.pelagia.eirlo.helper-health")
        self.queue = queue
        self.timer = DispatchSource.makeTimerSource(queue: queue)
    }

    static func start(
        arguments: [String] = [WatchdogProtocol.argument],
        interval: TimeInterval = 1,
        responseTimeout: TimeInterval = 5,
        expectedCDHash: String? = nil,
        isResponsive: @escaping @Sendable () -> Bool
    ) throws -> HelperProcessWatchdog {
        guard let executableURL = Bundle.main.executableURL else { throw POSIXError(.ENOENT) }
        var sockets = [Int32](repeating: -1, count: 2)
        guard socketpair(AF_UNIX, SOCK_STREAM, 0, &sockets) == 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        do {
            for descriptor in sockets {
                var enabled: Int32 = 1
                guard fcntl(descriptor, F_SETFD, FD_CLOEXEC) == 0,
                      fcntl(descriptor, F_SETFL, O_NONBLOCK) == 0,
                      setsockopt(descriptor, SOL_SOCKET, SO_NOSIGPIPE, &enabled, 4) == 0 else {
                    throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
                }
            }
            let process = Process()
            let watchdogURL = executableURL.deletingLastPathComponent()
                .appendingPathComponent("EirloWatchdog")
            process.arguments = arguments
            let watchdogCDHash = expectedCDHash
                ?? Bundle.main.object(forInfoDictionaryKey: "EirloWatchdogCDHash") as? String
            // Reject a mismatched file before spawning. Keep the launch requirement to
            // protect against replacement between validation and execution.
            guard let watchdogCDHash,
                  ClientIdentityValidator.matchesExecutable(watchdogURL, cdhash: watchdogCDHash)
            else { throw POSIXError(.EACCES) }
            process.executableURL = watchdogURL
            process.launchRequirement = try watchdogSignature(watchdogCDHash)
            let input = FileHandle(fileDescriptor: sockets[1], closeOnDealloc: false)
            process.standardInput = input
            try process.run()
            close(sockets[1])
            sockets[1] = -1
            do {
                try waitForWatchdog(socket: sockets[0], timeout: responseTimeout)
            } catch {
                if process.isRunning { kill(process.processIdentifier, SIGKILL) }
                throw error
            }
            let watchdog = HelperProcessWatchdog(
                process: process, socket: sockets[0], responseTimeout: responseTimeout
            )
            watchdog.timer.setEventHandler { [weak watchdog] in
                watchdog?.tick(isResponsive: isResponsive)
            }
            watchdog.timer.schedule(deadline: .now(), repeating: interval, leeway: .milliseconds(50))
            watchdog.timer.resume()
            return watchdog
        } catch {
            for socket in sockets where socket >= 0 { close(socket) }
            throw error
        }
    }

    private static func watchdogSignature(_ cdHash: String?) throws -> LaunchCodeRequirement {
        guard let cdHash, ClientIdentityValidator.isHash(cdHash) else {
            throw POSIXError(.EACCES)
        }
        let digits = Array(cdHash.utf8)
        var hash = Data()
        for offset in stride(from: 0, to: digits.count, by: 2) {
            let pair = String(decoding: digits[offset...offset + 1], as: UTF8.self)
            guard let byte = UInt8(pair, radix: 16) else { throw POSIXError(.EACCES) }
            hash.append(byte)
        }
        return try .allOf { CodeDirectoryHash(hash) }
    }

    private static func waitForWatchdog(socket: Int32, timeout: TimeInterval) throws {
        // A successful spawn can still be followed by kernel rejection of the child.
        var byte: UInt8 = 0
        guard send(socket, &byte, 1, 0) == 1 else { throw POSIXError(.EIO) }
        let deadline = uptime() + timeout
        var descriptor = pollfd(fd: socket, events: Int16(POLLIN), revents: 0)
        while true {
            let remaining = max(0, deadline - uptime())
            let result = poll(&descriptor, 1, Int32((remaining * 1_000).rounded(.up)))
            if result < 0, errno == EINTR { continue }
            if result == 0 { throw POSIXError(.ETIMEDOUT) }
            guard result > 0, recv(socket, &byte, 1, 0) == 1, byte == 1 else {
                throw POSIXError(.EIO)
            }
            return
        }
    }

    private func tick(isResponsive: () -> Bool) {
        var byte: UInt8 = 0
        while true {
            let count = recv(socket, &byte, 1, 0)
            if count == 1, byte == 1 {
                lastReply = Self.uptime()
            } else if count < 0, errno == EINTR {
                continue
            } else if count < 0, errno == EAGAIN {
                break
            } else {
                fail()
            }
        }
        guard process.isRunning, Self.uptime() - lastReply < responseTimeout else { fail() }
        let progressed = progressLock.withLock {
            let progressed = madeProgress
            madeProgress = false
            return progressed
        }
        byte = isResponsive() || progressed ? 1 : 0
        guard send(socket, &byte, 1, 0) == 1 else { fail() }
    }

    func recordProgress() {
        progressLock.withLock { madeProgress = true }
    }

    func stop() {
        let exited = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in exited.signal() }
        queue.sync {
            timer.cancel()
            close(socket)
        }
        // A suspended guard cannot read EOF and must be stopped before the helper exits.
        if process.isRunning,
           exited.wait(timeout: .now() + .seconds(1)) == .timedOut,
           process.isRunning {
            kill(process.processIdentifier, SIGKILL)
        }
    }

    private func fail() -> Never {
        Logger(subsystem: "io.pelagia.eirlo", category: "FanHelper")
            .fault("Independent helper watchdog was lost; exiting for launchd recovery")
        // Also reap a stopped guard; it cannot notice its parent's exit itself.
        if process.isRunning { kill(process.processIdentifier, SIGKILL) }
        _exit(EXIT_FAILURE)
    }

    static func armRecoveryFallback() -> DispatchWorkItem {
        let deadline = DispatchWorkItem { _exit(EXIT_FAILURE) }
        DispatchQueue.global(qos: .utility).asyncAfter(
            deadline: .now() + WatchdogProtocol.hangTimeout, execute: deadline
        )
        return deadline
    }

    private static func uptime() -> TimeInterval {
        // mach uptime pauses during sleep, so sleep is not counted as a hang.
        TimeInterval(DispatchTime.now().uptimeNanoseconds) / 1_000_000_000
    }
}
