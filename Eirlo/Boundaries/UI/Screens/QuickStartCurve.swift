import Charts
import SwiftUI

/// Deliberately uses only an example curve, never a fan command or a saved preset.
struct QuickStartCurve: View {
    @AppStorage(AppPreferenceKey.temperatureUnit) private var unit = TemperatureUnit.celsius
    @Binding var temperature: Double
    @FocusState private var editingTemperature: Bool
    private let range = 40.0...88.0
    private let curve = FanCurve.balanced
    private let rpmRange = FanCurve.balanced.referenceRPMRange ?? 1_800...6_400

    var body: some View {
        let rpm = FanCurveEvaluator().targetRPM(for: temperature, curve: curve)
        let rpmSpan = max(1, rpmRange.upperBound - rpmRange.lowerBound)
        GuideHeading("Try a fan curve",
                     detail: String(localized: "Drag on the chart or move the slider to see how Balanced adjusts fan speed. This example won’t change your fan settings."))
        VStack(spacing: 8) {
            HStack(spacing: 10) {
                FanSpeedGauge(speedFraction: Double(rpm - rpmRange.lowerBound) / Double(rpmSpan))
                VStack(alignment: .leading, spacing: 3) {
                    Text("Balanced example").font(.headline)
                    Text("\(unit.formatted(temperature, includesUnit: true)) → \(rpm.formatted()) RPM")
                        .font(.subheadline.weight(.semibold).monospacedDigit())
                        .accessibilityIdentifier("guide.output")
                }
                Spacer()
            }
            Chart {
                ForEach(curve.points) { point in
                    AreaMark(
                        x: .value("Temperature", point.temperature),
                        yStart: .value("Minimum fan speed", rpmRange.lowerBound),
                        yEnd: .value("RPM", point.rpm)
                    )
                    .foregroundStyle(LinearGradient(
                        colors: [.cyan.opacity(0.32), .cyan.opacity(0.025)],
                        startPoint: .top, endPoint: .bottom
                    ))
                    LineMark(x: .value("Temperature", point.temperature), y: .value("RPM", point.rpm))
                        .foregroundStyle(.cyan)
                        .lineStyle(StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
                    PointMark(x: .value("Temperature", point.temperature), y: .value("RPM", point.rpm))
                        .foregroundStyle(.cyan)
                        .symbolSize(80)
                }
                RuleMark(x: .value("Temperature", temperature))
                    .lineStyle(StrokeStyle(dash: [4, 4]))
                    .foregroundStyle(.secondary)
                PointMark(x: .value("Temperature", temperature), y: .value("RPM", rpm))
                    .foregroundStyle(Color.primary)
                    .symbolSize(135)
            }
            .chartXAxis {
                AxisMarks(values: .stride(by: 10)) { _ in
                    AxisGridLine().foregroundStyle(.secondary.opacity(0.14))
                }
            }
            .chartYAxis {
                AxisMarks(values: .stride(by: 1_000)) { _ in
                    AxisGridLine().foregroundStyle(.secondary.opacity(0.18))
                }
            }
            .chartXScale(domain: range, range: .plotDimension(padding: 10))
            .chartYScale(domain: rpmRange, range: .plotDimension(padding: 9))
            .chartPlotStyle { plot in
                plot.background(.cyan.opacity(0.035), in: .rect(cornerRadius: 12))
            }
            .chartOverlay { proxy in
                GeometryReader { geometry in
                    if let anchor = proxy.plotFrame {
                        let plot = geometry[anchor]
                        Color.clear
                            .contentShape(.rect)
                            .gesture(DragGesture(minimumDistance: 0).onChanged { drag in
                                editingTemperature = true
                                let x = min(max(drag.location.x - plot.minX, 0), plot.width)
                                if let value: Double = proxy.value(atX: x) {
                                    temperature = min(max(value.rounded(), range.lowerBound), range.upperBound)
                                }
                            })
                    }
                }
            }
            .accessibilityHidden(true)
            Slider(value: Binding(
                get: { temperature },
                set: { temperature = $0.rounded() }
            ), in: range) {
                Text("Simulated temperature")
            } onEditingChanged: { editing in
                if editing { editingTemperature = true }
            }
            .labelsHidden()
            .focusable(interactions: .edit)
            .focused($editingTemperature)
            .onKeyPress(keys: [.leftArrow, .rightArrow]) { press in
                let delta = press.key == .rightArrow ? 1.0 : -1.0
                temperature = min(max(temperature + delta, range.lowerBound), range.upperBound)
                return .handled
            }
            .accessibilityValue("\(unit.accessibilityValue(temperature)), \(rpm) RPM")
            .accessibilityIdentifier("guide.temperature")
            HStack {
                Text(unit.formatted(range.lowerBound, includesUnit: true))
                Spacer()
                Text(unit.formatted(range.upperBound, includesUnit: true))
            }
            .font(.callout.monospacedDigit())
            .accessibilityHidden(true)
        }
        .frame(height: QuickStartGuide.previewHeight - 2 * EirloTheme.cardPadding)
        .cardSurface()

        Text("Create your own curve in Fan curves. To see this guide again, go to Settings → Quick start.")
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}
