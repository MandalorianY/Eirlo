import XCTest
@testable import Eirlo

final class HelperSafetyTests: XCTestCase {
    func testCommunityAppUpdatesOnlyReplaceOlderCompatibleHelpers() throws {
        let candidate: [String: Any] = ["CFBundleVersion": "3", "EirloHelperProtocol": "1"]
        typealias Update = LocalHelperInstaller.Update
        let plan = try XCTUnwrap(Update.plan(installed: ["CFBundleVersion": "2"], bundled: candidate))
        XCTAssertEqual(plan, Update(installed: 2, bundled: 3))
        XCTAssertNil(try Update.plan(installed: candidate, bundled: candidate))
        XCTAssertNil(try Update.plan(installed: ["CFBundleVersion": "10", "EirloHelperProtocol": "1"], bundled: candidate))
        XCTAssertThrowsError(try Update.plan(installed: ["CFBundleVersion": "2", "EirloHelperProtocol": "2"], bundled: candidate))
        XCTAssertThrowsError(try Update.plan(installed: candidate, bundled: ["CFBundleVersion": "4"]))
        XCTAssertThrowsError(try Update.plan(installed: [:], bundled: candidate))
        let hash = Data(repeating: 1, count: 20)
        let command = try XCTUnwrap(LocalHelperInstaller.command(hash: hash, user: 501, update: plan))
        XCTAssertTrue(command.contains("EIRLO_UPDATE_FROM=2 EIRLO_UPDATE_TO=3"))
        XCTAssertFalse(try XCTUnwrap(LocalHelperInstaller.command(hash: hash, user: 501)).contains("EIRLO_UPDATE_FROM"))
    }

    private enum FirmwareFailure: Error { case rejected }

    func testSuccessfulTransportWriteDoesNotAcknowledgeUnchangedFirmwareMode() {
        var time: TimeInterval = 0
        var writes = 0
        XCTAssertThrowsError(try FanModeHandoff.acquire(
            readMode: { 3 }, writeManual: { writes += 1 }, unlock: nil,
            now: { time }, pause: { time += $0 }
        )) { error in
            XCTAssertEqual(error.localizedDescription, "Manual fan control acquisition timed out.")
        }
        XCTAssertLessThanOrEqual(writes, 41)
        XCTAssertLessThan(time, FanControlTiming.manualAcquisitionTimeout + 0.11)
    }

    func testAcquisitionWaitsForReadbackAndAcceptsRejectedButAppliedUnlock() throws {
        var time: TimeInterval = 0
        var writes = 0
        XCTAssertTrue(try FanModeHandoff.acquire(
            readMode: { time >= 0.2 ? 1 : 3 }, writeManual: { writes += 1 },
            unlock: nil, now: { time }, pause: { time += $0 }
        ))
        XCTAssertEqual(writes, 1)
        var mode: UInt8 = 3
        XCTAssertTrue(try FanModeHandoff.acquire(
            readMode: { mode }, writeManual: { throw FirmwareFailure.rejected },
            unlock: { mode = 1; throw FirmwareFailure.rejected },
            now: { time }, pause: { time += $0 }
        ))
    }

    func testAcquisitionRetriesAsSoonAsSystemModeIsReleased() throws {
        var time: TimeInterval = 0
        var writeTimes: [TimeInterval] = []
        var didEnterManualMode = false
        let releaseTime = 0.2
        XCTAssertTrue(try FanModeHandoff.acquire(
            readMode: { didEnterManualMode ? 1 : (time < releaseTime ? 3 : 0) },
            writeManual: {
                writeTimes.append(time)
                guard time >= releaseTime else { throw FirmwareFailure.rejected }
                didEnterManualMode = true
            },
            unlock: {}, now: { time }, pause: { time += $0 }
        ))
        XCTAssertEqual(writeTimes, [0, releaseTime])
    }

    func testAcquisitionRetriesImmediatelyWhenUnlockMakesModeWritable() throws {
        var time: TimeInterval = 0
        var mode: UInt8 = 0
        var unlocked = false
        XCTAssertTrue(try FanModeHandoff.acquire(
            readMode: { mode },
            writeManual: {
                guard unlocked else { throw FirmwareFailure.rejected }
                mode = 1
            },
            unlock: { unlocked = true },
            now: { time }, pause: { time += $0 }
        ))
        XCTAssertEqual(time, 0)
    }

