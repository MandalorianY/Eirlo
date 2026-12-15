import Foundation

struct FanCurvePoint: Identifiable, Hashable, Sendable {
    var id = UUID()
    var temperature: Double
    var rpm: Int
    var source: ThermalSource? = nil
}

struct FanCurve: Hashable, Sendable {
    var source: ThermalSource
    var points: [FanCurvePoint]
    var referenceRPMRange: ClosedRange<Int>? = nil
    var additionalSensorIDs: [String] = []
    var additionalPointSources: [ThermalSource] = []

    var usesSensorThresholds: Bool { points.contains { $0.source != nil } }

    func source(for point: FanCurvePoint) -> ThermalSource { point.source ?? source }

    var sensorSlots: [ThermalSource] {
        var seen: Set<ThermalSource> = []
        return ([source] + additionalPointSources + points.compactMap(\.source))
            .filter { seen.insert($0).inserted }
    }

    mutating func replaceSensor(_ current: ThermalSource, with replacement: ThermalSource) {
        var slots = sensorSlots
        guard !slots.contains(replacement), let index = slots.firstIndex(of: current) else { return }
        slots[index] = replacement
        source = slots[0]
        additionalPointSources = Array(slots.dropFirst())
        for index in points.indices where points[index].source == current {
            points[index].source = replacement
        }
    }

    mutating func removeSensor(_ sensor: ThermalSource) {
        var slots = sensorSlots
        guard slots.count > 1, let index = slots.firstIndex(of: sensor) else { return }
        slots.remove(at: index)
        source = slots[0]
        additionalPointSources = Array(slots.dropFirst())
        if case .sensor(let id) = sensor {
            additionalSensorIDs.removeAll { $0 == id }
        }
        for index in points.indices where points[index].source == sensor {
            points[index].source = source
        }
    }

    mutating func assignSensor(_ sensor: ThermalSource, to pointID: FanCurvePoint.ID) {
        guard let selected = points.firstIndex(where: { $0.id == pointID }) else { return }
        for index in points.indices where points[index].source == nil {
            points[index].source = source
        }
        points[selected].source = sensor
    }

    var temperatureSources: [ThermalSource] {
        let sources = usesSensorThresholds
            ? points.map { source(for: $0) }
            : [source] + additionalSensorIDs.map(ThermalSource.sensor)
        var seen: Set<ThermalSource> = []
        return sources.filter { seen.insert($0).inserted }
    }

    private static let builtInRPMRange = 1_800...6_400

    static let balanced = FanCurve(
        source: .smart,
        points: [
            FanCurvePoint(temperature: 40, rpm: 1_800),
            FanCurvePoint(temperature: 58, rpm: 2_800),
            FanCurvePoint(temperature: 72, rpm: 4_200),
            FanCurvePoint(temperature: 88, rpm: 6_200)
        ],
        referenceRPMRange: builtInRPMRange
    )

    static let performance = FanCurve(
        source: .smart,
        points: [
            FanCurvePoint(temperature: 38, rpm: 2_000),
            FanCurvePoint(temperature: 52, rpm: 3_000),
            FanCurvePoint(temperature: 66, rpm: 4_800),
            FanCurvePoint(temperature: 82, rpm: 6_400)
        ],
        referenceRPMRange: builtInRPMRange
    )

    func resolved(in rpmRange: ClosedRange<Int>) -> FanCurve {
        guard let referenceRPMRange else { return self }
        var resolved = self
        resolved.referenceRPMRange = nil
        let referenceSpan = Double(referenceRPMRange.upperBound) - Double(referenceRPMRange.lowerBound)
        guard referenceSpan > 0, referenceRPMRange != rpmRange else {
            return resolved
        }
        let span = rpmRange.upperBound - rpmRange.lowerBound
        resolved.points = points.map { point in
            let rpm = min(max(point.rpm, referenceRPMRange.lowerBound), referenceRPMRange.upperBound)
            let fraction = (Double(rpm) - Double(referenceRPMRange.lowerBound)) / referenceSpan
            return FanCurvePoint(
                id: point.id,
                temperature: point.temperature,
                rpm: rpmRange.lowerBound + Int((fraction * Double(span)).rounded()),
                source: point.source
            )
        }
        return resolved
    }
}

struct FanProfile: Identifiable, Hashable, Sendable {
    var id: String { fanID }
    let fanID: String
    var mode: FanModeKind
    var fixedRPM: Int
    var curve: FanCurve
    var sourcePresetID: UUID? = nil

    var temperatureSources: [ThermalSource] {
        switch mode {
        case .automatic: []
        case .fixed: [.smart]
        case .curve: curve.temperatureSources
        }
    }
}
