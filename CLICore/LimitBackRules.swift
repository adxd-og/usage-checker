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
        let full = windows.filter { !$0.isBonusPool && $0.percent >= 100 }
        for kinds in tiers {
            let resets = full.filter { kinds.contains($0.kind ?? "other") }
                .compactMap(\.resetsAt)
                .filter { $0 > now && $0 < Date.distantFuture.addingTimeInterval(-1) }
            if let latest = resets.max() { return toTheMinute(latest) }
        }
        return nil
    }

    /// Claude's reset time moves by a fraction of a second between polls.
    private static func toTheMinute(_ date: Date) -> Date {
        Date(timeIntervalSince1970: (date.timeIntervalSince1970 / 60).rounded() * 60)
    }
}
