import Foundation

extension HardwareControlAccess {
    static var approvalMessage: String {
        "Approve Eirlo Fan Helper under Login Items in System Settings."
    }

    static var localHelperMessage: String {
        String(localized: "Install the local fan helper to enable fan control.")
    }

    var setupActionTitle: String {
        self == .requiresApproval ? String(localized: "Open System Settings") : String(localized: "Enable fan control")
    }
}

extension FanModeKind {
    var displayName: String {
        switch self {
        case .automatic: "System"
        case .fixed: "Fixed"
        case .curve: "Smart"
        }
    }
}

extension Fan {
    var speedFraction: Double {
        let range = max(1, maximumRPM - minimumRPM)
        return min(1, max(0, Double(currentRPM - minimumRPM) / Double(range)))
    }
}

extension SensorCategory {
    var symbol: String {
        switch self {
        case .cpu: "cpu"
        case .gpu: "square.3.layers.3d"
        case .memory: "memorychip"
        case .battery: "battery.75percent"
        case .storage: "internaldrive"
        case .system: "thermometer.medium"
        }
    }

    var tintName: String {
        switch self {
        case .cpu: "orange"
        case .gpu: "purple"
        case .memory: "blue"
        case .battery: "green"
        case .storage: "cyan"
        case .system: "pink"
        }
    }
}

extension ThermalSensorValue {
    var formattedTemperature: String {
        "\(Int(temperature.rounded()))°"
    }

    func formattedTemperature(in unit: TemperatureUnit) -> String {
        unit.formatted(temperature)
    }
}

extension Preset {
    var symbol: String {
        switch kind {
        case .system: "apple.logo"
        case .balanced: "circle.lefthalf.filled"
        case .performance: "bolt.fill"
        case .maximum: "snowflake"
        case .custom: "sparkles"
        }
    }

    var colorName: String {
        switch kind {
        case .system: "blue"
        case .balanced: "teal"
        case .performance: "orange"
        case .maximum: "cyan"
        case .custom: "purple"
        }
    }
}

extension ThermalSource {
    var title: String {
        switch self {
        case .smart: "Smart CPU + GPU"
        case .cpu: "CPU hottest"
        case .gpu: "GPU hottest"
        case .hottest: "Hottest sensor"
        case .sensor: "Specific sensor"
        }
    }

    var detail: String {
        switch self {
        case .smart: "CPU and GPU are evaluated independently; the higher cooling demand wins."
        case .cpu: "Uses the hottest valid CPU thermal zone."
        case .gpu: "Uses the hottest valid GPU thermal zone."
        case .hottest: "Uses the hottest valid sensor in the Mac."
        case .sensor: "Uses one raw hardware sensor."
        }
    }
}

extension FanControlDecision {
    var title: String {
        isEmergency ? "Critical heat protection" : "\(controllingSource) is driving cooling"
    }

    var detail: String {
        "\(Int(temperature.rounded()))° · target \(targetRPM.formatted()) RPM"
    }
}

extension DashboardController {
    var selectedPresetName: String {
        selectedPreset?.name ?? "Personalised"
    }

    var fanControlProgressTitle: String? {
        if isPreparingFanControl || isRestoringFanControl { return String(localized: "Starting fan control…") }
        return (windowState?.isExecuting ?? controlRequests.isApplying) ? String(localized: "Updating fan control…") : nil
    }

    var criticalWarningMessage: String? {
        switch issue {
        case .systemThermalProtectionRestoredSystem:
            "macOS is controlling the fans while the Mac cools down. Eirlo will resume your fan settings when thermal conditions improve."
        case .systemControlUnconfirmed:
            "Eirlo is still trying to return fan control to macOS."
        default: nil
        }
    }

    func title(for source: ThermalSource) -> String {
        guard case .sensor(let sensorID) = source else { return source.title }
        return telemetry.sensorInventory.first(where: { $0.id == sensorID })?.name ?? "Unavailable sensor"
    }

    func menuTemperatureTitle(for source: ThermalSource) -> String {
        switch source {
        case .cpu: "CPU"
        case .gpu: "GPU"
        default: title(for: source)
        }
    }

    func detail(for source: ThermalSource) -> String {
        guard case .sensor = source else { return source.detail }
        return "Advanced: control this fan from one raw sensor only."
    }
}
