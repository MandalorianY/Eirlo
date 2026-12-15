import Charts
import SwiftUI

struct CurrentCurveTargetOverlay: View {
    @Environment(DashboardController.self) private var controller
    @AppStorage(AppPreferenceKey.temperatureUnit) private var temperatureUnit = TemperatureUnit.celsius
    let curve: FanCurve
    let rpmRange: ClosedRange<Int>
    let temperatureRange: ClosedRange<Double>
    let proxy: ChartProxy
    let plotFrame: CGRect
    let colors: [ThermalSource: Color]

    var body: some View {
        let markers = markers(for: CurveSensorReading.values(
            for: curve.temperatureSources, colors: colors, controller: controller
        ))
        if let leader = markers.max(by: { $0.temperature < $1.temperature }) {
            Path { path in
                path.move(to: CGPoint(x: leader.position.x, y: plotFrame.minY))
                path.addLine(to: CGPoint(x: leader.position.x, y: plotFrame.maxY))
            }
            .stroke(leader.sensor.color.opacity(0.6), style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
            .accessibilityHidden(true)
        }

        ForEach(Array(markers.enumerated()), id: \.element.sensor.id) { index, marker in
            let overlapCount = markers.prefix(index).count { other in
                hypot(marker.position.x - other.position.x, marker.position.y - other.position.y) < 10
            }
            let diameter = CGFloat(11 + overlapCount * 6)
            Circle()
                .fill(overlapCount == 0 ? marker.sensor.color : .clear)
                .overlay {
                    Circle().strokeBorder(
                        overlapCount == 0 ? .white.opacity(0.85) : marker.sensor.color,
                        lineWidth: overlapCount == 0 ? 1 : 2
                    )
                }
                .frame(width: diameter, height: diameter)
                .position(marker.position)
                .accessibilityLabel("\(marker.sensor.name) cooling target")
                .accessibilityValue(
                    "\(temperatureUnit.accessibilityValue(marker.temperature)), \(marker.targetRPM.formatted()) RPM"
                )
                .accessibilityIdentifier("curve.liveDot.\(marker.sensor.id)")
        }
    }

    private struct Marker {
        let sensor: CurveSensorReading
        let position: CGPoint
        let temperature: Double
        let targetRPM: Int
    }

    private func markers(for sensors: [CurveSensorReading]) -> [Marker] {
        guard let first = curve.points.min(by: { $0.temperature < $1.temperature }),
              let last = curve.points.max(by: { $0.temperature < $1.temperature }) else { return [] }
        let start = min(max(first.temperature, temperatureRange.lowerBound), temperatureRange.upperBound)
        let end = min(max(last.temperature, start), temperatureRange.upperBound)

        return sensors.compactMap { sensor in
            guard let temperature = sensor.temperature else { return nil }
            let plotTemperature = min(max(temperature, start), end)
            let target = controller.evaluator.targetRPM(for: plotTemperature, curve: curve)
            let rpm = min(max(target, rpmRange.lowerBound), rpmRange.upperBound)
            guard let x = proxy.position(forX: plotTemperature), let y = proxy.position(forY: rpm) else { return nil }
            return Marker(
                sensor: sensor,
                position: CGPoint(x: plotFrame.minX + x, y: plotFrame.minY + y),
                temperature: temperature,
                targetRPM: rpm
            )
        }
    }
}

struct CurveSensorLegend: View {
    @Environment(DashboardController.self) private var controller
    @AppStorage(AppPreferenceKey.temperatureUnit) private var temperatureUnit = TemperatureUnit.celsius
    let sources: [ThermalSource]
    let usesSensorThresholds: Bool
    let colors: [ThermalSource: Color]

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 16) {
                ForEach(CurveSensorReading.values(
                    for: sources, usesSourceNames: usesSensorThresholds, colors: colors, controller: controller
                )) { sensor in
                    HStack(spacing: 6) {
                        Circle()
                            .fill(sensor.color)
                            .frame(width: 7, height: 7)
                            .accessibilityHidden(true)
                        Text(sensor.name)
                            .foregroundStyle(.secondary)
                            .accessibilityIdentifier("curve.liveSensor.\(sensor.id)")
                        if let temperature = sensor.temperature {
                            Text(temperatureUnit.formatted(temperature, includesUnit: true))
                                .fontWeight(.semibold)
                                .monospacedDigit()
                                .accessibilityLabel(temperatureUnit.accessibilityValue(temperature))
                        } else {
                            Text("Unavailable")
                                .foregroundStyle(.secondary)
                        }
                    }
                    .fixedSize()
                }
            }
            .font(.caption)
        }
        .scrollBounceBehavior(.basedOnSize)
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Live sensor readings")
    }
}

private struct CurveSensorReading: Identifiable {
    let id: String
    let name: String
    let color: Color
    let temperature: Double?

    @MainActor
    static func values(
        for sources: [ThermalSource], usesSourceNames: Bool = false,
        colors: [ThermalSource: Color], controller: DashboardController
    ) -> [Self] {
        let sensors = controller.telemetry.sensors.filter { !$0.isStale }
        return sources.map { source in
            let reading = controller.sourceResolver.preview(for: source, in: sensors)
            let title = controller.menuTemperatureTitle(for: source)
            return Self(
                id: source.id,
                name: usesSourceNames || source == .smart ? title : reading?.name ?? title,
                color: colors[source, default: .cyan],
                temperature: reading?.temperature
            )
        }
    }
}

enum CurveSensorColors {
    private static let colors: [Color] = [.pink, .blue, .yellow, .teal, .red, .indigo, .green]

    static func palette(for sources: [ThermalSource]) -> [ThermalSource: Color] {
        var palette: [ThermalSource: Color] = [
            .smart: .cyan,
            .cpu: EirloTheme.color(named: SensorCategory.cpu.tintName),
            .gpu: EirloTheme.color(named: SensorCategory.gpu.tintName),
            .hottest: .mint
        ]
        let specificSensors = Set(sources).filter { palette[$0] == nil }.sorted { $0.id < $1.id }
        for (index, source) in specificSensors.enumerated() {
            let hue = (Double(index) * 0.618).truncatingRemainder(dividingBy: 1)
            palette[source] = colors.indices.contains(index) ? colors[index]
                : Color(hue: hue, saturation: 0.68, brightness: 0.86)
        }
        return palette
    }
}
