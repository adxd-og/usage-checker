import Foundation

/// When a used-up limit is back (spec 2026-12-23 features 4.5 § F5): one rule for the app's rows,
/// asked with its snapshot's windows, and for the MCP server's sentence, asked with the file's.
enum LimitBackRules {
    struct Window: Equatable, Sendable {
        let percent: Double
        let resetsAt: Date?
        /// `BucketKind.rawValue`; nil counts as "other".
        let kind: String?
        /// A pool that stops nothing when it is empty (`UsageBucket.isBonusPool`).
        let isBonusPool: Bool
    }

    /// Asked in this order. The session and the week stop every model, so the later of the two
    /// decides; a model's own window counts when neither of them is full.
    private static let tiers: [Set<String>] = [["session", "weekly"], ["modelSpecific"], ["other"]]

    /// nil when no window stands at 100% with a reset to come.
    static func back(_ windows: [Window], now: Date) -> Date? {
        let full = windows.compactMap { standing($0, now: now) }
        guard let first = full.map({ $0.tier }).min() else { return nil }
        return full.filter { $0.tier == first }.map { $0.back }.max()
    }

    /// Where a window that stands at 100% with a reset to come is in that order, and when it is
    /// back; nil for any other.
    static func standing(_ window: Window, now: Date) -> (tier: Int, back: Date)? {
        guard !window.isBonusPool, window.percent >= 100,
              let reset = window.resetsAt, reset > now, reset < Date.distantFuture.addingTimeInterval(-1),
              let tier = tiers.firstIndex(where: { $0.contains(window.kind ?? "other") })
        else { return nil }
        return (tier, toTheMinute(reset))
    }

    /// Claude's reset time moves by a fraction of a second between polls.
    private static func toTheMinute(_ date: Date) -> Date {
        Date(timeIntervalSince1970: (date.timeIntervalSince1970 / 60).rounded() * 60)
    }
}
