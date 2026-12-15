import Foundation

struct FanCommandCadence {
    private struct Command {
        let mode: FanModeKind
        let targetRPM: Int
        let sentAt: Date
    }

    let heartbeatInterval: TimeInterval
    private var commands: [String: Command] = [:]

    init(heartbeatInterval: TimeInterval = FanControlTiming.heartbeatInterval) {
        self.heartbeatInterval = heartbeatInterval
    }

    func shouldSend(
        fanID: String,
        mode: FanModeKind,
        targetRPM: Int,
        now: Date = .now
    ) -> Bool {
        guard let previous = commands[fanID] else { return true }
        return previous.mode != mode
            || previous.targetRPM != targetRPM
            || now.timeIntervalSince(previous.sentAt) >= heartbeatInterval
    }

    mutating func record(
        fanID: String,
        mode: FanModeKind,
        targetRPM: Int,
        now: Date = .now
    ) {
        commands[fanID] = Command(mode: mode, targetRPM: targetRPM, sentAt: now)
    }

    mutating func clear(fanID: String) {
        commands[fanID] = nil
    }
}
