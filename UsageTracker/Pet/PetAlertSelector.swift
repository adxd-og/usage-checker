import Foundation

/// The reading the pet and the ears alarm for (notch-island spec 2026-10-29 § 3.5 "Alert
/// selector", § 3.6): one window of one provider, at the user's final warning or more.
struct PetAlert: Equatable, Sendable {
    let serviceID: String
    /// The provider's name as its tile shows it ("Claude").
    let serviceName: String
    let bucket: UsageBucket
    /// When the provider can be used again, where the window is used up
    /// (`ServiceSnapshot.backAt(_:now:)`); the window's own reset unless another one is back later.
    let back: Date

    init(serviceID: String, serviceName: String, bucket: UsageBucket, back: Date? = nil) {
        self.serviceID = serviceID
        self.serviceName = serviceName
        self.bucket = bucket
        self.back = back ?? bucket.resetsAt
    }

    /// The used percent, 0…100: what the ear and the mood line print through `PercentDisplay`.
    var usedPercent: Double { bucket.clampedPercent }
}

/// Which reading the pet alarms for (notch-island spec 2026-10-29 § 3.5, § 3.9
/// `PetAlertSelector`). Eligible: the live windows of enabled providers (never a last-known one,
/// `ServiceSnapshot.isLastKnown`), except prepaid credit pools and promotional pools, and except model-scoped
/// windows, as in `UsageNotifier.watchableBuckets` and `headlinePercent`: a saturated "Fable only"
/// is not the limit, and can sit at 100 % for days with nothing to act on (ruling R2, which narrows
/// § 3.5). Unless scoping is all a provider has: then its per-model windows are its
/// limits. A self-set budget (`AppState.payAsYouGoBudgetBucketID`) counts. It fires at the final
/// warning the user set in Settings › Notifications (spec 2026-12-23 UX pass § U2, O31); the
/// highest used percent wins, ties going to the provider shown first, then to the shorter
/// window, then to the provider's own order. It is not the tile's hero: a 92 % week wins over
/// the 40 % session the tile leads with. Pure.
enum PetAlertSelector {
    /// The alert among `services` (the snapshot's, in display order), or nil. `finalWarning` is
    /// the used percent a window alarms from (`SettingsStore.finalWarningPercent`), and has no
    /// default. `enabledIDs` is the set switched on this moment (`AppState.switchedOnIDs`); nil,
    /// before the first poll, limits nothing. `now` is what a window Claude Code feeds is dated
    /// against: current for an hour and until its reset, also while Claude's own fetch fails.
    static func alert(
        in services: [ServiceSnapshot], finalWarning: Double, enabledIDs: Set<String>?, now: Date = Date()
    ) -> PetAlert? {
        var best: (alert: PetAlert, rank: Rank)?
        for (order, service) in services.enumerated() {
            if let enabledIDs, !enabledIDs.contains(service.id) { continue }
            let hasCoreWindow = service.buckets.contains { !$0.isBonusPool && $0.kind != .modelSpecific }
            for (index, bucket) in service.buckets.enumerated()
            where !bucket.isBonusPool
                && !service.isLastKnown(bucket, now: now)
                && LimitStatusCopy.isNearLimit(bucket.clampedPercent, finalWarning: finalWarning)
                && (!hasCoreWindow || bucket.kind != .modelSpecific) {
                let rank = Rank(
                    percent: bucket.clampedPercent,
                    order: order,
                    length: bucket.windowDuration ?? .infinity,
                    index: index
                )
                if best.map({ rank.beats($0.rank) }) ?? true {
                    let alert = PetAlert(
                        serviceID: service.id, serviceName: service.displayName, bucket: bucket,
                        back: service.backAt(bucket, now: now)
                    )
                    best = (alert, rank)
                }
            }
        }
        return best?.alert
    }

    /// How a candidate ranks: more used, then the provider shown first, then the shorter
    /// window (unknown length counts as longest), then the provider's own order.
    private struct Rank {
        let percent: Double
        let order: Int
        let length: TimeInterval
        let index: Int

        func beats(_ other: Rank) -> Bool {
            if percent != other.percent { return percent > other.percent }
            if order != other.order { return order < other.order }
            if length != other.length { return length < other.length }
            return index < other.index
        }
    }
}
