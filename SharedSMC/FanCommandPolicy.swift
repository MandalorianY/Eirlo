import Darwin
import Foundation

enum FanControlTiming {
    /// The helper restores System control if the app stops refreshing manual control.
    static let watchdogTimeout: TimeInterval = 12

    /// Keep normal SMC write volume low while leaving two heartbeat periods before
    /// the helper fail-safe.
    static let heartbeatInterval: TimeInterval = 5
    static let targetReassertionInterval: TimeInterval = 30
    static let manualAcquisitionTimeout: TimeInterval = 20
    static let systemRestorationTimeout: TimeInterval = 2
    static let modeWriteRetryInterval: TimeInterval = 0.5
    static let xpcRequestTimeout: TimeInterval = 30
    static let helperHealthCheckTimeout: TimeInterval = 2
    static let watchdogLeeway: TimeInterval = 0.1
    static let watchdogRetryDelay: TimeInterval = 1

    static func watchdogScheduleDelay(
        after expirationDelay: TimeInterval, retryDelay: TimeInterval = watchdogRetryDelay
    ) -> TimeInterval {
        expirationDelay > 0
            ? expirationDelay + watchdogLeeway
            : retryDelay
    }
}

enum FanModeHandoffError: LocalizedError {
    case timedOut
    case systemModeUnconfirmed

    var errorDescription: String? {
        switch self {
        case .timedOut: "Manual fan control acquisition timed out."
        case .systemModeUnconfirmed: "The SMC did not confirm System fan control."
        }
    }
}

/// Firmware transitions are separate from SMC transport so delayed acquisition
/// and rejected-but-applied writes can be exercised without controlling hardware.
enum FanModeHandoff {
    static func acquire(
        readMode: () -> UInt8?,
        writeManual: () throws -> Void,
        unlock: (() throws -> Void)?,
        serviceWatchdog: () throws -> Void = {},
        now: () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
        pause: (TimeInterval) -> Void = Thread.sleep(forTimeInterval:)
    ) throws -> Bool {
        guard readMode() != 1 else { return false }
        var nextWrite = now()
        let deadline = nextWrite + FanControlTiming.manualAcquisitionTimeout
        var pendingUnlock = unlock
        var attemptedUnlock = false
        var lastWriteMode: UInt8?
        while now() < deadline {
            try serviceWatchdog()
            let mode = readMode()
            if mode == 1 { return true }
            // When firmware releases System mode, retry without waiting for the next interval.
            if now() >= nextWrite || (lastWriteMode == 3 && mode == 0) {
                lastWriteMode = mode
                try? writeManual()
                if readMode() == 1 { return true }
                if let unlock = pendingUnlock {
                    let accepted: Bool
                    do {
                        try unlock()
                        accepted = true
                    } catch {
                        accepted = false
                    }
                    // Retry a rejected unlock once at the normal write cadence.
                    if accepted || attemptedUnlock { pendingUnlock = nil }
                    attemptedUnlock = true
                    let unlockedMode = readMode()
                    if unlockedMode == 1 { return true }
                    if accepted, unlockedMode == 0 {
                        nextWrite = now()
                        continue
                    }
                }
                nextWrite = now() + FanControlTiming.modeWriteRetryInterval
            }
            pause(0.1)
        }
        throw FanModeHandoffError.timedOut
    }

    static func release(
        writeAutomatic: () throws -> Void,
        clearTarget: () -> Void,
        releaseUnlock: (() throws -> Void)?,
        readMode: () -> UInt8?,
        now: () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
        pause: (TimeInterval) -> Void = Thread.sleep(forTimeInterval:)
    ) throws {
        let deadline = now() + FanControlTiming.systemRestorationTimeout
        var nextWrite = now()
        var unlockFailure: (any Error)?
        while true {
            if now() >= nextWrite {
                try? writeAutomatic()
                // Releasing the unlock can restore System mode after a rejected mode write.
                do {
                    try releaseUnlock?()
                    unlockFailure = nil
                } catch { unlockFailure = error }
                nextWrite = now() + FanControlTiming.modeWriteRetryInterval
            }
            let mode = readMode()
            if (mode == 0 || mode == 3), unlockFailure == nil {
                clearTarget()
                return
            }
            guard now() < deadline else {
                throw unlockFailure ?? FanModeHandoffError.systemModeUnconfirmed
            }
            pause(min(0.1, deadline - now()))
        }
    }
}

enum FanServiceConnectionPolicy {
    static func shouldRestoreSystem(remainingConnectionCount: Int) -> Bool {
        remainingConnectionCount == 0
    }
}

struct FanTargetWriteCadence {
    private struct AppliedTarget {
        let rpm: Float
        let writtenAt: Date
    }

    private let reassertionInterval: TimeInterval
    private var appliedTargets: [Int: AppliedTarget] = [:]

