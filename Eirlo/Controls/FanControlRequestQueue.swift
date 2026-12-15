import Foundation
import Observation

@MainActor
@Observable
final class FanControlRequestQueue {
    struct RequestedFanSetting: Equatable, Codable {
        let mode: FanModeKind
        let targetRPM: Int
    }

    enum Intent {
        case preset(UUID)
        case fanPreset(fanID: String, presetID: UUID)
        case personalised
        case fixed(fanID: String, rpm: Int)
        case fixedAll(rpm: Int)

        var fanID: String? {
            switch self {
            case .fixed(let fanID, _), .fanPreset(let fanID, _): fanID
            default: nil
            }
        }
    }

    struct Request {
        let id = UUID()
        let control: Intent
        let fans: [String: RequestedFanSetting]
    }

    private var requests: [Request] = []
    private(set) var isApplying = false
    @ObservationIgnored private var waiters: [CheckedContinuation<Void, Never>] = []

    var latestIntent: Intent? { requests.last?.control }
    var isEmpty: Bool { requests.isEmpty }

    func requestedSetting(for fanID: String) -> RequestedFanSetting? {
        requests.reversed().lazy.compactMap { $0.fans[fanID] }.first
    }

    func enqueue(_ intent: Intent, fans: [String: RequestedFanSetting]) -> UUID {
        let request = Request(control: intent, fans: fans)
        if let fanID = intent.fanID {
            requests.removeAll { $0.control.fanID == nil || $0.control.fanID == fanID }
        } else {
            requests.removeAll()
        }
        requests.append(request)
        return request.id
    }

    func remove(_ id: UUID) -> Bool {
        guard let index = requests.firstIndex(where: { $0.id == id }) else { return false }
        requests.remove(at: index)
        return true
    }

    func removeAll() {
        requests.removeAll()
    }

    func beginApplying() -> Bool {
        guard !isApplying else { return false }
        isApplying = true
        return true
    }

    func finishApplying() {
        isApplying = false
        let pendingWaiters = waiters
        waiters.removeAll(keepingCapacity: true)
        for waiter in pendingWaiters {
            waiter.resume()
        }
    }

    func waitForApplyingToFinish() async {
        while isApplying {
            await withCheckedContinuation { waiters.append($0) }
        }
    }

    func readyIntent(for id: UUID, after startup: Task<Void, Never>?) async -> Intent? {
        // Coalesce a burst before touching the SMC. Let an in-flight write finish.
        do {
            try await Task.sleep(for: .milliseconds(180))
        } catch {
            return nil
        }
        // Debounce during startup, then check which request survived the wait.
        await startup?.value
        while isApplying, requests.contains(where: { $0.id == id }) {
            await withCheckedContinuation { waiters.append($0) }
        }
        guard !Task.isCancelled else { return nil }
        return requests.first(where: { $0.id == id })?.control
    }
}
