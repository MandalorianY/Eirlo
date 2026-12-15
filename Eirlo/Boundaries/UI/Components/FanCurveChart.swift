import Charts
import SwiftUI

struct FanCurveChart: View {
    private static let temperatureRange = 30.0...105.0
    private static let referenceTemperature = 100.0
    private static let maximumPointCount = 25
    private static let pointEdgePadding: CGFloat = 10
    // Reserve space for the selected point label above the highest point.
    private static let minimumTopGap: CGFloat = 44

    @Environment(DashboardController.self) private var controller
    @AppStorage(AppPreferenceKey.temperatureUnit) private var temperatureUnit = TemperatureUnit.celsius
    @Binding var curve: FanCurve
    let rpmRange: ClosedRange<Int>
    let colors: [ThermalSource: Color]
    @Binding var selectedPointID: FanCurvePoint.ID?
    let canAddPoint: Bool
    let addPoint: () -> Void
    @State private var draggingPointID: FanCurvePoint.ID?
    @State private var plotHeight: CGFloat = 0
    @State private var dragTopPadding: CGFloat?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            CurveSensorLegend(
                sources: curve.temperatureSources, usesSensorThresholds: curve.usesSensorThresholds, colors: colors
            )

            HStack(spacing: 12) {
                if let point = curve.points.first(where: { $0.id == selectedPointID }) {
                    pointSensorPicker(for: point)
                } else {
                    Text("Select a point to change its sensor")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                pointControls
            }
            .frame(minHeight: 26)

            Chart {
                ForEach(sortedPoints) { point in
                    AreaMark(
                        x: .value("Temperature", point.temperature),
                        yStart: .value("Minimum fan speed", rpmRange.lowerBound),
                        yEnd: .value("Fan speed", point.rpm)
                    )
                    .interpolationMethod(.linear)
                    .foregroundStyle(curveFill)

                    LineMark(
                        x: .value("Temperature", point.temperature),
                        y: .value("Fan speed", point.rpm)
                    )
                    .interpolationMethod(.linear)
                    .foregroundStyle(.cyan)
                    .lineStyle(StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))

                    PointMark(
                        x: .value("Temperature", point.temperature),
                        y: .value("Fan speed", point.rpm)
                    )
                    .foregroundStyle(colors[curve.source(for: point), default: .cyan])
                    .symbolSize(point.id == selectedPointID ? 180 : 110)
                    .accessibilityLabel(point.id == selectedPointID ? "Selected curve point" : "Curve point")
                    .accessibilityValue(
                        "\(controller.title(for: curve.source(for: point))), \(temperatureUnit.accessibilityValue(point.temperature)), \(point.rpm.formatted()) RPM"
                    )
                    .annotation(position: .top, spacing: 8, overflowResolution: .init(x: .fit(to: .plot))) {
                        if point.id == selectedPointID {
                            Text(
                                pointTitle(point)
                            )
                            .font(.caption.bold())
                            .padding(.horizontal, 8)
                            .padding(.vertical, 5)
                            .background(.thickMaterial, in: Capsule())
                            .fixedSize()
                        }
                    }
                }
            }
            .chartXScale(
                domain: Self.temperatureRange,
                range: .plotDimension(padding: Self.pointEdgePadding)
            )
            .chartYScale(
                domain: rpmRange,
                range: .plotDimension(startPadding: Self.pointEdgePadding, endPadding: dragTopPadding ?? topPadding)
            )
            .chartXAxis {
                AxisMarks(preset: .aligned, values: xAxisValues) { value in
                    let temperature = value.as(Double.self)
                    let isReference = temperature == Self.referenceTemperature
                    let referenceColor = Color.red.mix(with: .primary, by: 0.25)
                    AxisGridLine(stroke: isReference ? StrokeStyle(lineWidth: 1.5, dash: [4, 3]) : nil)
                        .foregroundStyle(isReference ? referenceColor : Color.secondary.opacity(0.14))
                    AxisTick()
                    AxisValueLabel(centered: false, anchor: .top) {
                        if let temperature {
                            Text(temperatureUnit.formatted(temperature, includesUnit: true))
                                .foregroundStyle(isReference ? referenceColor : Color.secondary)
                                .fontWeight(isReference ? .semibold : nil)
                        }
                    }
                }
            }
            .chartYAxis {
                AxisMarks(position: .trailing, values: yAxisValues) { value in
                    AxisGridLine()
                        .foregroundStyle(.secondary.opacity(0.18))
                    AxisTick()
                    AxisValueLabel {
                        if let rpm = value.as(Int.self) {
                            Text(rpm.formatted())
                        }
                    }
                }
            }
            .chartYAxisLabel("Fan speed (RPM)", position: .trailing)
            .chartXAxisLabel("Temperature (\(temperatureUnit.symbol))", position: .bottom)
            .chartPlotStyle { plotArea in
                plotArea
                    .background(.cyan.opacity(0.035), in: .rect(cornerRadius: 12))
                    .clipShape(.rect(cornerRadius: 12))
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { plotHeight = $0 }
            }
            .chartOverlay { proxy in
                GeometryReader { geometry in
                    if !curve.usesSensorThresholds, let plotFrame = proxy.plotFrame {
                        CurrentCurveTargetOverlay(
                            curve: curve, rpmRange: rpmRange,
                            temperatureRange: Self.temperatureRange,
                            proxy: proxy, plotFrame: geometry[plotFrame], colors: colors
                        )
                        .allowsHitTesting(false)
                    }
                }
            }
            .chartGesture { proxy in
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        updateDrag(value, proxy: proxy)
                    }
                    .onEnded { _ in
                        draggingPointID = nil
                        dragTopPadding = nil
                    }
            }
            .frame(minHeight: 220, maxHeight: .infinity)
            .focusable()
            .focusEffectDisabled()
            .onMoveCommand { direction in
                switch direction {
                case .left: selectPoint(offset: -1)
                case .right: selectPoint(offset: 1)
                default: break
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Fan curve chart")
            .accessibilityHint("Drag a point to adjust it. Use the arrow keys to select a point.")
            .accessibilityAction(named: Text("Select previous point")) { selectPoint(offset: -1) }
            .accessibilityAction(named: Text("Select next point")) { selectPoint(offset: 1) }
        }
        .cardSurface()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("curve.chart")
    }

    private func selectPoint(offset: Int) {
        let points = sortedPoints
        guard !points.isEmpty else { return }
        let current = points.firstIndex { $0.id == selectedPointID } ?? (offset > 0 ? -1 : points.count)
        selectedPointID = points[max(0, min(points.count - 1, current + offset))].id
    }

    private func pointTitle(_ point: FanCurvePoint) -> String {
        let sensor = controller.menuTemperatureTitle(for: curve.source(for: point))
        let temperature = temperatureUnit.formatted(point.temperature, includesUnit: true)
        return String(localized: "\(sensor) · \(temperature) · \(point.rpm.formatted()) RPM")
    }

    private func pointSensorPicker(for point: FanCurvePoint) -> some View {
        let sources = curve.sensorSlots
        let source = curve.source(for: point)
        return HStack(spacing: 6) {
            Text("Point sensor")
                .font(.caption)
                .foregroundStyle(.secondary)

            SelectionMenu(
                title: "Point sensor",
                selection: Binding {
                    source
                } set: { replacement in
                    guard replacement != source else { return }
                    curve.assignSensor(replacement, to: point.id)
                },
                selectedTitle: controller.title(for: source)
            ) {
                ForEach(sources) { source in
                    Text(controller.title(for: source)).tag(source)
                }
            }
            .frame(width: 205)
            .disabled(sources.count == 1)
            .help(sources.count == 1 ? "Add another sensor above to use it for this point."
                : "Change the selected point’s sensor.")
            .accessibilityIdentifier("curve.pointSensor")
        }
    }

    private var pointControls: some View {
        HStack(spacing: 6) {
            Text("\(curve.points.count) of \(Self.maximumPointCount) points")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .padding(.trailing, 4)
                .accessibilityIdentifier("curve.pointCount")

            Button(action: removePoint) {
                Label {
                    Text("Remove point")
                } icon: {
                    Image(systemName: "plus")
                        .hidden()
                        .overlay {
                            Image(systemName: "minus")
                        }
                }
            }
                .disabled(curve.points.count <= 2 || !curve.points.contains { $0.id == selectedPointID })
                .help("Remove the selected point. Keep at least two points.")
                .accessibilityLabel("Remove point")
                .accessibilityValue("\(curve.points.count) points")
                .accessibilityIdentifier("curve.removePoint")

            Button("Add point", systemImage: "plus", action: addPoint)
                .disabled(!canAddPoint)
                .help(curve.points.count >= Self.maximumPointCount
                    ? "A curve can have up to \(Self.maximumPointCount) points. Remove a point to add another."
                    : "Add a curve point, then drag it to adjust.")
                .accessibilityLabel("Add point")
                .accessibilityValue("\(curve.points.count) points")
                .accessibilityIdentifier("curve.addPoint")
        }
        .labelStyle(.iconOnly)
        .buttonStyle(.bordered)
        .controlSize(.regular)
    }

    private var sortedPoints: [FanCurvePoint] {
        curve.points.sorted { $0.temperature < $1.temperature }
    }

    static func insertionTemperature(for curve: FanCurve) -> Double? {
        guard curve.points.count < maximumPointCount else { return nil }
        let temperatures = [temperatureRange.lowerBound]
            + curve.points.map(\.temperature).filter { temperatureRange.contains($0) }.sorted()
            + [temperatureRange.upperBound]
        guard let gap = zip(temperatures, temperatures.dropFirst())
            .max(by: { $0.1 - $0.0 < $1.1 - $1.0 }),
              gap.1 - gap.0 >= 2 else { return nil }
        return min(gap.1 - 1, max(gap.0 + 1, ((gap.0 + gap.1) / 2).rounded()))
    }

    private func removePoint() {
        guard curve.points.count > 2,
              let index = sortedPoints.firstIndex(where: { $0.id == selectedPointID }) else { return }
        curve.points.removeAll { $0.id == selectedPointID }
        selectedPointID = sortedPoints[min(index, curve.points.count - 1)].id
    }

    private var topPadding: CGFloat {
        guard let peakRPM = curve.points.map(\.rpm).max(),
              plotHeight > 0, rpmRange.lowerBound < rpmRange.upperBound else {
            return Self.minimumTopGap
        }
        let span = CGFloat(rpmRange.upperBound - rpmRange.lowerBound)
        let peakPosition = CGFloat(peakRPM - rpmRange.lowerBound) / span
        guard peakPosition > 0 else { return Self.pointEdgePadding }

        let existingGap = (plotHeight - Self.pointEdgePadding) * (1 - peakPosition)
        // Each point of padding shortens the scale and moves the peak by peakPosition points.
        return max(Self.pointEdgePadding, (Self.minimumTopGap - existingGap) / peakPosition)
    }

    private var curveFill: LinearGradient {
        LinearGradient(
            colors: [.cyan.opacity(0.32), .cyan.opacity(0.025)],
            startPoint: .top,
            endPoint: .bottom
        )
    }

    private var xAxisValues: [Double] {
        [Self.temperatureRange.lowerBound, 45, 60, 75, 90, Self.referenceTemperature, Self.temperatureRange.upperBound]
    }

    private var yAxisValues: [Int] {
        let firstWholeThousand = ((rpmRange.lowerBound + 999) / 1_000) * 1_000
        let low = rpmRange.lowerBound
        let high = rpmRange.upperBound
        guard high > low else { return [low] }
        // Keep both hardware limits legible even when the plot is short.
        let height = max(1, plotHeight - Self.pointEdgePadding - (dragTopPadding ?? topPadding))
        let spacing = max(1, Int(ceil(20 * CGFloat(high - low) / height)))
        var ticks = [low]
        for rpm in stride(from: firstWholeThousand, to: high, by: 1_000) {
            if rpm - (ticks.last ?? low) >= spacing, high - rpm >= spacing {
                ticks.append(rpm)
            }
        }
        return ticks + [high]
    }

    private func updateDrag(_ value: DragGesture.Value, proxy: ChartProxy) {
        guard let (temperature, rpm) = proxy.value(
            at: value.location,
            as: (Double, Int).self
        ) else { return }

        if draggingPointID == nil {
            draggingPointID = nearestPointID(toTemperature: temperature, rpm: rpm)
            if draggingPointID != nil {
                selectedPointID = draggingPointID
                // Keep the scale steady while the pointer is moving a point.
                dragTopPadding = topPadding
            }
        }
        guard let draggingPointID, value.translation != .zero else { return }
        movePoint(id: draggingPointID, temperature: temperature, rpm: Double(rpm))
    }

    private func nearestPointID(toTemperature temperature: Double, rpm: Int) -> FanCurvePoint.ID? {
        let temperatureSpan = Self.temperatureRange.upperBound - Self.temperatureRange.lowerBound
        let rpmSpan = Double(max(1, rpmRange.upperBound - rpmRange.lowerBound))
        let distances = curve.points.map { point -> (id: FanCurvePoint.ID, distance: Double) in
            let xDistance = (point.temperature - temperature) / temperatureSpan
            let yDistance = Double(point.rpm - rpm) / rpmSpan
            return (point.id, hypot(xDistance, yDistance))
        }
        let nearest = distances.min { lhs, rhs in
            if lhs.distance == rhs.distance { return lhs.id == selectedPointID && rhs.id != selectedPointID }
            return lhs.distance < rhs.distance
        }
        guard let nearest, nearest.distance <= 0.09 else { return nil }
        return nearest.id
    }

    private func movePoint(id: FanCurvePoint.ID, temperature: Double, rpm: Double) {
        guard let pointIndex = curve.points.firstIndex(where: { $0.id == id }),
              let sortedIndex = sortedPoints.firstIndex(where: { $0.id == id }) else { return }

        let constrainsToNeighbors = !curve.usesSensorThresholds
        let previous = constrainsToNeighbors && sortedIndex > 0 ? sortedPoints[sortedIndex - 1] : nil
        let next = constrainsToNeighbors && sortedIndex < sortedPoints.count - 1 ? sortedPoints[sortedIndex + 1] : nil
        let minimumTemperature = max(30, (previous?.temperature ?? 29) + 1)
        let maximumTemperature = min(105, (next?.temperature ?? 106) - 1)
        let minimumRPM = max(rpmRange.lowerBound, previous?.rpm ?? rpmRange.lowerBound)
        let maximumRPM = min(rpmRange.upperBound, next?.rpm ?? rpmRange.upperBound)

        if minimumTemperature <= maximumTemperature {
            curve.points[pointIndex].temperature = min(
                maximumTemperature,
                max(minimumTemperature, temperature.rounded())
            )
        }
        if minimumRPM <= maximumRPM {
            let roundedRPM = Int((rpm / 50).rounded()) * 50
            curve.points[pointIndex].rpm = min(maximumRPM, max(minimumRPM, roundedRPM))
        }
    }
}
