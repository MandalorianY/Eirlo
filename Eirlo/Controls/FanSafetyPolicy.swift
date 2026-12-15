import Foundation

struct FanSafetyPolicy {
    static let temperatureLossGracePeriod: Duration = .seconds(10)

    let emergencyTemperature: Double
    let emergencyRecoveryTemperature: Double
    let maximumSnapshotAge: TimeInterval
    let validTemperatureRange: ClosedRange<Double>

    init(
        emergencyTemperature: Double = 95,
        emergencyRecoveryTemperature: Double = 90,
        maximumSnapshotAge: TimeInterval = 3,
        validTemperatureRange: ClosedRange<Double> = 1...115
    ) {
        self.emergencyTemperature = emergencyTemperature
        self.emergencyRecoveryTemperature = min(emergencyRecoveryTemperature, emergencyTemperature)
        self.maximumSnapshotAge = maximumSnapshotAge
        self.validTemperatureRange = validTemperatureRange
    }

    func canControl(snapshot: ThermalSnapshot, now: Date = .now) -> Bool {
        isFresh(snapshot.capturedAt, now: now)
            && snapshot.sensors.contains { isFresh($0, now: now) }
    }

    func isFresh(_ sensor: Sensor, now: Date) -> Bool {
        !sensor.isStale && isFresh(sensor.sampledAt, now: now)
            && validTemperatureRange.contains(sensor.temperature)
    }

    private func isFresh(_ date: Date, now: Date) -> Bool {
        let age = now.timeIntervalSince(date)
        return age >= -1 && age <= maximumSnapshotAge
    }

    func isEmergency(snapshot: ThermalSnapshot) -> Bool {
        snapshot.sensors.contains {
            validTemperatureRange.contains($0.temperature) && $0.temperature >= emergencyTemperature
        }
    }

    func shouldUseEmergencyTarget(
        isLatched: Bool,
        hottestTemperature: Double,
        allowsRecovery: Bool = true
    ) -> Bool {
        if isLatched {
            if !allowsRecovery { return true }
            return hottestTemperature > emergencyRecoveryTemperature
        }
        return hottestTemperature >= emergencyTemperature
    }
}
