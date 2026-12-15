import SwiftUI

struct SettingsScreen: View {
    @Environment(DashboardController.self) private var controller
    @Environment(ApplicationSettingsController.self) private var applicationSettings
    @AppStorage(AppPreferenceKey.temperatureUnit) private var temperatureUnit = TemperatureUnit.celsius
    @AppStorage(AppPreferenceKey.showsLiveMenuBarTemperature) private var showsLiveMenuBarTemperature = false
    @AppStorage(AppPreferenceKey.menuBarTemperatureSource) private var menuBarTemperatureSourceID = ThermalSource.smart.id
    @AppStorage(AppPreferenceKey.menuTemperatureSources) private var menuTemperatureConfiguration =
        MenuTemperatureConfiguration()

    var body: some View {
        DashboardPage {
            SettingsHeader()

            VStack(spacing: 0) {
                TemperatureUnitRow(temperatureUnit: synchronized($temperatureUnit) { .temperatureUnit($0.rawValue) })

                Divider()
                    .padding(.leading, SettingsLayout.dividerInset)

                LiveTemperatureRow(
                    isEnabled: synchronized($showsLiveMenuBarTemperature) { .liveMenuTemperature($0) },
                    source: menuBarTemperatureSource,
                    temperature: liveTemperature,
                    temperatureUnit: temperatureUnit
                )
            }
            .cardSurface(padding: 0)

            SettingsSection(
                title: "Temperatures inside the menu",
                systemImage: "square.grid.2x2"
            ) {
                MenuTemperatureLayoutEditor(configuration: synchronized($menuTemperatureConfiguration) {
                    .menuTemperatureSources($0.rawValue)
                })
            }

            SettingsSection(
                title: "Startup",
                systemImage: "power"
            ) {
                LaunchAtLoginRow(
                    isEnabled: Binding(
                        get: { applicationSettings.launchesAtLogin },
                        set: { applicationSettings.setLaunchesAtLogin($0) }
                    ),
                    errorMessage: applicationSettings.launchAtLoginError
                )
            }
        }
        .background(SettingsBackground())
        .navigationTitle("Settings")
        .accessibilityIdentifier("screen.settings")
        .monitoringTelemetry(id: "settings", demand: .temperatures(temperatureSources))
        .onAppear {
            applicationSettings.refreshLaunchAtLoginStatus()
        }
    }

    private var liveTemperature: Double? {
        guard showsLiveMenuBarTemperature else { return nil }
        let source = ThermalSource(storedID: menuBarTemperatureSourceID) ?? .smart
        return controller.previewReading(for: source)?.temperature
    }

    private var temperatureSources: Set<ThermalSource> {
        var sources = Set(menuTemperatureConfiguration.sources)
        if showsLiveMenuBarTemperature {
            sources.insert(ThermalSource(storedID: menuBarTemperatureSourceID) ?? .smart)
        }
        return sources
    }

    private func synchronized<Value>(
        _ binding: Binding<Value>,
        change: @escaping (Value) -> DashboardPreferenceChange
    ) -> Binding<Value> {
        Binding(
            get: { binding.wrappedValue },
            set: { value in
                binding.wrappedValue = value
                applicationSettings.changeWindowPreference(change(value))
            }
        )
    }

    private var menuBarTemperatureSource: Binding<ThermalSource> {
        Binding(
            get: { ThermalSource(storedID: menuBarTemperatureSourceID) ?? .smart },
            set: {
                menuBarTemperatureSourceID = $0.id
                applicationSettings.changeWindowPreference(.menuTemperatureSource($0.id))
            }
        )
    }
}

private struct LaunchAtLoginRow: View {
    @Binding var isEnabled: Bool
    let errorMessage: String?

    var body: some View {
        SettingsRowLabel(
            title: "Launch at login",
            detail: errorMessage ?? "Open Eirlo automatically when you sign in to your Mac.",
            systemImage: "macbook.and.iphone"
        ) {
            Toggle("Launch Eirlo at login", isOn: $isEnabled)
                .labelsHidden()
                .accessibilityIdentifier("settings.launchAtLogin")
        }
    }
}

