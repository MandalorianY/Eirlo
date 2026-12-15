import SwiftUI

struct SensorsPane: View {
    @Environment(DashboardController.self) private var controller

    var body: some View {
        ScrollView(.vertical) {
            LazyVStack(alignment: .leading, spacing: 22) {
                Text("Sensors")
                    .font(.title2.bold())
                    .fontDesign(.rounded)
                    .frame(maxWidth: .infinity, alignment: .leading)

                ForEach(controller.telemetry.sensorSections) { section in
                    SensorSectionView(section: section)
                }
            }
            .padding(24)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .controlBackgroundColor))
        .accessibilityIdentifier("pane.sensors")
    }

}

private struct SensorSectionView: View {
    @AppStorage(AppPreferenceKey.temperatureUnit) private var temperatureUnit = TemperatureUnit.celsius
    let section: SensorSection

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(section.category.rawValue, systemImage: section.category.symbol)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(EirloTheme.color(named: section.category.tintName))

            VStack(spacing: 0) {
                ForEach(section.sensors.enumerated(), id: \.element.id) { index, sensor in
                    HStack(spacing: 14) {
                        Text(sensor.name)
                            .font(.callout.weight(.medium))
                            .lineLimit(1)
                        Spacer(minLength: 0)
                        Text(sensor.formattedTemperature(in: temperatureUnit))
                            .font(.body.weight(.semibold))
                            .monospacedDigit()
                            .foregroundStyle(EirloTheme.temperatureColor(sensor.temperature))
                            .fixedSize(horizontal: true, vertical: false)
                    }
                    .padding(.horizontal, 16)
                    .frame(maxWidth: .infinity, minHeight: 46)
                    if index < section.sensors.count - 1 {
                        Divider().padding(.leading, 16)
                    }
                }
            }
            .frame(maxWidth: .infinity)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 15, style: .continuous))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
