import Foundation

struct FanCurveValidator {
    func normalized(_ curve: FanCurve, for fan: Fan) -> FanCurve {
        normalized(curve, in: fan.rpmRange)
    }

    func normalized(_ curve: FanCurve, in rpmRange: ClosedRange<Int>) -> FanCurve {
        var normalized = curve.resolved(in: rpmRange)
        let points = normalized.points.isEmpty ? FanCurve.balanced.resolved(in: rpmRange).points : normalized.points
        let sorted = points.sorted { $0.temperature < $1.temperature }
        if curve.usesSensorThresholds {
            normalized.points = sorted.map { point in
                var clamped = point
                clamped.temperature = min(110, max(20, point.temperature))
                clamped.rpm = min(rpmRange.upperBound, max(rpmRange.lowerBound, point.rpm))
                return clamped
            }
            return normalized
        }
        var lastTemperature = 19.0
        var lastRPM = rpmRange.lowerBound
        normalized.points = sorted.map { point -> FanCurvePoint in
            let temperature = min(110, max(lastTemperature + 1, point.temperature))
            let rpm = max(lastRPM, min(point.rpm, rpmRange.upperBound))
            lastTemperature = temperature
            lastRPM = rpm
            return FanCurvePoint(id: point.id, temperature: temperature, rpm: rpm)
        }
        return normalized
    }
}