    init(reassertionInterval: TimeInterval = FanControlTiming.targetReassertionInterval) {
        self.reassertionInterval = reassertionInterval
    }

    func shouldWrite(
        fanIndex: Int,
        targetRPM: Float,
        didEnterManualMode: Bool,
        now: Date = .now
    ) -> Bool {
        guard !didEnterManualMode, let applied = appliedTargets[fanIndex] else {
            return true
        }
        return abs(applied.rpm - targetRPM) > 0.5
            || now.timeIntervalSince(applied.writtenAt) >= reassertionInterval
    }

    mutating func recordWrite(fanIndex: Int, targetRPM: Float, at date: Date = .now) {
        appliedTargets[fanIndex] = AppliedTarget(rpm: targetRPM, writtenAt: date)
    }

    mutating func clear(fanIndex: Int) {
        appliedTargets[fanIndex] = nil
    }

    mutating func clearAll() {
        appliedTargets.removeAll(keepingCapacity: true)
    }
}

enum FanCommandPolicyError: LocalizedError, Equatable {
    case fanNotFound(Int)
    case invalidHardwareRange
    case invalidTargetRPM

    var errorDescription: String? {
        switch self {
        case .fanNotFound(let index):
            "Fan \(index) was not reported by the SMC."
        case .invalidHardwareRange:
            "The SMC reported an invalid fan-speed range."
        case .invalidTargetRPM:
            "The requested fan speed is not a finite number."
        }
    }
}

enum FanCommandPolicy {
    static func validate(index: Int, fanCount: Int) throws {
        guard index >= 0, index < fanCount else {
            throw FanCommandPolicyError.fanNotFound(index)
        }
    }

    static func targetRPM(requested: Double, minimum: Float, maximum: Float) throws -> Float {
        guard requested.isFinite else {
            throw FanCommandPolicyError.invalidTargetRPM
        }
        guard minimum.isFinite, maximum.isFinite, minimum >= 0, maximum > minimum else {
            throw FanCommandPolicyError.invalidHardwareRange
        }
        return min(max(Float(requested), minimum), maximum)
    }
}

struct FanControlWatchdog {
    private var heartbeats: [Int: TimeInterval] = [:]

    static var continuousTime: TimeInterval {
        TimeInterval(clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW)) / 1_000_000_000
    }

    var activeFanIndices: [Int] {
        heartbeats.keys.sorted()
    }

    mutating func recordManualControl(for index: Int, at uptime: TimeInterval = Self.continuousTime) {
        heartbeats[index] = uptime
    }

    mutating func requireSystemControl(for index: Int) {
        if heartbeats[index] != nil { heartbeats[index] = -.infinity }
    }

    mutating func recordAutomaticControl(for index: Int) {
        heartbeats[index] = nil
    }

    func staleFanIndices(at uptime: TimeInterval = Self.continuousTime, timeout: TimeInterval) -> [Int] {
        heartbeats.compactMap { index, heartbeat in
            uptime - heartbeat >= timeout ? index : nil
        }.sorted()
    }

    func nextExpirationDelay(at uptime: TimeInterval = Self.continuousTime, timeout: TimeInterval) -> TimeInterval? {
        heartbeats.values.map { max(0, timeout - (uptime - $0)) }.min()
    }
}

struct FanRecoveryJournal {
    static let systemURL = URL(fileURLWithPath: "/private/var/db/\(eirloHelperBundleID).fans.plist")
    let url: URL

    func load() throws -> [Int] {
        do {
            let data = try Data(contentsOf: url)
            return try PropertyListDecoder().decode([Int].self, from: data)
        } catch CocoaError.fileReadNoSuchFile {
            return []
        }
    }

    func save(_ fanIndices: [Int]) throws {
        let data = try PropertyListEncoder().encode(fanIndices)
        let directory = url.deletingLastPathComponent()
        let staging = directory.appendingPathComponent(".\(UUID().uuidString).fans.plist")
        let descriptor = open(staging.path, O_WRONLY | O_CLOEXEC | O_CREAT | O_EXCL, 0o644)
        guard descriptor >= 0 else { throw Self.fileError() }
        let file = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        defer { _ = unlink(staging.path) }
        try file.write(contentsOf: data)
        guard fsync(descriptor) == 0, rename(staging.path, url.path) == 0 else {
            throw Self.fileError()
        }
        let parent = open(directory.path, O_RDONLY | O_CLOEXEC | O_DIRECTORY)
        guard parent >= 0 else { throw Self.fileError() }
        defer { close(parent) }
        // Flush the rename and file contents before authorizing a hardware write.
        guard fsync(parent) == 0, fcntl(descriptor, F_FULLFSYNC) == 0 else {
            throw Self.fileError()
        }
        try file.close()
    }

    private static func fileError() -> POSIXError {
        POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
    }
}
