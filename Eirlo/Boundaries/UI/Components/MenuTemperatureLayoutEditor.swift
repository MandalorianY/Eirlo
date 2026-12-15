import SwiftUI

struct MenuTemperatureLayoutEditor: View {
    @Environment(DashboardController.self) private var controller
    @Binding var configuration: MenuTemperatureConfiguration

    private let columns = [
        GridItem(.flexible(), spacing: 14),
        GridItem(.flexible(), spacing: 14)
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Menu preview")
                        .font(.headline)
                    Text("Choose a sensor below each reading. Changes appear in the menu immediately.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }

                Spacer(minLength: 20)

                Text("\(configuration.sources.count) of \(MenuTemperaturePreferences.maximumCount)")
                    .font(.caption.weight(.semibold).monospacedDigit())
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .background(.secondary.opacity(0.1), in: Capsule())
            }

            LazyVGrid(columns: columns, spacing: 16) {
                ForEach(visibleSlots) { slot in
                    MenuTemperatureBlockEditor(
                        slot: slot,
                        configuration: $configuration
                    )
                }
            }

            HStack {
                Button(action: addBlock) {
                    Label("Add temperature block", systemImage: "plus.circle.fill")
                }
                .buttonStyle(.bordered)
                .disabled(!canAddBlock)
                .help(canAddBlock ? "Add another temperature block" : "Up to \(MenuTemperaturePreferences.maximumCount) temperature blocks")
                .accessibilityIdentifier("settings.temperatureBlocks.add")

                Spacer()

                Text("Use \(MenuTemperaturePreferences.minimumCount)–\(MenuTemperaturePreferences.maximumCount) blocks")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(18)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Menu temperature block editor")
        .accessibilityIdentifier("settings.temperatureBlocks")
    }

    private var visibleSlots: ArraySlice<MenuTemperatureSlot> {
        MenuTemperatureSlot.allCases.prefix(configuration.sources.count)
    }

    private var canAddBlock: Bool {
        configuration.sources.count < MenuTemperaturePreferences.maximumCount
    }

    private func addBlock() {
        let availableSources = controller.recommendedSources + controller.rawSensorSources
        let updatedSources = MenuTemperaturePreferences.addingSource(
            to: configuration.sources,
            from: availableSources
        )
        withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) {
            configuration = MenuTemperatureConfiguration(sources: updatedSources)
        }
    }
}

private struct MenuTemperatureBlockEditor: View {
    @Environment(DashboardController.self) private var controller
    let slot: MenuTemperatureSlot
    @Binding var configuration: MenuTemperatureConfiguration

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            ZStack(alignment: .topTrailing) {
                MenuTemperatureCard(
                    name: controller.menuTemperatureTitle(for: source),
                    temperature: presentation.temperature,
                    isStale: presentation.isStale
                )

                Button(action: removeBlock) {
                    Image(systemName: "minus")
                        .font(.caption2.bold())
                        .frame(width: 22, height: 22)
                        .foregroundStyle(canRemoveBlock ? Color.white : Color.secondary)
                        .background(
                            canRemoveBlock ? Color.red : Color.secondary.opacity(0.16),
                            in: Circle()
                        )
                }
                .buttonStyle(.plain)
                .padding(7)
                .disabled(!canRemoveBlock)
                .help(canRemoveBlock ? "Remove this temperature block" : "Keep at least \(MenuTemperaturePreferences.minimumCount) temperature blocks")
                .accessibilityLabel("Remove temperature block \(slot.number)")
                .accessibilityIdentifier("settings.temperatureBlocks.remove.\(slot.number)")
            }

            ThermalSourcePicker(
                selection: sourceBinding,
                recommendedSources: controller.recommendedSources,
                sensors: controller.telemetry.sensorInventory
            )
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityLabel("Temperature source for block \(slot.number)")
                .accessibilityIdentifier("settings.temperatureBlocks.source.\(slot.number)")
        }
    }

    private var source: ThermalSource {
        guard configuration.sources.indices.contains(slot.rawValue) else { return .cpu }
        return configuration.sources[slot.rawValue]
    }

    private var presentation: MenuTemperaturePresentation {
        controller.menuTemperaturePresentation(for: source)
    }

    private var canRemoveBlock: Bool {
        configuration.sources.count > MenuTemperaturePreferences.minimumCount
    }

    private var sourceBinding: Binding<ThermalSource> {
        Binding(
            get: { source },
            set: { newSource in
                let updatedSources = MenuTemperaturePreferences.replacing(
                    sourceAt: slot.rawValue,
                    with: newSource,
                    in: configuration.sources
                )
                configuration = MenuTemperatureConfiguration(sources: updatedSources)
            }
        )
    }

    private func removeBlock() {
        let updatedSources = MenuTemperaturePreferences.removingSource(
            at: slot.rawValue,
            from: configuration.sources
        )
        withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) {
            configuration = MenuTemperatureConfiguration(sources: updatedSources)
        }
    }
}

struct MenuTemperatureCard: View {
    @AppStorage(AppPreferenceKey.temperatureUnit) private var temperatureUnit = TemperatureUnit.celsius
    let name: String
    let temperature: Double?
    let isStale: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 4) {
                Text(name)
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(Color(nsColor: MenuTemperatureStyle.secondaryText))
                    .lineLimit(1)
                if isStale {
                    Image(systemName: "clock")
                        .font(.caption2)
                        .foregroundStyle(Color(nsColor: MenuTemperatureStyle.secondaryText))
                        .help("Showing the last valid temperature")
                }
            }
            Text(formattedTemperature)
                .font(.system(size: 27, weight: .semibold, design: .rounded))
                .foregroundStyle(temperatureColor)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(Color(nsColor: MenuTemperatureStyle.background), in: RoundedRectangle(cornerRadius: 13))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(name)
        .accessibilityValue(accessibilityValue)
    }

    private var formattedTemperature: String {
        guard let temperature else { return "—" }
        return temperatureUnit.formatted(temperature)
    }

    private var temperatureColor: Color {
        Color(nsColor: MenuTemperatureStyle.readingColor(isStale ? nil : temperature))
    }

    private var accessibilityValue: String {
        guard let temperature else { return String(localized: "Temperature unavailable") }
        let value = temperatureUnit.accessibilityValue(temperature)
        return isStale ? String(localized: "\(value), last known reading") : value
    }
}
