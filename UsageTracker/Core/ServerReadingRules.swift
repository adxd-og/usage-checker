import Foundation

/// The one check on what a provider's server said, where its answer enters the app (spec
/// 2026-12-23 backlog closure § P3, The intake). A provider can send any number a `Double`
/// holds, and one nobody expected used to stop the app, or keep `status.json` and
/// `last-known.json` from being written.
///
/// Called in three places: at the end of `ProviderCoordinator.snapshot`, on every service of
/// the poll; in `StatusLineMergeRules.merge`, on the Claude service the status line fed; and in
/// `LastKnownStore.load`, on what an earlier run stored. Nothing else puts a reading into
/// `AppState`. Checking a checked service changes nothing.
///
/// A window's id is never touched: history, the widget and the alerts are keyed by it.
enum ServerReadingRules {
    /// The lengths a limit window can have. Past them the provider's figure is dropped and the
    /// window runs as long as its kind (`UsageBucket.windowDuration`): `LimitShareRules` keeps
    /// one entry per half hour of a window, at every poll.
    static let windowLengths: ClosedRange<TimeInterval> = 60...(366 * 24 * 3600)

    /// The most dollars one week can have cost; a figure above it is no reading.
    static let maximumWeekCost: Double = 10_000_000

    static func checked(_ service: ServiceSnapshot, now: Date) -> ServiceSnapshot {
        ServiceSnapshot(
            id: service.id,
            displayName: service.displayName,
            icon: service.icon,
            plan: service.plan,
            accountLabel: service.accountLabel,
            buckets: service.buckets.compactMap { checked($0, now: now) },
            extraUsage: service.extraUsage,
            weekCost: service.weekCost.flatMap { $0.isFinite && $0 <= maximumWeekCost ? $0 : nil },
            state: service.state,
            stateMessage: service.stateMessage,
            fetchedAt: service.fetchedAt,
            retryAfter: service.retryAfter,
            isCarriedOver: service.isCarriedOver,
            signedOutReason: service.signedOutReason
        )
    }

    /// One window, or nil when its percent is no number: `JSONEncoder` refuses one, and the
    /// whole file with it. A finite percent stays as sent; a spend limit can read 104 %.
    private static func checked(_ bucket: UsageBucket, now: Date) -> UsageBucket? {
        guard bucket.utilization.isFinite else { return nil }
        return UsageBucket(
            id: bucket.id,
            label: bucket.label,
            utilization: bucket.utilization,
            resetsAt: bucket.resetsAt,
            kind: bucket.kind,
            windowLength: bucket.windowLength.flatMap { windowLengths.contains($0) ? $0 : nil },
            credit: bucket.credit,
            source: bucket.source,
            asOf: bucket.asOf,
            allowance: bucket.allowance
        )
    }
}
