import Foundation

/// The one check on what a provider's server said, where its answer enters the app (spec
/// 2026-12-23 backlog closure § P3, The intake). A provider can send any number a `Double`
/// holds, and one nobody expected used to stop the app, or keep `status.json` and
/// `last-known.json` from being written.
///
/// Called in three places: at the end of `ProviderCoordinator.snapshot`, on every service of
/// the poll; in `StatusLineMergeRules.merge`, on the Claude service the status line fed; and in
/// `LastKnownStore.load`, on what an earlier run stored. No other server reading reaches
/// `AppState`; the pay-as-you-go budget window is built there from the local log's dollars and
/// does not pass here. Checking a checked service changes nothing.
///
/// A window's id is never touched: history, the widget and the alerts are keyed by it.
enum ServerReadingRules {
    /// The lengths a limit window can have. Past them the provider's figure is dropped and the
    /// window runs as long as its kind (`UsageBucket.windowDuration`): `LimitShareRules` keeps
    /// one entry per half hour of a window, at every poll.
    static let windowLengths: ClosedRange<TimeInterval> = 60...(366 * 24 * 3600)

    /// The most dollars one week can have cost; a figure above it is no reading.
    static let maximumWeekCost: Double = 10_000_000

    /// The most characters of a state's message that are kept, the ellipsis included. A
    /// provider's error can be a whole response body.
    static let maximumMessageLength = 200

    /// The earliest date a reading can name: 2000-01-01 00:00 UTC. A server's 0 reads as 1970,
    /// and a reset there said "resets now" for good.
    static let earliestDate = Date(timeIntervalSince1970: 946_684_800)

    /// How far ahead of now a reset can be: a hundred years, counted as 36 525 days.
    static let furthestReset: TimeInterval = 100 * 365.25 * 24 * 3600

    static func checked(_ service: ServiceSnapshot, now: Date) -> ServiceSnapshot {
        ServiceSnapshot(
            id: service.id,
            displayName: service.displayName,
            icon: service.icon,
            plan: service.plan.flatMap { TerminalString.name($0) },
            accountLabel: service.accountLabel.flatMap { TerminalString.name($0) },
            buckets: service.buckets.compactMap { checked($0, now: now) },
            extraUsage: service.extraUsage.flatMap { checked($0) },
            weekCost: service.weekCost.flatMap { $0.isFinite && $0 <= maximumWeekCost ? $0 : nil },
            state: service.state,
            stateMessage: service.stateMessage.flatMap { message($0) },
            fetchedAt: service.fetchedAt,
            retryAfter: service.retryAfter,
            isCarriedOver: service.isCarriedOver,
            signedOutReason: service.signedOutReason
        )
    }

    /// One window, or nil when its percent is no number: `JSONEncoder` refuses one, and the
    /// whole file with it. A finite percent stays as sent; a spend limit can read 104 %. A
    /// credit pool goes with its dollars: it is drawn by them, and a bare percent would lead
    /// the headline as a limit. Any other window only loses its allowance.
    private static func checked(_ bucket: UsageBucket, now: Date) -> UsageBucket? {
        guard bucket.utilization.isFinite, bucket.credit.map(isFinite) ?? true else { return nil }
        return UsageBucket(
            id: bucket.id,
            label: TerminalString.name(bucket.label) ?? fallbackLabel(bucket.kind),
            utilization: bucket.utilization,
            resetsAt: reset(bucket.resetsAt, now: now),
            kind: bucket.kind,
            windowLength: bucket.windowLength.flatMap { windowLengths.contains($0) ? $0 : nil },
            credit: bucket.credit,
            source: bucket.source,
            asOf: bucket.asOf,
            allowance: bucket.allowance.flatMap { isFinite($0) ? $0 : nil }
        )
    }

    /// `sent`, or `.distantFuture`, the app's "no reset", when no window can reset then.
    /// `.distantFuture` itself is past the range and comes out as it went in. A reset that has
    /// just passed stays: a kept window's always has. Not in the JSON decoder, where throwing
    /// would lose the whole window and most providers' dates never pass.
    private static func reset(_ sent: Date, now: Date) -> Date {
        guard sent >= earliestDate, sent <= now.addingTimeInterval(furthestReset) else { return .distantFuture }
        return sent
    }

    /// What a window is called when its label has nothing to show: the app's own words for its
    /// kind.
    static func fallbackLabel(_ kind: BucketKind) -> String {
        switch kind {
        case .session: return "Current session"
        case .weekly: return "Weekly"
        case .modelSpecific: return "Model-specific"
        case .other: return "Usage"
        }
    }

    /// Why a provider is not reporting, as it may be shown: a sentence, so `TerminalString.clean`
    /// and not `name`, held to `maximumMessageLength`. nil when nothing in it can be seen
    /// (`clean` answers `unseen`), and the state's own words stand alone.
    static func message(_ raw: String) -> String? {
        let shown = TerminalString.clean(raw)
        guard !shown.isEmpty, shown != TerminalString.unseen else { return nil }
        guard shown.count > maximumMessageLength else { return shown }
        return String(shown.prefix(maximumMessageLength - 1)) + "…"
    }

    /// Whether a pool's dollars are numbers.
    private static func isFinite(_ pool: CreditPool) -> Bool {
        pool.usedDollars.isFinite && pool.limitDollars.isFinite
    }

    /// The spend limit. Its dollars are the reading and its percent the bar beside them, so a
    /// percent that is no number goes to the end of the bar it overflowed to and the dollars
    /// stay; without the dollars there is nothing to show.
    private static func checked(_ limit: ExtraUsage) -> ExtraUsage? {
        guard limit.monthlyLimit.isFinite, limit.usedCredits.isFinite else { return nil }
        guard !limit.utilization.isFinite else { return limit }
        return ExtraUsage(
            isEnabled: limit.isEnabled,
            monthlyLimit: limit.monthlyLimit,
            usedCredits: limit.usedCredits,
            utilization: limit.utilization > 0 ? 100 : 0
        )
    }
}
