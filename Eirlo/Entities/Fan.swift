import Foundation

enum FanModeKind: String, CaseIterable, Sendable {
    case automatic = "Auto"
    case fixed = "Fixed"
    case curve = "Curve"
}

struct Fan: Identifiable, Hashable, Sendable {
    let id: String
    let name: String
    let minimumRPM: Int
    let maximumRPM: Int
    var currentRPM: Int
    var targetRPM: Int
    var mode: FanModeKind

    var rpmRange: ClosedRange<Int> { minimumRPM...maximumRPM }

    func clamped(_ rpm: Int) -> Int {
        min(max(rpm, minimumRPM), maximumRPM)
    }

    static func sharedRPMRange(for fans: [Fan]) -> ClosedRange<Int>? {
        guard fans.count > 1,
              let minimum = fans.map(\.minimumRPM).max(),
              let maximum = fans.map(\.maximumRPM).min(),
              minimum <= maximum else { return nil }
        return minimum...maximum
    }
}
