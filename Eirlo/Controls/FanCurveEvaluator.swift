import Foundation

struct FanCurveEvaluator {
    func demand(
        for curve: FanCurve,
        readings: [ThermalSource: [ThermalReading]],
        minimumRPM: Int
    ) -> (reading: ThermalReading, rpm: Int)? {
        let monitored = curve.temperatureSources.flatMap { readings[$0, default: []] }
        if !curve.usesSensorThresholds {
            return monitored.map { ($0, targetRPM(for: $0.temperature, curve: curve)) }
                .max { $0.1 < $1.1 }
        }

        let hottestBySource = readings.compactMapValues { $0.max { $0.temperature < $1.temperature } }
        let reached = curve.points.compactMap { point -> (ThermalReading, Int)? in
            guard let reading = hottestBySource[curve.source(for: point)],
                  reading.temperature >= point.temperature else { return nil }
            return (reading, point.rpm)
        }
        return reached.max { $0.1 < $1.1 }
            ?? monitored.max { $0.temperature < $1.temperature }.map { ($0, minimumRPM) }
    }

    func targetRPM(for temperature: Double, curve: FanCurve) -> Int {
        let points = curve.points.sorted { $0.temperature < $1.temperature }
        guard let first = points.first else { return 0 }
        guard temperature > first.temperature else { return first.rpm }
        guard let last = points.last, temperature < last.temperature else { return points.last?.rpm ?? 0 }

        for pair in zip(points, points.dropFirst()) {
            let lower = pair.0
            let upper = pair.1
            guard temperature <= upper.temperature else { continue }
            let span = max(0.1, upper.temperature - lower.temperature)
            let progress = (temperature - lower.temperature) / span
            return Int((Double(lower.rpm) + Double(upper.rpm - lower.rpm) * progress).rounded())
        }
        return last.rpm
    }
}