    func testAcquisitionRetriesRejectedUnlockOnce() throws {
        var time: TimeInterval = 0
        var mode: UInt8 = 3
        var unlockTimes: [TimeInterval] = []
        XCTAssertTrue(try FanModeHandoff.acquire(
            readMode: { mode },
            writeManual: {
                guard mode == 0 else { throw FirmwareFailure.rejected }
                mode = 1
            },
            unlock: {
                unlockTimes.append(time)
                guard unlockTimes.count > 1 else { throw FirmwareFailure.rejected }
                mode = 0
            },
            now: { time }, pause: { time += $0 }
        ))
        XCTAssertEqual(unlockTimes, [0, FanControlTiming.modeWriteRetryInterval])
        XCTAssertEqual(time, FanControlTiming.modeWriteRetryInterval)

        time = 0
        unlockTimes = []
        XCTAssertThrowsError(try FanModeHandoff.acquire(
            readMode: { 3 }, writeManual: { throw FirmwareFailure.rejected },
            unlock: {
                unlockTimes.append(time)
                throw FirmwareFailure.rejected
            },
            now: { time }, pause: { time += $0 }
        ))
        XCTAssertEqual(unlockTimes, [0, FanControlTiming.modeWriteRetryInterval])
    }

    func testSystemRestorationWaitsForDelayedFirmwareAndBoundsRetries() throws {
        var time: TimeInterval = 0
        var writes = 0
        var cleared = false
        try FanModeHandoff.release(
            writeAutomatic: { writes += 1; throw FirmwareFailure.rejected },
            clearTarget: { cleared = true }, releaseUnlock: nil,
            readMode: { time >= 0.7 ? 3 : 1 },
            now: { time }, pause: { time += $0 }
        )
        XCTAssertTrue(cleared)
        XCTAssertLessThanOrEqual(writes, 2)

        time = 0
        XCTAssertThrowsError(try FanModeHandoff.release(
            writeAutomatic: {}, clearTarget: { XCTFail("Mode is still manual") },
            releaseUnlock: nil, readMode: { 1 },
            now: { time }, pause: { time += $0 }
        )) { error in
            XCTAssertEqual(error.localizedDescription, "The SMC did not confirm System fan control.")
        }
        XCTAssertEqual(time, FanControlTiming.systemRestorationTimeout, accuracy: 0.001)
    }

    func testFailedJournalReplacementLeavesNoStagingFile() throws {
        let files = FileManager.default
        let directory = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let destination = directory.appendingPathComponent("fans.plist")
        try files.createDirectory(at: destination, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: directory) }

