import Foundation

enum TemperatureReadScope: Hashable, Sendable {
    case all
    case allIncluding(sensorIDs: Set<String>)
    case targeted(categories: Set<SensorCategory>, sensorIDs: Set<String>)

    var readsFullInventory: Bool {
        switch self {
        case .all, .allIncluding: true
        case .targeted: false
        }
    }

    func explicitlyIncludes(sensorID: String) -> Bool {
        switch self {
        case .all: false
        case .allIncluding(let sensorIDs), .targeted(_, let sensorIDs): sensorIDs.contains(sensorID)
        }
    }

    func includes(sensorID: String, category: SensorCategory) -> Bool {
        switch self {
        case .all, .allIncluding:
            return true
        case .targeted(let categories, let sensorIDs):
            return categories.contains(category) || sensorIDs.contains(sensorID)
        }
    }

    func includesCategory(_ category: SensorCategory) -> Bool {
        switch self {
        case .all, .allIncluding: true
        case .targeted(let categories, _): categories.contains(category)
        }
    }
}

@MainActor
protocol TemperatureReadingBoundary: AnyObject {
    var sourceDescription: String { get }
    func readTemperatures(
        scope: TemperatureReadScope,
        recordHistory: Bool
    ) async throws -> TemperatureSnapshot
    func trimTemperatureHistory(keepingLast count: Int) async
}

extension TemperatureReadingBoundary {
    func readTemperatures() async throws -> TemperatureSnapshot {
        try await readTemperatures(scope: .all, recordHistory: true)
    }

    func readTemperatures(recordHistory: Bool) async throws -> TemperatureSnapshot {
        try await readTemperatures(scope: .all, recordHistory: recordHistory)
    }

    func trimTemperatureHistory(keepingLast count: Int) async {}
}

@MainActor
protocol FanTelemetryBoundary: AnyObject {
    func readFanTelemetry() async throws -> FanTelemetrySnapshot
}

enum FanCommand: Equatable, Sendable {
    case automatic
    case fixed(targetRPM: Int)
    case curve(targetRPM: Int)

    var mode: FanModeKind {
        switch self {
        case .automatic: .automatic
        case .fixed: .fixed
        case .curve: .curve
        }
    }

    var targetRPM: Int? {
        switch self {
        case .automatic: nil
        case .fixed(let rpm), .curve(let rpm): rpm
        }
    }
}

@MainActor
protocol FanControlBoundary: AnyObject {
    var controlAccess: HardwareControlAccess { get }
    func refreshControlAccess()
    func setFan(id: String, command: FanCommand) async throws
    @discardableResult func restoreAutomaticControl() async -> Bool
    func installBackgroundService() async throws
    func requestControlAccess() async throws
}

extension FanControlBoundary {
    func refreshControlAccess() {}
}

@MainActor
protocol HardwareGateway: TemperatureReadingBoundary, FanTelemetryBoundary, FanControlBoundary {}

extension HardwareGateway {
    func readSnapshot() async throws -> ThermalSnapshot {
        let temperatures = try await readTemperatures()
        let fanTelemetry = try await readFanTelemetry()
        return ThermalSnapshot(temperatures: temperatures, fanTelemetry: fanTelemetry)
    }
}

enum HardwareControlAccess: Equatable, Sendable, Codable {
    case enabled
    case notRegistered
    case requiresApproval
    case unavailable
    case localHelperUnavailable

    var isEnabled: Bool { self == .enabled }
    var offersSetup: Bool { !isEnabled && self != .localHelperUnavailable }
}

enum HardwareGatewayError: Error, Equatable {
    case sensorUnavailable
    case fanTelemetryUnavailable
    case fanNotFound(String)
    case privilegedHelperRequired
    case helperApprovalRequired
    case fanControlHelperUnavailable
    case fanControlTimedOut
    case fanControlFailed(String)

}
