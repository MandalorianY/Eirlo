import Foundation

extension FanModeKind: Codable {}
extension SensorCategory: Codable {}

extension ThermalSource: Codable {
    init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        let id = try container.decode(String.self)
        guard let source = Self(storedID: id) else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Invalid thermal source")
        }
        self = source
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(id)
    }
}

enum DashboardWindow: String, Codable {
    case overview
    case settings
}

enum DashboardPreferenceChange: Codable {
    case temperatureUnit(String)
    case liveMenuTemperature(Bool)
    case menuTemperatureSource(String)
    case menuTemperatureSources(String)

    @MainActor
    func apply(to defaults: UserDefaults) {
        switch self {
        case .temperatureUnit(let unit):
            guard TemperatureUnit(rawValue: unit) != nil else { return }
            defaults.set(unit, forKey: AppPreferenceKey.temperatureUnit)
        case .liveMenuTemperature(let enabled):
            defaults.set(enabled, forKey: AppPreferenceKey.showsLiveMenuBarTemperature)
        case .menuTemperatureSource(let source):
            guard ThermalSource(storedID: source) != nil else { return }
            defaults.set(source, forKey: AppPreferenceKey.menuBarTemperatureSource)
        case .menuTemperatureSources(let sources):
            defaults.set(MenuTemperatureConfiguration(rawValue: sources).rawValue, forKey: AppPreferenceKey.menuTemperatureSources)
        }
    }

    @MainActor
    static func current(in defaults: UserDefaults) -> [Self] {
        [
            .temperatureUnit(defaults.string(forKey: AppPreferenceKey.temperatureUnit) ?? TemperatureUnit.celsius.rawValue),
            .liveMenuTemperature(defaults.bool(forKey: AppPreferenceKey.showsLiveMenuBarTemperature)),
            .menuTemperatureSource(defaults.string(forKey: AppPreferenceKey.menuBarTemperatureSource) ?? ThermalSource.smart.id),
            .menuTemperatureSources(defaults.string(forKey: AppPreferenceKey.menuTemperatureSources) ?? MenuTemperatureConfiguration().rawValue)
        ]
    }
}

enum DashboardAction: Codable {
    case refresh
    case enableControl
    case preset(UUID, fanID: String?)
    case personalised
    case fixedRPM(Int, fanID: String?)
    case mode(FanModeKind, fanID: String)
    case beginPersonalisedAdjustment
    case curves([Fan.ID: FanCurve])
    case saveCurrentPreset(String)
    case saveCurvePreset(name: String, curves: [Fan.ID: FanCurve], replacing: UUID?)
    case deletePreset(UUID)
    case telemetry(id: String, demand: TelemetryDemand)
    case refreshControlAccess
    case refreshLogin
    case launchAtLogin(Bool)
    case language(AppLanguage)
    case checkForUpdates
    case preference(DashboardPreferenceChange)
    case completedQuickStart
    case presented(UUID)
    case quit
}

struct DashboardRequest: Codable {
    let id: UUID?
    let action: DashboardAction
}

enum DashboardResult: Codable {
    case done
    case saved(Bool)
    case preset(UUID)
}

enum DashboardMessage: Codable {
    case state(DashboardWindowState)
    case settings(DashboardSettingsState)
    case preferences([DashboardPreferenceChange])
    case show(DashboardWindow, requestID: UUID, showQuickStart: Bool)
    case reply(UUID, DashboardResult)
}

struct DashboardWindowState: Codable, Equatable {
    private let fans: [DashboardFan]
    private let sensors: [DashboardSensor]
    let presets: [Preset]
    let selectedPresetID: UUID?
    let appliedPresetID: UUID?
    let appliedPresetIDs: [Fan.ID: UUID]
    let activeProfiles: [FanProfile]
    let personalisedProfiles: [FanProfile]
    let requestedSettings: [Fan.ID: FanControlRequestQueue.RequestedFanSetting]
    let isSimulated: Bool
    let issue: DashboardIssue?
    let controlAccess: HardwareControlAccess
    let isPreparing: Bool
    let isRestoring: Bool
    let isApplying: Bool
    let isExecuting: Bool
    let menuTemperatures: [MenuTemperatureStatus]

    var snapshot: ThermalSnapshot {
        ThermalSnapshot(sensors: sensors.map(\.entity), fans: fans.map(\.entity), capturedAt: .now)
    }

    @MainActor
    init(controller: DashboardController) {
        let currentFans = controller.telemetry.fans
        fans = currentFans.map(DashboardFan.init)
        sensors = controller.telemetry.sensors.map(DashboardSensor.init)
        presets = controller.presets
        selectedPresetID = controller.selectedPresetID
        appliedPresetID = controller.appliedPreset?.id
        appliedPresetIDs = Dictionary(uniqueKeysWithValues: currentFans.compactMap { fan in
            controller.appliedPreset(for: fan).map { (fan.id, $0.id) }
        })
        activeProfiles = controller.presetController.activeProfileValues
        personalisedProfiles = controller.personalisedProfiles
        requestedSettings = Dictionary(uniqueKeysWithValues: currentFans.compactMap { fan in
            controller.requestedFanSetting(for: fan.id).map { (fan.id, $0) }
        })
        #if DEBUG && !EIRLO_DASHBOARD_PROCESS
        isSimulated = controller.temperatureReader is SimulatedHardwareGateway
        #else
        isSimulated = false
        #endif
        issue = controller.issue
        controlAccess = controller.controlAccess
        isPreparing = controller.isPreparingFanControl
        isRestoring = controller.isRestoringFanControl
        isApplying = controller.isApplyingProfile
        isExecuting = controller.controlRequests.isApplying
        menuTemperatures = controller.menuTemperatureStatuses
    }
}

private struct DashboardFan: Codable, Equatable {
    let id: String
    let name: String
    let minimumRPM: Int
    let maximumRPM: Int
    let currentRPM: Int
    let targetRPM: Int
    let mode: FanModeKind

    init(_ fan: Fan) {
        id = fan.id
        name = fan.name
        minimumRPM = fan.minimumRPM
        maximumRPM = fan.maximumRPM
        currentRPM = fan.currentRPM
        targetRPM = fan.targetRPM
        mode = fan.mode
    }

    var entity: Fan {
        Fan(
            id: id, name: name, minimumRPM: minimumRPM, maximumRPM: maximumRPM,
            currentRPM: currentRPM, targetRPM: targetRPM, mode: mode
        )
    }
}

private struct DashboardSensor: Codable, Equatable {
    let id: String
    let name: String
    let category: SensorCategory
    let temperature: Double
    let isStale: Bool

    init(_ sensor: SensorPresentation) {
        id = sensor.id
        name = sensor.name
        category = sensor.category
        temperature = sensor.temperature
        isStale = sensor.isStale
    }

    var entity: Sensor {
        Sensor(id: id, name: name, category: category, temperature: temperature, sampledAt: .distantPast, isStale: isStale)
    }
}

struct DashboardSettingsState: Codable, Equatable {
    let launchesAtLogin: Bool
    let launchAtLoginError: String?
    let language: AppLanguage
    let supportsUpdates: Bool
    let canCheckForUpdates: Bool
    let lastUpdateCheckDate: Date?

    @MainActor
    init(controller: ApplicationSettingsController) {
        launchesAtLogin = controller.launchesAtLogin
        launchAtLoginError = controller.launchAtLoginError
        language = controller.language
        supportsUpdates = controller.supportsUpdates
        canCheckForUpdates = controller.canCheckForUpdates
        lastUpdateCheckDate = controller.lastUpdateCheckDate
    }
}
