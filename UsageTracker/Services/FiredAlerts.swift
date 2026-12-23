import Foundation

/// Which limit alerts have been sent, so a poll does not repeat them (`UsageNotifier` keeps it in
/// the preferences). One that macOS would not show is neither sent nor remembered (spec 2026-12-23
/// UX pass § U2): once notifications are allowed it comes, if it is still true.
struct FiredAlerts: Equatable, Sendable {
    /// The warning each window has fired at, by "provider:window".
    var levels: [String: Int] = [:]
    /// The window each time-based alert last fired for, by its reset time: a poll does not repeat
    /// the nudge, a new window can nudge again.
    var windows: [String: Double] = [:]
    /// The windows that stood at their limit and have not been told to be back, by
    /// "provider:window" (`LimitAlertRules`).
    var usedUp: [String: UsedUpMark] = [:]

    /// Two reset times this close are the same window. The stamp is a double that round-trips
    /// through the preferences plist and comes from a server field that nothing stops from moving
    /// by a fraction of a second between polls; an exact inequality would replay the alert on every
    /// poll if it did.
    static let windowMatchTolerance: TimeInterval = 2

    /// The warning to send now for a window's reading, by the percent the user is shown; nil for
    /// none. A reading that fell back re-arms its warning whatever macOS shows.
    mutating func threshold(_ key: String, percent: Double, mid: Int, high: Int, canDeliver: Bool) -> Int? {
        switch UsageNotifier.thresholdOutcome(
            percent: PercentDisplay.whole(percent) ?? 0, lastFired: levels[key] ?? 0, mid: mid, high: high
        ) {
        case .fire(let level):
            guard canDeliver else { return nil }
            levels[key] = level
            return level
        case .rearm(let level):
            levels[key] = level
            return nil
        case .unchanged:
            return nil
        }
    }

    /// Whether a nudge about a window goes out now: once for each, identified by its reset time.
    mutating func once(_ key: String, window: Date, now: Date, canDeliver: Bool) -> Bool {
        let stamp = window.timeIntervalSince1970
        if let fired = windows[key], abs(fired - stamp) < Self.windowMatchTolerance { return false }
        guard canDeliver else { return false }
        windows[key] = stamp
        // Entries for windows long past are dead weight; drop them as we go.
        let cutoff = now.addingTimeInterval(-24 * 3600).timeIntervalSince1970
        windows = windows.filter { $0.value >= cutoff }
        return true
    }
}
