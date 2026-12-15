import Foundation
import OSLog
import SMCFanKit
import SMCKit

struct HelperFanHardwareDescriptor {
    let minimumRPM: Float
    let maximumRPM: Float
    let targetDataSize: UInt32
}

// The process recovery fixture substitutes file-backed SMC keys at this boundary.
protocol HelperFanHardware: AnyObject {
    var modeKeyFormat: String { get }
    var ftstAvailable: Bool { get }
    func readKey(_ key: String) throws -> (bytes: [UInt8], size: UInt32)
    func writeKey(_ key: String, bytes: [UInt8]) throws
    func resetFanControl() throws
}

extension HelperFanHardware {
    func acquireManualControl(index: Int, serviceWatchdog: () throws -> Void) throws -> Bool {
        let modeKey = SMCFanKey.key(modeKeyFormat, fan: index)
        let unlock: (() throws -> Void)? = ftstAvailable
            ? {
                do { try self.writeKey(SMCFanKey.forceTest, bytes: [1]) }
                catch {
                    let unlockState = (try? self.readKey(SMCFanKey.forceTest))?.0.first
                    guard unlockState == 1 else { throw error }
                }
            } : nil
        let startedAt = ProcessInfo.processInfo.systemUptime
        var lastMode: UInt8?
        let changed = try FanModeHandoff.acquire(
            readMode: {
                let mode = (try? readKey(modeKey))?.0.first
                if lastMode == 3, mode == 0 {
                    let elapsed = ProcessInfo.processInfo.systemUptime - startedAt
                    helperLog.notice("Firmware released System mode fan=\(index) elapsed=\(elapsed, format: .fixed(precision: 3))s")
                }
                lastMode = mode
                return mode
            },
            writeManual: { try writeKey(modeKey, bytes: [1]) },
            unlock: unlock,
            serviceWatchdog: serviceWatchdog
        )
        if changed {
            let elapsed = ProcessInfo.processInfo.systemUptime - startedAt
            helperLog.notice("Firmware confirmed manual mode fan=\(index) elapsed=\(elapsed, format: .fixed(precision: 3))s")
        }
        return changed
    }
}

final class SMCFanHardware: HelperFanHardware {
    private let controller: FanController

    var modeKeyFormat: String { controller.config.modeKeyFormat }
    var ftstAvailable: Bool { controller.config.ftstAvailable }

    init() throws {
        controller = FanController(connection: try SMCConnection())
    }

    func readKey(_ key: String) throws -> (bytes: [UInt8], size: UInt32) {
        try controller.connection.readKey(key)
    }

    func writeKey(_ key: String, bytes: [UInt8]) throws {
        try controller.connection.writeKey(key, bytes: bytes)
    }

    func resetFanControl() throws { try controller.resetFanControl() }
}

func helperFailureMessage(for error: any Error) -> String {
    if let handoffError = error as? FanModeHandoffError, case .timedOut = handoffError {
        return EirloFanHelperFailureCode.message(
            for: .manualModeTimedOut, detail: error.localizedDescription
        )
    }
    if let smcError = error as? SMCError, case .timeout = smcError {
        return EirloFanHelperFailureCode.message(
            for: .manualModeTimedOut, detail: error.localizedDescription
        )
    }
    return error.localizedDescription
}
