import Foundation
@testable import Eirlo

@MainActor
final class TestHardwareGateway: HardwareGateway {
    struct Command: Equatable {
        let fanID: String
        let mode: FanModeKind
        let targetRPM: Int?
    }

    let sourceDescription = "Test hardware"
    var controlAccess = HardwareControlAccess.enabled
    var snapshot: ThermalSnapshot
    var commands: [Command] = []
    var didRestoreAutomatic = false
    var readError: (any Error)?
    var fanReadError: (any Error)?
    var setError: (any Error)?
    var setErrorFanID: String?
    var accessError: (any Error)?
    var setFanDelay: Duration?
    var temperatureReadDelay: Duration?
    var fanTelemetryReadDelay: Duration?
    var restoreDelay: Duration?
    var restorationSucceeds = true
    var refreshCapturedAtOnRead = false
    private(set) var accessRequestCount = 0
    private(set) var backgroundServiceInstallCount = 0
    private(set) var readCount = 0
    private(set) var fanReadCount = 0
    private(set) var setFanAttemptCount = 0
    private(set) var restoreCount = 0
    private(set) var temperatureReadScopes: [TemperatureReadScope] = []
    private(set) var temperatureHistoryRecording: [Bool] = []
    private(set) var lastHistoryRetentionCount: Int?

    init(snapshot: ThermalSnapshot = .fixture) {
        self.snapshot = snapshot
    }

    func readTemperatures(
        scope: TemperatureReadScope,
        recordHistory: Bool
    ) async throws -> TemperatureSnapshot {
        readCount += 1
        temperatureReadScopes.append(scope)
        temperatureHistoryRecording.append(recordHistory)
        if let temperatureReadDelay { try await Task.sleep(for: temperatureReadDelay) }
        if let readError { throw readError }
        if refreshCapturedAtOnRead {
            snapshot.capturedAt = .now
            for index in snapshot.sensors.indices where !snapshot.sensors[index].isStale {
                snapshot.sensors[index].sampledAt = snapshot.capturedAt
            }
        }
        return TemperatureSnapshot(
            sensors: snapshot.sensors.filter {
                scope.includes(sensorID: $0.id, category: $0.category)
            },
            capturedAt: snapshot.capturedAt
        )
    }

    func readFanTelemetry() async throws -> FanTelemetrySnapshot {
        fanReadCount += 1
        if let fanTelemetryReadDelay { try await Task.sleep(for: fanTelemetryReadDelay) }
        if let fanReadError { throw fanReadError }
        return FanTelemetrySnapshot(fans: snapshot.fans, capturedAt: snapshot.capturedAt)
    }

    func trimTemperatureHistory(keepingLast count: Int) async {
        lastHistoryRetentionCount = count
        for index in snapshot.sensors.indices where snapshot.sensors[index].history.count > count {
            snapshot.sensors[index].history = Array(snapshot.sensors[index].history.suffix(count))
        }
    }

    func setFan(id: String, command: FanCommand) async throws {
        setFanAttemptCount += 1
        if let setFanDelay {
            try? await Task.sleep(for: setFanDelay)
        }
        if let setError, setErrorFanID == nil || setErrorFanID == id { throw setError }
        commands.append(Command(fanID: id, mode: command.mode, targetRPM: command.targetRPM))
        guard let index = snapshot.fans.firstIndex(where: { $0.id == id }) else {
            throw HardwareGatewayError.fanNotFound(id)
        }
        snapshot.fans[index].mode = command.mode
        if let targetRPM = command.targetRPM { snapshot.fans[index].targetRPM = targetRPM }
    }

    @discardableResult
    func restoreAutomaticControl() async -> Bool {
        restoreCount += 1
        if let restoreDelay { try? await Task.sleep(for: restoreDelay) }
        didRestoreAutomatic = true
        guard restorationSucceeds else { return false }
        for index in snapshot.fans.indices {
            snapshot.fans[index].mode = .automatic
        }
        return true
    }

    func installBackgroundService() async throws {
        backgroundServiceInstallCount += 1
    }

    func requestControlAccess() async throws {
        accessRequestCount += 1
        if let accessError { throw accessError }
    }
}

extension ThermalSnapshot {
    static var fixture: ThermalSnapshot {
        ThermalSnapshot(
            sensors: [
                Sensor(id: "cpu-package", name: "CPU package", category: .cpu, temperature: 60, history: [55, 58, 60].map { TemperatureSample(value: Double($0)) }),
                Sensor(id: "gpu", name: "GPU", category: .gpu, temperature: 48, history: [45, 47, 48].map { TemperatureSample(value: Double($0)) })
            ],
            fans: [
                Fan(id: "fan-left", name: "Left fan", minimumRPM: 1_700, maximumRPM: 6_500, currentRPM: 2_100, targetRPM: 2_100, mode: .automatic)
            ],
            capturedAt: .now
        )
    }
}
