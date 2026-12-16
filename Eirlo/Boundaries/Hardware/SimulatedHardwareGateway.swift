import Foundation

#if DEBUG
@MainActor
final class SimulatedHardwareGateway: HardwareGateway {
    let sourceDescription = "Simulation"
    private(set) var controlAccess: HardwareControlAccess
    private var tick = 0.0
    private var sensors: [Sensor]
    private var fans: [Fan]
    private let automaticFansAreStopped: Bool
    private let backgroundServiceStartupDelay: Duration
    private let manualControlDelay: Duration

    init(
        hasTwoFans: Bool = false,
        automaticFansAreStopped: Bool = false,
        controlAccess: HardwareControlAccess = .enabled,
        backgroundServiceStartupDelay: Duration = .zero,
        manualControlDelay: Duration = .zero
    ) {
        self.controlAccess = controlAccess
        self.automaticFansAreStopped = automaticFansAreStopped
        self.backgroundServiceStartupDelay = backgroundServiceStartupDelay
        self.manualControlDelay = manualControlDelay
        sensors = Self.makeSensors()
        fans = [
            Fan(id: "fan-0", name: hasTwoFans ? "Left fan" : "Fan", minimumRPM: 1_700, maximumRPM: 6_550, currentRPM: 2_140, targetRPM: 2_140, mode: .automatic)
        ]
        if hasTwoFans {
            fans.append(Fan(
                id: "fan-1", name: "Right fan", minimumRPM: 1_500, maximumRPM: 5_775,
                currentRPM: 1_880, targetRPM: 1_880, mode: .automatic
            ))
        }
    }

    func readTemperatures(
        scope: TemperatureReadScope,
        recordHistory: Bool
    ) async throws -> TemperatureSnapshot {
        tick += 0.22
        let capturedAt = Date.now
        let cpuLoad = 57 + sin(tick) * 8 + sin(tick * 0.31) * 4
        let updates: [Double] = [
            cpuLoad, cpuLoad - 3.2, cpuLoad + 1.5,
            51 + sin(tick * 0.72) * 5, 48 + sin(tick * 0.6) * 4,
            44 + sin(tick * 0.35) * 2, 35 + sin(tick * 0.15),
            39 + sin(tick * 0.24) * 2, 42 + sin(tick * 0.41) * 2
        ]
        for index in sensors.indices {
            sensors[index].temperature = updates[index]
            sensors[index].sampledAt = capturedAt
            if recordHistory {
                if sensors[index].history.count >= 36 {
                    sensors[index].history.removeFirst(sensors[index].history.count - 35)
                }
                sensors[index].history.append(
                    TemperatureSample(capturedAt: capturedAt, value: updates[index])
                )
            }
        }

        return TemperatureSnapshot(
            sensors: sensors.filter { scope.includes(sensorID: $0.id, category: $0.category) },
            capturedAt: capturedAt
        )
    }

    func readFanTelemetry() async throws -> FanTelemetrySnapshot {
        let cpuLoad = sensors.first?.temperature ?? 57
        for index in fans.indices {
            if automaticFansAreStopped, fans[index].mode == .automatic {
                fans[index].targetRPM = 0
                fans[index].currentRPM = 0
                continue
            }
            if fans[index].mode == .automatic {
                let fraction = max(0, min(1, (cpuLoad - 42) / 48))
                fans[index].targetRPM = fans[index].minimumRPM + Int(Double(fans[index].maximumRPM - fans[index].minimumRPM) * fraction)
            }
            let delta = fans[index].targetRPM - fans[index].currentRPM
            fans[index].currentRPM += min(180, max(-180, delta))
        }
        return FanTelemetrySnapshot(fans: fans, capturedAt: .now)
    }

    func trimTemperatureHistory(keepingLast count: Int) async {
        let retainedCount = max(1, count)
        for index in sensors.indices where sensors[index].history.count > retainedCount {
            sensors[index].history = Array(sensors[index].history.suffix(retainedCount))
        }
    }

    func setFan(id: String, command: FanCommand) async throws {
        guard let index = fans.firstIndex(where: { $0.id == id }) else {
            throw HardwareGatewayError.fanNotFound(id)
        }
        if manualControlDelay > .zero, fans[index].mode == .automatic, command.mode != .automatic {
            try await Task.sleep(for: manualControlDelay)
        }
        fans[index].mode = command.mode
        if let targetRPM = command.targetRPM {
            fans[index].targetRPM = fans[index].clamped(targetRPM)
        }
    }

    @discardableResult
    func restoreAutomaticControl() async -> Bool {
        for index in fans.indices {
            fans[index].mode = .automatic
        }
        return true
    }

    func installBackgroundService() async throws {
        if backgroundServiceStartupDelay > .zero {
            try await Task.sleep(for: backgroundServiceStartupDelay)
        }
    }

    func requestControlAccess() async throws {
        if controlAccess == .localHelperUnavailable {
            controlAccess = .requiresApproval
            throw HardwareGatewayError.helperApprovalRequired
        }
        controlAccess = .enabled
    }

    private static func makeSensors() -> [Sensor] {
        [
            Sensor(id: "cpu-package", name: "CPU package", category: .cpu, temperature: 57),
            Sensor(id: "cpu-performance", name: "Performance cores", category: .cpu, temperature: 54),
            Sensor(id: "cpu-efficiency", name: "Efficiency cores", category: .cpu, temperature: 58),
            Sensor(id: "gpu-cluster", name: "GPU cluster", category: .gpu, temperature: 51),
            Sensor(id: "unified-memory", name: "Unified memory", category: .memory, temperature: 48),
            Sensor(id: "power-manager", name: "Power manager", category: .system, temperature: 44),
            Sensor(id: "battery", name: "Battery", category: .battery, temperature: 35),
            Sensor(id: "ssd", name: "Internal SSD", category: .storage, temperature: 39),
            Sensor(id: "airport", name: "Wi-Fi proximity", category: .system, temperature: 42)
        ]
    }
}
#endif
