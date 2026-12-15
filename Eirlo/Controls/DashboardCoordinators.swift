import Foundation
import Observation

enum TelemetryDemand: Equatable, Sendable, Codable {
    case none
    case full
    case temperatures(Set<ThermalSource>)
}

@MainActor
@Observable
final class MonitoringController {
    private(set) var isMonitoring = false
    var updateInterval: Duration = .seconds(2)

    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var visibleInterfaces: [String: TelemetryDemand] = [:]

    var isInterfaceVisible: Bool { !visibleInterfaces.isEmpty }
    var requiresFullInventory: Bool { visibleInterfaces.values.contains(.full) }

    var temperatureSources: Set<ThermalSource> {
        visibleInterfaces.values.reduce(into: []) { sources, demand in
            if case .temperatures(let requested) = demand { sources.formUnion(requested) }
        }
    }

    func demand(for id: String) -> TelemetryDemand? { visibleInterfaces[id] }

    @discardableResult
    func interfaceDidAppear(_ id: String, demand: TelemetryDemand = .full) -> Bool {
        visibleInterfaces[id] = demand
        return task != nil
    }

    func interfaceDidDisappear(_ id: String) {
        visibleInterfaces.removeValue(forKey: id)
    }

    func start(
        interval: @escaping @MainActor () -> Duration,
        operation: @escaping @MainActor () async -> Void
    ) {
        guard task == nil else { return }
        isMonitoring = true
        task = Task(priority: .utility) {
            let clock = ContinuousClock()
            while !Task.isCancelled {
                let startedAt = clock.now
                await operation()
                do {
                    let requestedInterval = interval()
                    let deadline = startedAt + requestedInterval
                    if deadline > clock.now {
                        try await clock.sleep(
                            until: deadline,
                            tolerance: min(requestedInterval / 20, .milliseconds(150))
                        )
                    } else {
                        await Task.yield()
                    }
                } catch {
                    break
                }
            }
        }
    }

    func stop() {
        task?.cancel()
        task = nil
        isMonitoring = false
    }
}

@MainActor
final class TelemetryRead<Value: Sendable> {
    enum ReadError: Error {
        case timedOut
        case previousReadPending
    }

    private var isPending = false

    func read(
        timeout: Duration?,
        operation: @escaping @MainActor () async throws -> Value
    ) async throws -> Value {
        guard !isPending else { throw ReadError.previousReadPending }
        isPending = true
        guard let timeout else {
            defer { isPending = false }
            return try await operation()
        }
        let (results, continuation) = AsyncStream<Result<Value, any Error>>.makeStream(
            bufferingPolicy: .bufferingOldest(1)
        )
        let worker = Task {
            defer { isPending = false }
            do { continuation.yield(.success(try await operation())) }
            catch { continuation.yield(.failure(error)) }
        }
        let deadline = Task {
            do { try await Task.sleep(for: timeout) }
            catch { return }
            continuation.yield(.failure(ReadError.timedOut))
        }
        defer {
            continuation.finish()
            deadline.cancel()
            worker.cancel()
        }
        var iterator = results.makeAsyncIterator()
        guard let result = await iterator.next() else { throw CancellationError() }
        return try result.get()
    }
}

@MainActor
@Observable
final class PresetController {
    enum InitialControlSelection {
        case preset(UUID)
        case personalised
    }

    private let repository: any PresetRepository
    private(set) var presets: [Preset] = []
    private(set) var selectedPresetID: UUID?
    private var activeProfiles: [String: FanProfile] = [:]
    private var personalisedProfiles: [String: FanProfile] = [:]

    init(repository: any PresetRepository) {
        self.repository = repository
    }

    var selectedPreset: Preset? {
        presets.first(where: { $0.id == selectedPresetID })
    }

    var requiresContinuousMonitoring: Bool {
        activeProfiles.values.contains { $0.mode != .automatic }
    }

    var activeProfileValues: [FanProfile] {
        activeProfiles.values.sorted { $0.fanID < $1.fanID }
    }

