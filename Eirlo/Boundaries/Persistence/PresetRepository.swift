import Foundation
import OSLog

enum StoredControlSelection: Equatable, Sendable {
    case preset(UUID)
    case personalised([FanProfile])
}

protocol PresetRepository: Sendable {
    func load() -> [Preset]
    func save(_ presets: [Preset])
    func loadControlSelection() -> StoredControlSelection?
    func loadPersonalisedProfiles() -> [FanProfile]
    func saveControlSelection(_ selection: StoredControlSelection)
}

struct UserDefaultsPresetRepository: PresetRepository, @unchecked Sendable {
    private let key = "eirlo.presets.v4"
    private let controlSelectionKey = "eirlo.controlSelection.v1"
    private let personalisedProfilesKey = "eirlo.personalisedProfiles.v1"
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    func load() -> [Preset] {
        guard let data = defaults.data(forKey: key) else { return [] }
        do {
            let records = try JSONDecoder().decode([PresetRecord].self, from: data)
            let presets = records.compactMap(\.entity)
            if presets.count != records.count {
                AppLog.persistence.error(
                    "Discarded invalid preset records invalidCount=\(records.count - presets.count) total=\(records.count)"
                )
            }
            return presets
        } catch {
            let errorType = AppLog.errorType(error)
            AppLog.persistence.error(
                "Preset decode failed bytes=\(data.count) errorType=\(errorType, privacy: .public) error=\(error.localizedDescription, privacy: .private)"
            )
            return []
        }
    }

    func save(_ presets: [Preset]) {
        do {
            let data = try JSONEncoder().encode(presets.map(PresetRecord.init))
            defaults.set(data, forKey: key)
            AppLog.persistence.debug("Saved presets count=\(presets.count)")
        } catch {
            let errorType = AppLog.errorType(error)
            AppLog.persistence.error(
                "Preset encode failed count=\(presets.count) errorType=\(errorType, privacy: .public) error=\(error.localizedDescription, privacy: .private)"
            )
        }
    }

    func loadControlSelection() -> StoredControlSelection? {
        loadSelection(forKey: controlSelectionKey)
    }

    func loadPersonalisedProfiles() -> [FanProfile] {
        guard case .personalised(let profiles) = loadSelection(forKey: personalisedProfilesKey)
        else { return [] }
        return profiles
    }

    private func loadSelection(forKey key: String) -> StoredControlSelection? {
        guard let data = defaults.data(forKey: key) else { return nil }
        do {
            let record = try JSONDecoder().decode(ControlSelectionRecord.self, from: data)
            guard let selection = record.entity else {
                AppLog.persistence.error("Discarded an invalid saved control selection")
                return nil
            }
            return selection
        } catch {
            let errorType = AppLog.errorType(error)
            AppLog.persistence.error(
                "Control selection decode failed bytes=\(data.count) errorType=\(errorType, privacy: .public) error=\(error.localizedDescription, privacy: .private)"
            )
            return nil
        }
    }

    func saveControlSelection(_ selection: StoredControlSelection) {
        do {
            let data = try JSONEncoder().encode(ControlSelectionRecord(selection))
            if case .personalised = selection {
                defaults.set(data, forKey: personalisedProfilesKey)
            }
            defaults.set(data, forKey: controlSelectionKey)
            AppLog.persistence.debug("Saved control selection")
        } catch {
            let errorType = AppLog.errorType(error)
            AppLog.persistence.error(
                "Control selection encode failed errorType=\(errorType, privacy: .public) error=\(error.localizedDescription, privacy: .private)"
            )
        }
    }
}

private struct ControlSelectionRecord: Codable {
    enum Kind: String, Codable {
        case preset
        case personalised
    }

    let kind: Kind
    let presetID: UUID?
    let profiles: [FanProfileRecord]

    init(_ selection: StoredControlSelection) {
        switch selection {
        case .preset(let id):
            kind = .preset
            presetID = id
            profiles = []
        case .personalised(let profiles):
            kind = .personalised
            presetID = nil
            self.profiles = profiles.map(FanProfileRecord.init)
        }
    }

    var entity: StoredControlSelection? {
        switch kind {
        case .preset:
            return presetID.map(StoredControlSelection.preset)
        case .personalised:
            let decodedProfiles = profiles.compactMap(\.entity)
            guard presetID == nil, decodedProfiles.count == profiles.count else { return nil }
            return .personalised(decodedProfiles)
        }
    }
}

private struct PresetRecord: Codable {
    let id: UUID
    let name: String
    let kind: String
    let profiles: [FanProfileRecord]
    let isBuiltIn: Bool

    init(_ preset: Preset) {
        id = preset.id
        name = preset.name
        kind = preset.kind.rawValue
        profiles = preset.profiles.map(FanProfileRecord.init)
        isBuiltIn = preset.isBuiltIn
    }

