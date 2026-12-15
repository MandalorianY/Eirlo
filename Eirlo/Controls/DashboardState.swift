import Foundation

extension Notification.Name {
    static let dashboardControlSelectionDidChange = Notification.Name(
        "dashboardControlSelectionDidChange"
    )
    static let dashboardTelemetryDidPublish = Notification.Name(
        "dashboardTelemetryDidPublish"
    )
    static let menuBarTemperatureDidChange = Notification.Name("menuBarTemperatureDidChange")
}

struct FanControlState: Equatable {
    let id: Fan.ID
    let mode: FanModeKind
    let minimumRPM: Int
    let maximumRPM: Int
    let fixedRPM: Int?

    init(_ fan: Fan) {
        id = fan.id
        mode = fan.mode
        minimumRPM = fan.minimumRPM
        maximumRPM = fan.maximumRPM
        fixedRPM = fan.mode == .fixed ? fan.targetRPM : nil
    }

    func matchesFixedRPM(_ rpm: Int) -> Bool {
        fixedRPM == min(max(rpm, minimumRPM), maximumRPM)
    }
}

struct MenuTemperatureStatus: Equatable, Identifiable, Sendable, Codable {
    let category: SensorCategory
    let temperature: Double?
    let isStale: Bool

    var id: String { category.rawValue }
    var name: String { category.rawValue }
}

struct MenuTemperaturePresentation: Equatable, Sendable {
    let temperature: Double?
    let isStale: Bool
}

enum SystemThermalCondition: Equatable, Sendable {
    case nominal
    case fair
    case serious
    case critical
}

enum DashboardIssue: Equatable, Sendable, Codable {
    case temperatureUnavailable
    case fanTelemetryUnavailable
    case fanNotFound(String)
    case privilegedHelperRequired
    case helperApprovalRequired
    case fanControlHelperUnavailable
    case fanControlTimedOutRestoredSystem
    case fanControlFailedRestoredSystem
    case temperatureControlDegraded
    case systemThermalProtectionRestoredSystem
    case systemControlUnconfirmed
    case unexpected

    init(error: any Error) {
        guard let hardwareError = error as? HardwareGatewayError else {
            self = .unexpected
            return
        }
        switch hardwareError {
        case .sensorUnavailable: self = .temperatureUnavailable
        case .fanTelemetryUnavailable: self = .fanTelemetryUnavailable
        case .fanNotFound(let id): self = .fanNotFound(id)
        case .privilegedHelperRequired: self = .privilegedHelperRequired
        case .helperApprovalRequired: self = .helperApprovalRequired
        case .fanControlHelperUnavailable: self = .fanControlHelperUnavailable
        case .fanControlTimedOut: self = .fanControlTimedOutRestoredSystem
        case .fanControlFailed: self = .fanControlFailedRestoredSystem
        }
    }

    var diagnosticCode: String {
        switch self {
        case .temperatureUnavailable: "temperature_unavailable"
        case .fanTelemetryUnavailable: "fan_telemetry_unavailable"
        case .fanNotFound: "fan_not_found"
        case .privilegedHelperRequired: "privileged_helper_required"
        case .helperApprovalRequired: "helper_approval_required"
        case .fanControlHelperUnavailable: "fan_control_helper_unavailable"
        case .fanControlTimedOutRestoredSystem:
            "fan_control_timed_out_restored_system"
        case .fanControlFailedRestoredSystem:
            "fan_control_failed_restored_system"
        case .temperatureControlDegraded: "temperature_control_degraded"
        case .systemThermalProtectionRestoredSystem:
            "system_thermal_protection_restored_system"
        case .systemControlUnconfirmed: "system_control_unconfirmed"
        case .unexpected: "unexpected"
        }
    }
}
