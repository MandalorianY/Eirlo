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
                SettingsRowLabel(
                    title: "Language",
                    detail: String(localized: "Quit Eirlo from the menu bar, then reopen it to change languages."),
                    systemImage: "globe"
                ) {
                    SelectionMenu(
                        title: "Language",
                        selection: Binding(
                            get: { applicationSettings.language },
                            set: { applicationSettings.setLanguage($0) }
                        ),
                        selectedTitle: applicationSettings.language.title
                    ) {
                        ForEach(AppLanguage.allCases, id: \.self) { language in
                            Text(language.title).tag(language)
                        }
                    }
                    .frame(width: SettingsLayout.controlWidth)
                    .accessibilityIdentifier("settings.language")
                }

                Divider()
                    .padding(.leading, SettingsLayout.dividerInset)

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
                title: "Temperatures in the menu",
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
        return controller.previewReading(for: source)?.liveTemperature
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
            title: "Open at Login",
            detail: errorMessage ?? String(localized: "Open Eirlo automatically when you sign in to your Mac."),
            systemImage: "macbook.and.iphone"
        ) {
            Toggle("Launch Eirlo at login", isOn: $isEnabled)
                .toggleStyle(.switch)
                .labelsHidden()
                .accessibilityIdentifier("settings.launchAtLogin")
        }
    }
}

struct CurrentVersionRow: View {
    let supportsUpdates: Bool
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
        guard supportsUpdates else { return String(localized: "Update checks are disabled in this build.") }
        guard let lastCheckDate else { return String(localized: "Eirlo hasn’t checked for updates yet.") }
        return String(localized: "Last checked \(lastCheckDate.formatted(date: .abbreviated, time: .shortened)).")
    }
}

private struct SettingsHeader: View {
    @State private var showsGuide = false

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 4) {
                DashboardPageTitle("Settings")
                Text("Choose your language, menu bar readings and startup options.")
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button("Quick start", systemImage: "book") { showsGuide = true }
                .accessibilityIdentifier("settings.quickStart")
        }
        .sheet(isPresented: $showsGuide) { QuickStartGuide() }
    }
}

private struct TemperatureUnitRow: View {
    @Binding var temperatureUnit: TemperatureUnit

    var body: some View {
        SettingsRowLabel(
            title: "Temperature unit",
            detail: String(localized: "Applies to the dashboard and menu bar."),
            systemImage: "thermometer.medium"
        ) {
            SelectionMenu(
                title: "Temperature unit",
                selection: $temperatureUnit,
                selectedTitle: temperatureUnit.displayName
            ) {
                ForEach(TemperatureUnit.allCases) { unit in
                    Text(unit.displayName)
                        .tag(unit)
                }
            }
            .frame(width: SettingsLayout.controlWidth, alignment: .trailing)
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
                ? String(localized: "Showing \(controller.title(for: source)) beside the fan icon.")
                : String(localized: "Only the fan icon appears in the menu bar."),
            systemImage: "menubar.rectangle"
        ) {
            VStack(alignment: .trailing, spacing: 10) {
                HStack(spacing: 14) {
                    MenuBarTemperaturePreview(
                        temperature: temperature,
                        temperatureUnit: temperatureUnit,
                        isEnabled: isEnabled
                    )

                    Toggle("Show live menu bar temperature", isOn: $isEnabled)
                        .toggleStyle(.switch)
                        .labelsHidden()
                        .accessibilityIdentifier("settings.liveTemperature")
                }
                if isEnabled {
                    ThermalSourcePicker(
                        selection: $source,
                        recommendedSources: controller.recommendedSources,
                        sensors: controller.telemetry.sensorInventory
                    )
                    .frame(width: SettingsLayout.controlWidth, alignment: .trailing)
                    .accessibilityIdentifier("settings.liveTemperatureSource")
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
        guard isEnabled else { return String(localized: "Off") }
        guard let temperature else { return String(localized: "Temperature unavailable") }
        return temperatureUnit.accessibilityValue(temperature)
    }
}
