import Foundation
import Observation
import OSLog

@MainActor
@Observable
final class DashboardController {
    typealias RequestedFanSetting = FanControlRequestQueue.RequestedFanSetting

    struct AppliedFanProfile: Equatable {
        let profile: FanProfile
        let presetID: UUID?

        var sourcePresetID: UUID? { profile.sourcePresetID ?? presetID }
    }

    struct TemperatureLoss {
        var allReadingsLostAt: ContinuousClock.Instant?
    }

    private static let retainedMenuTemperatureRefreshes = 2
    // Shared implementation state for the responsibility extensions.
    let temperatureReader: any TemperatureReadingBoundary
    let fanTelemetryReader: any FanTelemetryBoundary
    let fanController: any FanControlBoundary
    let presetController: PresetController
    let monitoringController = MonitoringController()
    let temperatureRead = TelemetryRead<TemperatureSnapshot>()
    let fanTelemetryRead = TelemetryRead<FanTelemetrySnapshot>()
    let fanApplicationController: FanApplicationController
    let evaluator: FanCurveEvaluator
    let safetyPolicy: FanSafetyPolicy
    let controlRetryDelay: Duration
    let sourceResolver: ThermalSourceResolver
    let curveValidator: FanCurveValidator
    let telemetry = DashboardTelemetryPresentation()
    @ObservationIgnored var windowRemote: DashboardRemote?
    private(set) var windowState: DashboardWindowState?
    @ObservationIgnored var latestSnapshot = ThermalSnapshot.empty
    @ObservationIgnored var isRefreshing = false
    @ObservationIgnored var refreshWaiters: [CheckedContinuation<Void, Never>] = []
    @ObservationIgnored var controlRetryNotBefore: ContinuousClock.Instant?
    @ObservationIgnored var temperatureLosses: [Fan.ID: TemperatureLoss] = [:]
    @ObservationIgnored var acknowledgedFanTargets: [Fan.ID: Int] = [:]
    @ObservationIgnored var lastPublishedAt: ContinuousClock.Instant?
    @ObservationIgnored var lastFanTelemetryReadAt: ContinuousClock.Instant?
    @ObservationIgnored private(set) var menuBarTemperatureSource: ThermalSource?
    @ObservationIgnored var latestSensorIndicesByID: [String: Int] = [:]
    @ObservationIgnored private var missedMenuTemperatureRefreshes: [String: Int] = [:]
    @ObservationIgnored var isSuspendedForSleep = false
    @ObservationIgnored var isTerminating = false
    @ObservationIgnored var sleepPreparationTask: Task<Void, Never>?
    @ObservationIgnored var bootstrapTask: Task<Void, Never>?
    @ObservationIgnored var hasLoadedInitialControl = false
    @ObservationIgnored var systemThermalCondition = SystemThermalCondition.nominal
    @ObservationIgnored var isSuspendedForSystemThermals = false
    @ObservationIgnored var sleepTransitionRevision = 0
    @ObservationIgnored private(set) var snapshot = ThermalSnapshot.empty
    private(set) var issue: DashboardIssue?
    var isPreparingFanControl = false
    var isRestoringFanControl = false
    private(set) var controlDecisions: [String: FanControlDecision] = [:]
    private(set) var controlAccess: HardwareControlAccess = .unavailable
    private(set) var fanControlStates: [FanControlState] = []
    private(set) var menuBarTemperature: Double?
    var appliedFanProfiles: [Fan.ID: AppliedFanProfile] = [:]
    let controlRequests = FanControlRequestQueue()
    private(set) var menuTemperatureStatuses = [
        MenuTemperatureStatus(category: .cpu, temperature: nil, isStale: false),
        MenuTemperatureStatus(category: .gpu, temperature: nil, isStale: false)
    ]

    convenience init(
        gateway: any HardwareGateway,
        repository: PresetRepository,
        evaluator: FanCurveEvaluator = FanCurveEvaluator(),
        safetyPolicy: FanSafetyPolicy = FanSafetyPolicy(),
        sourceResolver: ThermalSourceResolver = ThermalSourceResolver(),
        controlConfiguration: FanControlConfiguration = FanControlConfiguration(),
        controlRetryDelay: Duration = .seconds(15)
    ) {
        self.init(
            temperatureReader: gateway,
            fanTelemetryReader: gateway,
            fanController: gateway,
            repository: repository,
            evaluator: evaluator,
            safetyPolicy: safetyPolicy,
            sourceResolver: sourceResolver,
            controlConfiguration: controlConfiguration,
            controlRetryDelay: controlRetryDelay
        )
    }

    init(
        temperatureReader: any TemperatureReadingBoundary,
        fanTelemetryReader: any FanTelemetryBoundary,
        fanController: any FanControlBoundary,
        repository: PresetRepository,
        evaluator: FanCurveEvaluator = FanCurveEvaluator(),
        safetyPolicy: FanSafetyPolicy = FanSafetyPolicy(),
        sourceResolver: ThermalSourceResolver = ThermalSourceResolver(),
        controlConfiguration: FanControlConfiguration = FanControlConfiguration(),
        controlRetryDelay: Duration = .seconds(15)
    ) {
        self.temperatureReader = temperatureReader
        self.fanTelemetryReader = fanTelemetryReader
        self.fanController = fanController
        controlAccess = fanController.controlAccess
        presetController = PresetController(repository: repository)
        self.evaluator = evaluator
        self.safetyPolicy = safetyPolicy
        self.controlRetryDelay = controlRetryDelay
        self.sourceResolver = sourceResolver
        curveValidator = FanCurveValidator()
        fanApplicationController = FanApplicationController(
            sourceResolver: sourceResolver,
            evaluator: evaluator,
            safetyPolicy: safetyPolicy,
            configuration: controlConfiguration
        )
    }

