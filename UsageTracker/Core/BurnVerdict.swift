import Foundation

/// Answers the question the burn rate is actually for: will I hit the limit
/// before the window resets, or can I keep going at this pace?
struct BurnVerdict: Equatable {
    let willHit: Bool
    let text: String

    /// What a provider's page and the Overview say about its session. A last-known window can't be
    /// extrapolated: its number stopped, whatever the last slope said. One that is current all the same
    /// (`ServiceSnapshot.isLastKnown`) is judged like any other while the provider's own fetch fails.
    static func make(burn: BurnRatePrediction?, for service: ServiceSnapshot, now: Date = Date()) -> BurnVerdict? {
        make(
            burn: burn,
            sessionBuckets: service.buckets.filter { $0.kind == .session && !service.isLastKnown($0, now: now) },
            now: now
        )
    }

    static func make(burn: BurnRatePrediction?, sessionBuckets: [UsageBucket], now: Date = Date()) -> BurnVerdict? {
        guard let burn, !burn.isStale(at: now),
              let secs = burn.secondsToLimit,
              let bucket = sessionBuckets.first(where: { $0.id == burn.bucketId }),
              // A used-up window has no pace left to extrapolate: its phrase says when it is back.
              !LimitStatusCopy.isUsedUp(bucket.clampedPercent)
        else { return nil }
        if bucket.resetsAt < .distantFuture, secs >= bucket.resetsAt.timeIntervalSince(now) {
            return BurnVerdict(willHit: false, text: "At this pace you won't hit the limit before reset")
        }
        return BurnVerdict(willHit: true, text: "At this pace, limit in ~\(DurationCopy.compact(secs))")
    }
}