    func loadInitialControl(for fans: [Fan]) -> InitialControlSelection {
        let savedPresets = repository.load()
        if savedPresets.isEmpty {
            presets = Preset.defaults(for: fans)
            repository.save(presets)
        } else {
            presets = savedPresets.map { stored in
                var preset = stored
                if preset.isBuiltIn, preset.kind != .custom {
                    preset.profiles = Preset.defaultProfiles(for: preset.kind, fans: fans)
                }
                return preset
            }
        }
        personalisedProfiles = Dictionary(
            repository.loadPersonalisedProfiles().map { stored in
                var profile = stored
                if let preset = presets.first(where: { $0.id == stored.sourcePresetID && $0.isBuiltIn }),
                   let refreshed = preset.profiles.first(where: { $0.fanID == stored.fanID }) {
                    profile = refreshed
                    profile.sourcePresetID = preset.id
                }
                return (profile.fanID, profile)
            },
            uniquingKeysWith: { _, latest in latest }
        )
        switch repository.loadControlSelection() {
        case .preset(let id) where presets.contains(where: { $0.id == id }):
            return .preset(id)
        case .personalised where activatePersonalised():
            return .personalised
        default:
            return .preset(systemPresetID ?? presets[0].id)
        }
    }

    func activate(_ id: UUID) -> Preset? {
        guard let preset = presets.first(where: { $0.id == id }) else { return nil }
        activeProfiles.removeAll()
        for profile in preset.profiles {
            setProfile(profile, sourcePresetID: id)
        }
        selectPreset(id)
        return preset
    }

    func profile(for fanID: String) -> FanProfile? {
        activeProfiles[fanID]
    }

    @discardableResult
    func setProfile(_ profile: FanProfile, sourcePresetID: UUID? = nil) -> FanProfile {
        var profile = profile
        profile.sourcePresetID = sourcePresetID
        activeProfiles[profile.fanID] = profile
        return profile
    }

    var personalisedProfileValues: [FanProfile] {
        personalisedProfiles.values.sorted { $0.fanID < $1.fanID }
    }

    func activatePersonalised() -> Bool {
        guard !personalisedProfiles.isEmpty else { return false }
        activeProfiles = personalisedProfiles
        selectedPresetID = nil
        repository.saveControlSelection(.personalised(personalisedProfileValues))
        return true
    }

    func selectPreset(_ id: UUID, persist: Bool = true) {
        selectedPresetID = id
        if persist { repository.saveControlSelection(.preset(id)) }
    }

    func selectPersonalised() {
        selectedPresetID = nil
        personalisedProfiles = activeProfiles
        let profiles = personalisedProfileValues
        repository.saveControlSelection(.personalised(profiles))
    }

    func selectSystem(persist: Bool = true) {
        guard let id = systemPresetID else {
            selectedPresetID = nil
            return
        }
        selectPreset(id, persist: persist)
    }

    func store(_ preset: Preset) {
        if let index = presets.firstIndex(where: { $0.id == preset.id }) {
            guard !presets[index].isBuiltIn else { return }
            presets[index] = preset
        } else {
            presets.append(preset)
        }
        repository.save(presets)
    }

    func delete(_ preset: Preset) {
        guard !preset.isBuiltIn else { return }
        presets.removeAll { $0.id == preset.id }
        if selectedPresetID == preset.id {
            if let id = presets.first?.id { selectPreset(id) }
        }
        repository.save(presets)
    }

    var systemPresetID: UUID? {
        presets.first(where: { $0.kind == .system })?.id
    }
}

enum FanApplicationPlan: Equatable, Sendable {
    case automatic
    case fixed(targetRPM: Int)
    case curve(FanControlDecision)
    case temperatureUnavailable(emergency: Bool)
}

@MainActor
final class FanApplicationController {
    private let safetyPolicy: FanSafetyPolicy
    private var controlEngine: FanControlEngine
    private var emergencyFanIDs: Set<String> = []
    private var knownCategories: Set<SensorCategory> = []