    var hiddenCustomUpdateInterval: Duration = .seconds(3)
    var hiddenFanTelemetryUpdateInterval: Duration = .seconds(30)

    func receiveWindowState(_ state: DashboardWindowState) {
        guard windowState != state else { return }
        windowState = state
        _ = telemetry.publish(state.snapshot)
        if issue != state.issue { issue = state.issue }
        if controlAccess != state.controlAccess { controlAccess = state.controlAccess }
        if isPreparingFanControl != state.isPreparing { isPreparingFanControl = state.isPreparing }
        if isRestoringFanControl != state.isRestoring { isRestoringFanControl = state.isRestoring }
        if menuTemperatureStatuses != state.menuTemperatures { menuTemperatureStatuses = state.menuTemperatures }
    }

    func updateMenuTemperatureStatuses(from currentSnapshot: ThermalSnapshot) {
        var updatedStatuses = menuTemperatureStatuses
        for index in updatedStatuses.indices {
            let status = updatedStatuses[index]
            if let reading = sourceResolver.groupReading(for: status.category, in: currentSnapshot.sensors) {
                missedMenuTemperatureRefreshes[status.id] = 0
                updatedStatuses[index] = MenuTemperatureStatus(
                    category: status.category,
                    temperature: reading.temperature,
                    isStale: reading.isStale
                )
                continue
            }

            let missedRefreshes = missedMenuTemperatureRefreshes[status.id, default: 0] + 1
            missedMenuTemperatureRefreshes[status.id] = missedRefreshes
            let shouldRetain = status.temperature != nil
                && missedRefreshes <= Self.retainedMenuTemperatureRefreshes
            updatedStatuses[index] = MenuTemperatureStatus(
                category: status.category,
                temperature: shouldRetain ? status.temperature : nil,
                isStale: shouldRetain
            )
        }
        if updatedStatuses != menuTemperatureStatuses {
            menuTemperatureStatuses = updatedStatuses
        }
    }

    func publishSnapshot(_ newSnapshot: ThermalSnapshot) {
        snapshot = newSnapshot
        let newControlStates = newSnapshot.fans.map(FanControlState.init)
        if fanControlStates != newControlStates { fanControlStates = newControlStates }
        guard telemetry.publish(newSnapshot) else { return }
        NotificationCenter.default.post(
            name: .dashboardTelemetryDidPublish,
            object: self
        )
    }

    func monitorMenuBarTemperature(_ source: ThermalSource?) {
        guard menuBarTemperatureSource != source else { return }
        menuBarTemperatureSource = source
        publishMenuBarTemperature(from: latestSnapshot)
        if source != nil {
            let wasMonitoring = isMonitoring
            startMonitoring()
            if wasMonitoring { Task { await refresh(publish: isInterfaceVisible) } }
        } else {
            stopMonitoringIfIdle()
        }
    }

    func publishMenuBarTemperature(from currentSnapshot: ThermalSnapshot) {
        let temperature = menuBarTemperatureSource.flatMap {
            sourceResolver.preview(for: $0, in: currentSnapshot)?.liveTemperature
        }
        guard menuBarTemperature != temperature else { return }
        menuBarTemperature = temperature
        NotificationCenter.default.post(name: .menuBarTemperatureDidChange, object: self)
    }

    func setIssue(
        _ newIssue: DashboardIssue?,
        operation: String,
        error: (any Error)? = nil
    ) {
        guard issue != newIssue else { return }
        let previousCode = issue?.diagnosticCode ?? "none"
        issue = newIssue

        guard let newIssue else {
            AppLog.dashboard.notice(
                "Issue cleared previous=\(previousCode, privacy: .public) operation=\(operation, privacy: .public)"
            )
            return
        }

        let code = newIssue.diagnosticCode
        if let error {
            let errorType = AppLog.errorType(error)
            AppLog.dashboard.error(
                "Issue changed code=\(code, privacy: .public) previous=\(previousCode, privacy: .public) operation=\(operation, privacy: .public) errorType=\(errorType, privacy: .public) error=\(error.localizedDescription, privacy: .private)"
            )
        } else {
            AppLog.dashboard.warning(
                "Issue changed code=\(code, privacy: .public) previous=\(previousCode, privacy: .public) operation=\(operation, privacy: .public)"
            )
        }
    }

    func synchronizeControlAccess() {
        let newAccess = fanController.controlAccess
        if controlAccess != newAccess {
            controlAccess = newAccess
        }
    }

    func setControlDecision(_ decision: FanControlDecision?, for fanID: String) {
        guard controlDecisions[fanID] != decision else { return }
        if let decision {
            controlDecisions[fanID] = decision
        } else {
            controlDecisions.removeValue(forKey: fanID)
        }
    }

    func clearControlDecisions() {
        if !controlDecisions.isEmpty {
            controlDecisions.removeAll(keepingCapacity: true)
        }
    }
}