struct CurrentVersionRow: View {
    let canCheckForUpdates: Bool
    let lastCheckDate: Date?
    let checkForUpdates: () -> Void

    var body: some View {
        SettingsRowLabel(
            title: "Update status",
            detail: lastCheckDescription,
            systemImage: "shippingbox"
        ) {
            Button("Check for Updates…", action: checkForUpdates)
                .disabled(!canCheckForUpdates)
                .accessibilityIdentifier("settings.checkForUpdates")
        }
    }

    private var lastCheckDescription: String {
        guard let lastCheckDate else { return "No update check has been completed yet." }
        return "Last checked \(lastCheckDate.formatted(date: .abbreviated, time: .shortened))."
    }
}

private struct SettingsHeader: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            DashboardPageTitle("Settings")
            Text("Choose how Eirlo presents live temperature data.")
                .foregroundStyle(.secondary)
        }
    }
}

private struct TemperatureUnitRow: View {
    @Binding var temperatureUnit: TemperatureUnit

    var body: some View {
        SettingsRowLabel(
            title: "Temperature unit",
            detail: "Used throughout the dashboard and menu bar.",
            systemImage: "thermometer.medium"
        ) {
            SelectionMenu(
                title: "Temperature unit",
                selection: $temperatureUnit,
                selectedTitle: "\(temperatureUnit.name) (\(temperatureUnit.symbol))"
            ) {
                ForEach(TemperatureUnit.allCases) { unit in
                    Text("\(unit.name) (\(unit.symbol))")
                        .tag(unit)
                }
            }
            .frame(width: SettingsLayout.controlWidth)
            .accessibilityIdentifier("settings.temperatureUnit")
        }
    }
}

private struct LiveTemperatureRow: View {
    @Binding var isEnabled: Bool
    @Binding var source: ThermalSource
    @Environment(DashboardController.self) private var controller
    let temperature: Double?
    let temperatureUnit: TemperatureUnit

    var body: some View {
        SettingsRowLabel(
            title: "Temperature beside the menu bar icon",
            detail: isEnabled
                ? "Showing \(controller.title(for: source)) beside the fan icon."
                : "Off. The menu bar shows the fan icon only.",
            systemImage: "menubar.rectangle"
        ) {
            VStack(alignment: .trailing, spacing: 10) {
                ThermalSourcePicker(
                    selection: $source,
                    recommendedSources: controller.recommendedSources,
                    sensors: controller.telemetry.sensorInventory
                )
                    .frame(width: SettingsLayout.controlWidth)
                    .accessibilityIdentifier("settings.liveTemperatureSource")

                HStack(spacing: 14) {
                    MenuBarTemperaturePreview(
                        temperature: temperature,
                        temperatureUnit: temperatureUnit,
                        isEnabled: isEnabled
                    )

                    Toggle("Show live menu bar temperature", isOn: $isEnabled)
                        .labelsHidden()
                        .accessibilityIdentifier("settings.liveTemperature")
                }
            }
        }
    }
}

private struct MenuBarTemperaturePreview: View {
    let temperature: Double?
    let temperatureUnit: TemperatureUnit
    let isEnabled: Bool

    var body: some View {
        HStack(spacing: 7) {
            Image(systemName: "fan.fill")
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            if isEnabled {
                Text(formattedTemperature)
                    .font(.body.weight(.semibold).monospacedDigit())
                    .foregroundStyle(temperatureColor)
            }
        }
        .frame(minWidth: 62)
        .padding(.horizontal, 11)
        .padding(.vertical, 7)
        .background(.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Menu bar preview")
        .accessibilityValue(accessibilityValue)
    }

    private var formattedTemperature: String {
        guard let temperature else { return "—" }
        return temperatureUnit.formatted(temperature)
    }

    private var temperatureColor: Color {
        guard isEnabled, let temperature else { return .secondary }
        return EirloTheme.temperatureColor(temperature)
    }

    private var accessibilityValue: String {
        guard isEnabled else { return "Off" }
        guard let temperature else { return "Temperature unavailable" }
        return temperatureUnit.accessibilityValue(temperature)
    }
}
