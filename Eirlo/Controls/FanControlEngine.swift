import Foundation

struct FanControlConfiguration: Equatable, Sendable {
    var temperatureHysteresis = 2.0
    var risingSmoothing = 0.65
    var fallingSmoothing = 0.2
    var rampDownRPMPerSecond = 1_000.0
    var rpmDeadband = 50
}

struct FanControlDecision: Equatable, Sendable {
    let fanID: String
    let controllingSource: String
    let temperature: Double
    let curveTargetRPM: Int
    let targetRPM: Int
    let isEmergency: Bool

}

struct FanControlEngine {
    private struct State {
        var filteredTemperatures: [String: Double] = [:]
        var acceptedTemperatures: [String: Double] = [:]
        var lastTargetRPM: Int?
        var updatedAt: Date?
        var emergencyLatched = false
    }

    let resolver: ThermalSourceResolver
    let evaluator: FanCurveEvaluator
    let safetyPolicy: FanSafetyPolicy
    let configuration: FanControlConfiguration
    private var states: [String: State] = [:]

    init(
        resolver: ThermalSourceResolver = ThermalSourceResolver(),
        evaluator: FanCurveEvaluator = FanCurveEvaluator(),
        safetyPolicy: FanSafetyPolicy = FanSafetyPolicy(),
        configuration: FanControlConfiguration = FanControlConfiguration()
    ) {
        self.resolver = resolver
        self.evaluator = evaluator
        self.safetyPolicy = safetyPolicy
        self.configuration = configuration
    }

    mutating func evaluate(
        snapshot: ThermalSnapshot,
        fan: Fan,
        curve: FanCurve,
        allowsEmergencyRecovery: Bool = true,
        now: Date = .now
    ) -> FanControlDecision? {
        guard safetyPolicy.canControl(snapshot: snapshot, now: now) else { return nil }
        var freshSnapshot = snapshot
        freshSnapshot.sensors = snapshot.sensors.filter { safetyPolicy.isFresh($0, now: now) }
        guard var readings = resolver.readings(for: curve.temperatureSources, in: freshSnapshot.sensors) else {
            return nil
        }

        var state = states[fan.id] ?? State()
        let resolvedCurve = curve.resolved(in: fan.rpmRange)
        // Thresholds activate at the measured temperature. RPM changes still use the existing ramp and deadband.
        if !curve.usesSensorThresholds {
            var stabilizedByID: [String: ThermalReading] = [:]
            readings = readings.mapValues { sourceReadings in
                sourceReadings.map { reading in
                    if let stabilized = stabilizedByID[reading.id] { return stabilized }
                    let temperature = stabilizedTemperature(for: reading, state: &state)
                    let stabilized = ThermalReading(id: reading.id, name: reading.name, temperature: temperature)
                    stabilizedByID[reading.id] = stabilized
                    return stabilized
                }
            }
        }
        guard let winner = evaluator.demand(for: resolvedCurve, readings: readings, minimumRPM: fan.minimumRPM) else {
            return nil
        }

        let hottest = resolver.hottestTemperature(in: freshSnapshot) ?? 0
        let emergency = safetyPolicy.shouldUseEmergencyTarget(
            isLatched: state.emergencyLatched,
            hottestTemperature: hottest,
            allowsRecovery: allowsEmergencyRecovery
        )
        state.emergencyLatched = emergency
        let curveTarget = fan.clamped(winner.rpm)
        let target = emergency
            ? fan.maximumRPM
            : controlledTarget(curveTarget, fan: fan, state: &state, now: now)
        state.lastTargetRPM = target
        state.updatedAt = now
        states[fan.id] = state

        return FanControlDecision(
            fanID: fan.id,
            controllingSource: winner.reading.name,
            temperature: winner.reading.temperature,
            curveTargetRPM: curveTarget,
            targetRPM: target,
            isEmergency: emergency
        )
    }

    mutating func reset(fanID: String) {
        states[fanID] = nil
    }

    mutating func latchEmergency(fanID: String) {
        states[fanID, default: State()].emergencyLatched = true
    }

    func isEmergencyLatched(fanID: String) -> Bool {
        states[fanID]?.emergencyLatched == true
    }

    private func stabilizedTemperature(for reading: ThermalReading, state: inout State) -> Double {
        let previousFiltered = state.filteredTemperatures[reading.id] ?? reading.temperature
        let alpha = reading.temperature >= previousFiltered
            ? configuration.risingSmoothing
            : configuration.fallingSmoothing
        let filtered = previousFiltered + alpha * (reading.temperature - previousFiltered)
        state.filteredTemperatures[reading.id] = filtered

        let previousAccepted = state.acceptedTemperatures[reading.id] ?? filtered
        let accepted = abs(filtered - previousAccepted) >= configuration.temperatureHysteresis
            ? filtered
            : previousAccepted
        state.acceptedTemperatures[reading.id] = accepted
        return accepted
    }

    private func controlledTarget(_ requested: Int, fan: Fan, state: inout State, now: Date) -> Int {
        let previous = state.lastTargetRPM ?? fan.currentRPM
        let clampedRequest = fan.clamped(requested)
        guard abs(clampedRequest - previous) >= configuration.rpmDeadband else {
            return previous
        }
        guard clampedRequest < previous else { return clampedRequest }

        let elapsed = state.updatedAt.map { max(0.1, min(5, now.timeIntervalSince($0))) } ?? 1
        let limit = configuration.rampDownRPMPerSecond * elapsed
        return max(clampedRequest, previous - Int(limit.rounded()))
    }
}