    private init(copying other: FanApplicationController) {
        safetyPolicy = other.safetyPolicy
        controlEngine = other.controlEngine
        emergencyFanIDs = other.emergencyFanIDs
        knownCategories = other.knownCategories
    }

    /// Preview a requested target without advancing the live curve or safety state.
    func preview(profile: FanProfile, fan: Fan, snapshot: ThermalSnapshot) -> FanApplicationPlan {
        FanApplicationController(copying: self).plan(profile: profile, fan: fan, snapshot: snapshot)
    }

    init(
        sourceResolver: ThermalSourceResolver,
        evaluator: FanCurveEvaluator,
        safetyPolicy: FanSafetyPolicy,
        configuration: FanControlConfiguration
    ) {
        self.safetyPolicy = safetyPolicy
        controlEngine = FanControlEngine(
            resolver: sourceResolver,
            evaluator: evaluator,
            safetyPolicy: safetyPolicy,
            configuration: configuration
        )
    }

    func observeTemperatures(_ sensors: [Sensor], now: Date = .now) {
        for sensor in sensors where safetyPolicy.isFresh(sensor, now: now) {
            knownCategories.insert(sensor.category)
        }
    }

    func plan(
        profile: FanProfile,
        fan: Fan,
        snapshot: ThermalSnapshot,
        allowsEmergencyRecovery: Bool = true
    ) -> FanApplicationPlan {
        if profile.mode == .automatic {
            reset(fanID: fan.id)
            return .automatic
        }
        let now = Date.now
        guard safetyPolicy.canControl(snapshot: snapshot, now: now) else {
            return .temperatureUnavailable(emergency: false)
        }
        let freshSensors = snapshot.sensors.filter { safetyPolicy.isFresh($0, now: now) }
        let freshCategories = Set(freshSensors.map(\.category))
        knownCategories.formUnion(freshCategories)
        let sources = profile.temperatureSources
        let expectedCategories = sources.contains(.hottest)
            ? knownCategories : knownCategories.intersection(sources.flatMap(\.groupedCategories))
        let hottest = freshSensors.map(\.temperature).max() ?? 0
        let emergency = safetyPolicy.shouldUseEmergencyTarget(
            isLatched: profile.mode == .fixed
                ? emergencyFanIDs.contains(fan.id) : controlEngine.isEmergencyLatched(fanID: fan.id),
            hottestTemperature: hottest
        )
        if !expectedCategories.isSubset(of: freshCategories) {
            if emergency {
                if profile.mode == .fixed {
                    emergencyFanIDs.insert(fan.id)
                } else {
                    controlEngine.latchEmergency(fanID: fan.id)
                }
            }
            return .temperatureUnavailable(emergency: emergency)
        }

        switch profile.mode {
        case .automatic:
            return .automatic
        case .fixed:
            controlEngine.reset(fanID: fan.id)
            let emergency = safetyPolicy.shouldUseEmergencyTarget(
                isLatched: emergencyFanIDs.contains(fan.id),
                hottestTemperature: hottest,
                allowsRecovery: allowsEmergencyRecovery
            )
            if emergency {
                emergencyFanIDs.insert(fan.id)
            } else {
                emergencyFanIDs.remove(fan.id)
            }
            return .fixed(targetRPM: emergency ? fan.maximumRPM : fan.clamped(profile.fixedRPM))
        case .curve:
            guard let decision = controlEngine.evaluate(
                snapshot: snapshot,
                fan: fan,
                curve: profile.curve,
                allowsEmergencyRecovery: allowsEmergencyRecovery,
                now: now
            ) else {
                if emergency { controlEngine.latchEmergency(fanID: fan.id) }
                return .temperatureUnavailable(emergency: emergency)
            }
            return .curve(decision)
        }
    }

    func reset(fanID: String) {
        controlEngine.reset(fanID: fanID)
        emergencyFanIDs.remove(fanID)
    }
}