    var entity: Preset? {
        guard let kind = PresetKind(rawValue: kind) else { return nil }
        let decodedProfiles = profiles.compactMap(\.entity)
        guard decodedProfiles.count == profiles.count else { return nil }

        return Preset(
            id: id,
            name: name,
            kind: kind,
            profiles: decodedProfiles,
            isBuiltIn: isBuiltIn
        )
    }
}

private struct FanProfileRecord: Codable {
    let fanID: String
    let mode: String
    let fixedRPM: Int
    let curve: FanCurveRecord
    let sourcePresetID: UUID?

    init(_ profile: FanProfile) {
        fanID = profile.fanID
        mode = profile.mode.rawValue
        fixedRPM = profile.fixedRPM
        curve = FanCurveRecord(profile.curve)
        sourcePresetID = profile.sourcePresetID
    }

    var entity: FanProfile? {
        guard let mode = FanModeKind(rawValue: mode) else { return nil }
        guard let decodedCurve = curve.entity else { return nil }

        return FanProfile(
            fanID: fanID,
            mode: mode,
            fixedRPM: fixedRPM,
            curve: decodedCurve,
            sourcePresetID: sourcePresetID
        )
    }
}

private struct FanCurveRecord: Codable {
    let source: String
    let points: [FanCurvePointRecord]
    let referenceRPMRange: ClosedRange<Int>?
    let additionalSensorIDs: [String]?
    let additionalPointSources: [String]?

    init(_ curve: FanCurve) {
        source = curve.source.id
        points = curve.points.map(FanCurvePointRecord.init)
        referenceRPMRange = curve.referenceRPMRange
        additionalSensorIDs = curve.additionalSensorIDs.isEmpty ? nil : curve.additionalSensorIDs
        additionalPointSources = curve.additionalPointSources.isEmpty ? nil : curve.additionalPointSources.map(\.id)
    }

    var entity: FanCurve? {
        let sensorIDs = additionalSensorIDs ?? []
        let storedSources = additionalPointSources ?? []
        let pointSources = storedSources.compactMap(ThermalSource.init(storedID:))
        let decodedPoints = points.compactMap(\.entity)
        guard let source = ThermalSource(storedID: source),
              sensorIDs.allSatisfy({ !$0.isEmpty }), pointSources.count == storedSources.count,
              decodedPoints.count == points.count else { return nil }

        return FanCurve(
            source: source,
            points: decodedPoints,
            referenceRPMRange: referenceRPMRange,
            additionalSensorIDs: sensorIDs,
            additionalPointSources: pointSources
        )
    }
}

private struct FanCurvePointRecord: Codable {
    let id: UUID
    let temperature: Double
    let rpm: Int
    let source: String?

    init(_ point: FanCurvePoint) {
        id = point.id
        temperature = point.temperature
        rpm = point.rpm
        source = point.source?.id
    }

    var entity: FanCurvePoint? {
        let decodedSource = source.flatMap(ThermalSource.init(storedID:))
        guard source == nil || decodedSource != nil else { return nil }
        return FanCurvePoint(id: id, temperature: temperature, rpm: rpm, source: decodedSource)
    }
}

// The dashboard connection uses the same validated representation as preset storage.
extension Preset: Codable {
    init(from decoder: any Decoder) throws {
        self = try decodePresetValue(PresetRecord(from: decoder).entity, from: decoder)
    }

    func encode(to encoder: any Encoder) throws {
        try PresetRecord(self).encode(to: encoder)
    }
}

extension FanProfile: Codable {
    init(from decoder: any Decoder) throws {
        self = try decodePresetValue(FanProfileRecord(from: decoder).entity, from: decoder)
    }

    func encode(to encoder: any Encoder) throws {
        try FanProfileRecord(self).encode(to: encoder)
    }
}

extension FanCurve: Codable {
    init(from decoder: any Decoder) throws {
        self = try decodePresetValue(FanCurveRecord(from: decoder).entity, from: decoder)
    }

    func encode(to encoder: any Encoder) throws {
        try FanCurveRecord(self).encode(to: encoder)
    }
}

private func decodePresetValue<Value>(_ value: Value?, from decoder: any Decoder) throws -> Value {
    guard let value else {
        throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "Invalid preset data"))
    }
    return value
}

final class InMemoryPresetRepository: PresetRepository, @unchecked Sendable {
    private(set) var presets: [Preset]
    private(set) var controlSelection: StoredControlSelection?
    private(set) var personalisedProfiles: [FanProfile] = []

    init(presets: [Preset] = [], selectedPresetID: UUID? = nil) {
        self.presets = presets
        controlSelection = selectedPresetID.map(StoredControlSelection.preset)
    }

    func load() -> [Preset] { presets }
    func save(_ presets: [Preset]) { self.presets = presets }
    func loadControlSelection() -> StoredControlSelection? { controlSelection }
    func loadPersonalisedProfiles() -> [FanProfile] { personalisedProfiles }
    func saveControlSelection(_ selection: StoredControlSelection) {
        if case .personalised(let profiles) = selection { personalisedProfiles = profiles }
        controlSelection = selection
    }
}
