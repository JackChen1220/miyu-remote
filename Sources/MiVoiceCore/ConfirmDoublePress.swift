import Foundation

public enum ConfirmPressIntent: Equatable { case send, steer, ignore }

/// Only a successful send can arm a double press. Blocked/early confirms do not.
public struct ConfirmDoublePress {
    private var sent: (pid: Int32, time: TimeInterval)?
    private var cooldown: (pid: Int32, until: TimeInterval)?
    public let interval: TimeInterval = 0.45
    public init() {}
    public mutating func press(now: TimeInterval, pid: Int32, isCodex: Bool) -> ConfirmPressIntent {
        guard isCodex else { reset(); return .send }
        if let cooldown, cooldown.pid == pid, now <= cooldown.until { return .ignore }
        if let sent, sent.pid == pid, now >= sent.time, now - sent.time <= interval {
            self.sent = nil; cooldown = (pid, now + interval); return .steer
        }
        sent = nil; cooldown = nil; return .send
    }
    public mutating func didSend(now: TimeInterval, pid: Int32, isCodex: Bool) {
        sent = isCodex ? (pid, now) : nil
    }
    public mutating func reset() { sent = nil; cooldown = nil }
}

public struct CodexQueueCandidate: Equatable {
    public let position: Int
    public let enabled: Bool
    public init(position: Int, enabled: Bool) { self.position = position; self.enabled = enabled }
}
public enum CodexQueueSelection {
    public static func newest(_ candidates: [CodexQueueCandidate]) -> Int? {
        guard let highest = candidates.map(\.position).max(), highest > 0 else { return nil }
        let matches = candidates.indices.filter { candidates[$0].position == highest }
        guard matches.count == 1, candidates[matches[0]].enabled else { return nil }
        return matches[0]
    }
}
