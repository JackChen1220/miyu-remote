import Foundation

public enum BackPressAction: Equatable { case none, shortPress, clearAll }

/// Defer the short action until release so a long press never deletes one
/// character before clearing the field. Threshold delivery is idempotent.
public struct BackPressGesture {
    public let threshold: TimeInterval
    private var started: TimeInterval?
    private var fired = false
    public init(threshold: TimeInterval = 0.8) { self.threshold = threshold }
    public mutating func press(now: TimeInterval) { started = now; fired = false }
    public mutating func thresholdReached(now: TimeInterval) -> BackPressAction {
        guard let started, !fired, now - started >= threshold else { return .none }
        fired = true; return .clearAll
    }
    public mutating func release(now: TimeInterval) -> BackPressAction {
        guard let started else { return .none }
        defer { cancel() }
        if fired { return .none }
        return now - started >= threshold ? .clearAll : .shortPress
    }
    public mutating func cancel() { started = nil; fired = false }
}
