import Foundation
import SMCFanKit
import SMCKit

actor SMCFanTelemetryReader {
    private struct FanDescriptor {
        let minimumRPM: Float
        let maximumRPM: Float
    }

    private var connection: SMCConnection?
    private var hardwareConfig: SMCHardwareConfig?
    private var keyReader = CachedSMCReader()
    private var fanCount: Int?
    private var fanDescriptors: [Int: FanDescriptor] = [:]

    func read(commandedModes: [String: FanModeKind]) throws -> FanTelemetrySnapshot {
        do {
            return try readUsingConnectedSMC(commandedModes: commandedModes)
        } catch {
            resetSMCConnection()
            throw error
        }
    }

    private func readUsingConnectedSMC(
        commandedModes: [String: FanModeKind]
    ) throws -> FanTelemetrySnapshot {
        let capturedAt = Date.now
        let connection = try connectedSMC()
        let count = try resolvedFanCount(connection: connection)
        guard count <= 16 else {
            throw HardwareGatewayError.fanTelemetryUnavailable
        }

        let fans = try (0..<count).map { index in
            let actual = try fanValue(index, key: SMCFanKey.actual, connection: connection)
            let target = try fanValue(index, key: SMCFanKey.target, connection: connection)
            let descriptor = try fanDescriptor(index: index, connection: connection)

            let id = "fan-\(index)"
            let hardwareMode = try readMode(index, connection: connection)
            let mode = hardwareMode == .automatic ? .automatic : (commandedModes[id] ?? .fixed)
            let currentRPM = Int(actual.rounded())
            let reportedTarget = Int(target.rounded())
            return Fan(
                id: id,
                name: fanName(index: index, count: count),
                minimumRPM: Int(descriptor.minimumRPM.rounded()),
                maximumRPM: Int(descriptor.maximumRPM.rounded()),
                currentRPM: currentRPM,
                targetRPM: reportedTarget > 0 ? reportedTarget : currentRPM,
                mode: mode
            )
        }
        return FanTelemetrySnapshot(fans: fans, capturedAt: capturedAt)
    }

    private func resolvedFanCount(connection: SMCConnection) throws -> Int {
        if let fanCount { return fanCount }
        let (countBytes, _) = try keyReader.readKey(SMCFanKey.count, connection: connection)
        let count = Int(countBytes.first ?? 0)
        fanCount = count
        return count
    }

    private func fanDescriptor(
        index: Int,
        connection: SMCConnection
    ) throws -> FanDescriptor {
        if let descriptor = fanDescriptors[index] { return descriptor }
        let minimum = try fanValue(index, key: SMCFanKey.minimum, connection: connection)
        let maximum = try fanValue(index, key: SMCFanKey.maximum, connection: connection)
        guard maximum > minimum else {
            throw HardwareGatewayError.fanTelemetryUnavailable
        }
        let descriptor = FanDescriptor(minimumRPM: minimum, maximumRPM: maximum)
        fanDescriptors[index] = descriptor
        return descriptor
    }

    private func connectedSMC() throws -> SMCConnection {
        if let connection { return connection }
        let newConnection = try SMCConnection()
        connection = newConnection
        hardwareConfig = SMCHardwareConfig.detectHardwareKeys(connection: newConnection)
        return newConnection
    }

    private func resetSMCConnection() {
        connection = nil
        hardwareConfig = nil
        keyReader = CachedSMCReader()
        fanCount = nil
        fanDescriptors.removeAll(keepingCapacity: true)
    }

    private func readMode(_ index: Int, connection: SMCConnection) throws -> FanModeKind {
        guard let hardwareConfig else { return .automatic }
        let key = SMCFanKey.key(hardwareConfig.modeKeyFormat, fan: index)
        let (bytes, _) = try keyReader.readKey(key, connection: connection)
        return bytes.first == 1 ? .fixed : .automatic
    }

    private func fanValue(_ index: Int, key: String, connection: SMCConnection) throws -> Float {
        let (bytes, size) = try keyReader.readKey(
            SMCFanKey.key(key, fan: index),
            connection: connection
        )
        return SMCDataFormat.float(from: bytes, size: size)
    }

    private func fanName(index: Int, count: Int) -> String {
        if count == 1 { return "Fan" }
        if count == 2 { return index == 0 ? "Left fan" : "Right fan" }
        return "Fan \(index + 1)"
    }
}
