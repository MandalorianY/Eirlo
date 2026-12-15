import Foundation

enum PresetKind: String, Sendable {
    case system
    case balanced
    case performance
    case maximum
    case custom
}

struct Preset: Identifiable, Hashable, Sendable {
    let id: UUID
    var name: String
    var kind: PresetKind
    var profiles: [FanProfile]
    var isBuiltIn: Bool

    init(
        id: UUID = UUID(),
        name: String,
        kind: PresetKind = .custom,
        profiles: [FanProfile],
        isBuiltIn: Bool = false
    ) {
        self.id = id
        self.name = name
        self.kind = kind
        self.profiles = profiles
        self.isBuiltIn = isBuiltIn
    }
}

extension Preset {
    static func defaults(for fans: [Fan]) -> [Preset] {
        let names: [(PresetKind, String)] = [
            (.system, "System"), (.balanced, "Balanced"), (.performance, "Performance"), (.maximum, "Max Cooling")
        ]
        return names.map { kind, name in
            Preset(name: name, kind: kind, profiles: defaultProfiles(for: kind, fans: fans), isBuiltIn: true)
        }
    }

    static func defaultProfiles(for kind: PresetKind, fans: [Fan]) -> [FanProfile] {
        fans.compactMap { fan in
            switch kind {
            case .system:
                FanProfile(fanID: fan.id, mode: .automatic, fixedRPM: fan.minimumRPM, curve: .balanced)
            case .balanced:
                FanProfile(fanID: fan.id, mode: .curve, fixedRPM: fan.clamped(3_000), curve: .balanced)
            case .performance:
                FanProfile(fanID: fan.id, mode: .curve, fixedRPM: fan.clamped(3_500), curve: .performance)
            case .maximum:
                FanProfile(fanID: fan.id, mode: .fixed, fixedRPM: fan.maximumRPM, curve: .performance)
            case .custom:
                nil
            }
        }
    }
}
