import Foundation

/// Answers the question the burn rate is actually for: will I hit the limit
/// before the window resets, or can I keep going at this pace?
struct BurnVerdict: Equatable {
    let willHit: Bool
    let text: String

    static func make(burn: BurnRatePrediction?, sessionBuckets: [UsageBucket], now: Date = Date()) -> BurnVerdict? {
        guard let burn, !burn.isStale,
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