        // A directory cannot be atomically replaced by the journal file, even as root.
        XCTAssertThrowsError(try FanRecoveryJournal(url: destination).save([0])) { error in
            XCTAssertTrue(error is POSIXError)
        }
        XCTAssertEqual(try files.contentsOfDirectory(atPath: directory.path), ["fans.plist"])
        XCTAssertEqual(try files.contentsOfDirectory(atPath: destination.path), [])
    }

    func testRecoveryJournalKeepsUnrestoredFansAcrossHelperRestarts() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let journal = FanRecoveryJournal(url: url)

        XCTAssertEqual(try journal.load(), [])
        try journal.save([0, 1])
        XCTAssertEqual(try FanRecoveryJournal(url: url).load(), [0, 1])
        try journal.save([1])
        XCTAssertEqual(try FanRecoveryJournal(url: url).load(), [1])
        try journal.save([])
        XCTAssertEqual(try FanRecoveryJournal(url: url).load(), [])
    }

    func testSlowAcquisitionServicesAnOlderFansWatchdog() throws {
        var time: TimeInterval = 0
        var unlocked = false
        var mode: UInt8 = 3
        var watchdog = FanControlWatchdog()
        watchdog.recordManualControl(for: 0, at: time)
        var restoredAt: TimeInterval?
        let changed = try FanModeHandoff.acquire(
            readMode: { mode },
            writeManual: {
                guard unlocked, time >= 15 else { throw FirmwareFailure.rejected }
                mode = 1
            },
            unlock: { unlocked = true },
            serviceWatchdog: {
                for index in watchdog.staleFanIndices(at: time, timeout: FanControlTiming.watchdogTimeout) {
                    watchdog.recordAutomaticControl(for: index)
                    restoredAt = time
                }
            },
            now: { time }, pause: { time += $0 }
        )
        XCTAssertTrue(changed)
        XCTAssertEqual(mode, 1)
        XCTAssertEqual(try XCTUnwrap(restoredAt), FanControlTiming.watchdogTimeout, accuracy: 0.11)
        XCTAssertGreaterThanOrEqual(time, 15)
        XCTAssertLessThan(time, FanControlTiming.manualAcquisitionTimeout)
    }

    func testAlreadyManualFanDoesNotRepeatUnlockDuringProfileChanges() throws {
        XCTAssertFalse(try FanModeHandoff.acquire(
            readMode: { 1 },
            writeManual: { XCTFail("Unexpected mode transition") },
            unlock: { XCTFail("Unexpected unlock") }
        ))
    }

    func testAcquisitionDeadlineIsBoundedAndRejectedAppliedWriteIsAcknowledged() throws {
        var time: TimeInterval = 0
        XCTAssertThrowsError(try FanModeHandoff.acquire(
            readMode: { 3 }, writeManual: { throw FirmwareFailure.rejected },
            unlock: nil, now: { time }, pause: { time += $0 }
        )) { XCTAssertTrue($0 is FanModeHandoffError) }
        XCTAssertLessThan(time, FanControlTiming.manualAcquisitionTimeout + 0.11)

        var mode: UInt8 = 0
        XCTAssertTrue(try FanModeHandoff.acquire(
            readMode: { mode },
            writeManual: { mode = 1; throw FirmwareFailure.rejected },
            unlock: { XCTFail("A direct mode write already took effect") }
        ))
    }

    func testReleaseCompletesUnlockAndVerifiesSystemModeAfterRejectedModeWrite() throws {
        var mode: UInt8 = 1
        var clearedTarget = false
        try FanModeHandoff.release(
            writeAutomatic: { throw FirmwareFailure.rejected },
            clearTarget: {
                XCTAssertEqual(mode, 3)
                clearedTarget = true
            },
            releaseUnlock: { mode = 3 }, readMode: { mode }
        )
        XCTAssertTrue(clearedTarget)
        XCTAssertEqual(mode, 3)
        for finalMode: UInt8? in [nil, 1] {
            XCTAssertThrowsError(try FanModeHandoff.release(
                writeAutomatic: { throw FirmwareFailure.rejected },
                clearTarget: { XCTFail("Must preserve target while mode is unknown or manual") },
                releaseUnlock: nil, readMode: { finalMode }
            ))
        }
        XCTAssertThrowsError(try FanModeHandoff.release(
            writeAutomatic: {},
            clearTarget: { XCTFail("A successful write still needs System mode readback") },
            releaseUnlock: nil, readMode: { 1 }
        ))
    }

    func testHealthCheckReconnectsAfterHelperCrash() async throws {
        var attempts = 0
        var delays: [UInt64] = []
        try await HelperHealthCheck.run(pause: { delays.append($0) }) {
            attempts += 1
            if attempts == 1 { throw FanControlClientError.helperUnavailable }
            if attempts == 2 { throw FanControlClientError.requestTimedOut }
        }
        XCTAssertEqual(attempts, 3)
        XCTAssertEqual(delays, [1_000_000_000, 2_000_000_000])
    }

    func testHealthCheckStopsAfterBoundedFailures() async {
        var attempts = 0
        do {
            try await HelperHealthCheck.run(pause: { _ in }) {
                attempts += 1
                throw FanControlClientError.helperUnavailable
            }
            XCTFail("An unreachable helper must report failure")
        } catch {
            guard case FanControlClientError.helperUnavailable = error else {
                return XCTFail("Unexpected error: \(error)")
            }
        }
        XCTAssertEqual(attempts, 3)
    }

    func testHealthCheckDoesNotRetryCommandFailureOrCancellation() async {
        for failure: any Error in [FanControlClientError.commandFailed("rejected"), CancellationError()] {
            var attempts = 0
            do {
                try await HelperHealthCheck.run(pause: { _ in XCTFail("Unexpected retry") }) {
                    attempts += 1
                    throw failure
                }
                XCTFail("Expected failure")
            } catch {}
            XCTAssertEqual(attempts, 1)
        }
    }

    func testFanIndexMustExistInSMCReportedRange() throws {
        XCTAssertNoThrow(try FanCommandPolicy.validate(index: 0, fanCount: 1))
        XCTAssertThrowsError(try FanCommandPolicy.validate(index: -1, fanCount: 1)) { error in
            XCTAssertEqual(error as? FanCommandPolicyError, .fanNotFound(-1))
        }
        XCTAssertThrowsError(try FanCommandPolicy.validate(index: 1, fanCount: 1)) { error in
            XCTAssertEqual(error.localizedDescription, "Fan 1 was not reported by the SMC.")
        }
    }

    func testFanTargetIsClampedToFiniteHardwareLimits() throws {
        XCTAssertEqual(try FanCommandPolicy.targetRPM(requested: 900, minimum: 1_700, maximum: 6_500), 1_700)
        XCTAssertEqual(try FanCommandPolicy.targetRPM(requested: 4_200, minimum: 1_700, maximum: 6_500), 4_200)
        XCTAssertEqual(try FanCommandPolicy.targetRPM(requested: 9_000, minimum: 1_700, maximum: 6_500), 6_500)
    }

    func testFanTargetRejectsNonFiniteInputAndInvalidHardwareRanges() {
        for requested in [Double.nan, Double.infinity, -Double.infinity] {
            XCTAssertThrowsError(
                try FanCommandPolicy.targetRPM(requested: requested, minimum: 1_700, maximum: 6_500)
            ) { error in
                XCTAssertEqual(error as? FanCommandPolicyError, .invalidTargetRPM)
            }
        }

        let invalidRanges: [(Float, Float)] = [
            (-1, 6_500), (1_700, 1_700), (2_000, 1_700), (.nan, 6_500), (1_700, .infinity)
        ]
        for (minimum, maximum) in invalidRanges {
            XCTAssertThrowsError(
                try FanCommandPolicy.targetRPM(requested: 3_000, minimum: minimum, maximum: maximum)
            ) { error in
                XCTAssertEqual(error.localizedDescription, "The SMC reported an invalid fan-speed range.")
            }
        }
    }

    func testWatchdogReturnsOnlyExpiredManualFansInStableOrder() {
        let start: TimeInterval = 1_000
        var watchdog = FanControlWatchdog()
        watchdog.recordManualControl(for: 2, at: start)
        watchdog.recordManualControl(for: 0, at: start + 4)

        XCTAssertEqual(watchdog.activeFanIndices, [0, 2])
        XCTAssertEqual(watchdog.staleFanIndices(at: start + 7, timeout: 8), [])
        XCTAssertEqual(watchdog.staleFanIndices(at: start + 8, timeout: 8), [2])

        watchdog.recordAutomaticControl(for: 2)
        XCTAssertEqual(watchdog.activeFanIndices, [0])
    }

    func testForcedRestorationExpiresOnlyTheRequestedActiveFanImmediately() {
        var watchdog = FanControlWatchdog()
        watchdog.recordManualControl(for: 0)
        watchdog.recordManualControl(for: 1)
        let now = FanControlWatchdog.continuousTime
        watchdog.requireSystemControl(for: 1)
        watchdog.requireSystemControl(for: 2)

        XCTAssertEqual(watchdog.activeFanIndices, [0, 1])
        XCTAssertEqual(watchdog.nextExpirationDelay(at: now, timeout: 12), 0)
        XCTAssertEqual(watchdog.staleFanIndices(at: now, timeout: 12), [1])
        watchdog.recordAutomaticControl(for: 1)
        XCTAssertEqual(watchdog.staleFanIndices(at: now, timeout: 12), [])
    }

    func testWatchdogSchedulesTheEarliestActiveFanDeadline() throws {
        let start: TimeInterval = 1_000
        var watchdog = FanControlWatchdog()
        watchdog.recordManualControl(for: 0, at: start)
        watchdog.recordManualControl(for: 1, at: start + 3)

        let firstDelay = try XCTUnwrap(
            watchdog.nextExpirationDelay(at: start + 5, timeout: 8)
        )
        XCTAssertEqual(firstDelay, 3, accuracy: 0.001)

        watchdog.recordAutomaticControl(for: 0)
        let secondDelay = try XCTUnwrap(
            watchdog.nextExpirationDelay(at: start + 5, timeout: 8)
        )
        XCTAssertEqual(secondDelay, 6, accuracy: 0.001)
        watchdog.recordAutomaticControl(for: 1)
        XCTAssertNil(watchdog.nextExpirationDelay(at: start, timeout: 8))
    }

    func testExpiredWatchdogUsesBoundedRetryDelay() {
        XCTAssertEqual(
            FanControlTiming.watchdogScheduleDelay(after: 0),
            FanControlTiming.watchdogRetryDelay
        )
        XCTAssertEqual(
            FanControlTiming.watchdogScheduleDelay(after: 5),
            5 + FanControlTiming.watchdogLeeway,
            accuracy: 0.001
        )
    }

    func testConnectionLossRestoresOnlyAfterLastClientDisconnects() {
        XCTAssertFalse(
            FanServiceConnectionPolicy.shouldRestoreSystem(remainingConnectionCount: 1)
        )
        XCTAssertTrue(
            FanServiceConnectionPolicy.shouldRestoreSystem(remainingConnectionCount: 0)
        )
    }

    func testUnchangedTargetUsesHeartbeatsAndPeriodicReassertion() {
        let start = Date(timeIntervalSince1970: 1_000)
        var cadence = FanTargetWriteCadence(reassertionInterval: 30)

        XCTAssertTrue(cadence.shouldWrite(
            fanIndex: 0,
            targetRPM: 4_000,
            didEnterManualMode: false,
            now: start
        ))
        cadence.recordWrite(fanIndex: 0, targetRPM: 4_000, at: start)

        XCTAssertFalse(cadence.shouldWrite(
            fanIndex: 0,
            targetRPM: 4_000,
            didEnterManualMode: false,
            now: start.addingTimeInterval(29.9)
        ))
        XCTAssertTrue(cadence.shouldWrite(
            fanIndex: 0,
            targetRPM: 4_000,
            didEnterManualMode: false,
            now: start.addingTimeInterval(30)
        ))
        XCTAssertTrue(cadence.shouldWrite(
            fanIndex: 0,
            targetRPM: 4_100,
            didEnterManualMode: false,
            now: start.addingTimeInterval(1)
        ))
        XCTAssertTrue(cadence.shouldWrite(
            fanIndex: 0,
            targetRPM: 4_000,
            didEnterManualMode: true,
            now: start.addingTimeInterval(1)
        ))

        cadence.clear(fanIndex: 0)
        XCTAssertTrue(cadence.shouldWrite(
            fanIndex: 0,
            targetRPM: 4_000,
            didEnterManualMode: false,
            now: start.addingTimeInterval(1)
        ))
    }

    func testHardwareDeadlineAllowsFirmwareAcquisitionWhileHealthChecksStayFast() {
        XCTAssertGreaterThan(FanControlTiming.xpcRequestTimeout, FanControlTiming.manualAcquisitionTimeout)
        XCTAssertLessThan(FanControlTiming.helperHealthCheckTimeout, FanControlTiming.watchdogTimeout)
        XCTAssertLessThan(FanControlTiming.heartbeatInterval, FanControlTiming.watchdogTimeout)
    }

    func testHelperResetReassertsPreviouslyCachedTargetsForEveryFan() {
        var cadence = FanTargetWriteCadence()
        for index in 0..<2 {
            cadence.recordWrite(fanIndex: index, targetRPM: 4_000)
            XCTAssertFalse(cadence.shouldWrite(
                fanIndex: index, targetRPM: 4_000, didEnterManualMode: false
            ))
        }
        cadence.clearAll()
        for index in 0..<2 {
            XCTAssertTrue(cadence.shouldWrite(
                fanIndex: index, targetRPM: 4_000, didEnterManualMode: false
            ))
        }
    }
}
