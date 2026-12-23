import Foundation

/// The switches of Settings › Notifications that govern the limit alerts.
struct LimitAlertSettings: Equatable, Sendable {
    /// "Notify when limits get close".
    var limits = false
    /// "Tell me when a limit is about to reset or is back".
    var reset = false
    /// "Warn when a limit is burning fast".
    var pace = false
    /// "Tell me when a week ends mostly unused".
    var unusedWeek = false
    /// The two warnings, in used percent. Whatever is stored, the step reads it into its range.
    var firstWarning = SettingsStore.Defaults.threshold80
    var finalWarning = SettingsStore.Defaults.threshold95

    /// Whether the timing alerts are offered: only to someone who wants to hear of limits at all.
    /// The page shows their section by it, the notifier sends by it.
    var offersTiming: Bool { limits }
    var isBack: Bool { offersTiming && reset }
    var runsOutEarly: Bool { offersTiming && pace }
    var mostlyUnused: Bool { offersTiming && unusedWeek }
}

extension LimitAlertSettings {
    @MainActor
    init(_ settings: SettingsStore) {
        self.init(
            limits: settings.notificationsEnabled,
            reset: settings.resetAlertsEnabled,
            pace: settings.paceAlertsEnabled,
            unusedWeek: settings.unusedWeekAlertsEnabled,
            firstWarning: settings.firstWarning,
            finalWarning: settings.finalWarning
        )
    }
}

/// A limit alert to send now, and the window it is about.
struct LimitAlert: Equatable, Sendable {
    enum Kind: Equatable, Sendable {
        /// The window crossed one of the two warnings, `level` in used percent.
        case crossed(level: Int, isFinal: Bool)
        /// The window ran out and can be used again.
        case isBack
        /// At its average pace a week reaches its limit this long from now, well before it resets.
        case runsOutEarly(secondsToLimit: TimeInterval)
        /// A week resets within a day with more than half of it left.
        case mostlyUnused
    }

    /// A limit of the provider that is still used up, and when it is back.
    struct Standing: Equatable, Sendable {
        let label: String
        let back: Date
    }

    let kind: Kind
    /// The provider's name.
    let service: String
    /// The window it is about; the first of them where several came back.
    let window: UsageBucket
    /// The other windows of the provider that came back in the same poll.
    var others: [UsageBucket] = []
    /// What is still at its limit, in the order a row's "back 14:00" asks (`LimitBackRules`).
    var standing: [Standing] = []

    /// Whether it plays the critical sound: the final warning alone.
    var isCritical: Bool {
        if case .crossed(_, let isFinal) = kind { return isFinal }
        return false
    }
}

/// A window that stood at its limit, kept until its return was told. The dates are seconds since
/// 1970, as the preferences keep them.
struct UsedUpMark: Equatable, Sendable {
    /// When the window was to reset; nil when no reading at the limit has named a time.
    var resetsAt: TimeInterval?
    /// The date of the reading that had it at its limit.
    var seenAt: TimeInterval
    /// The date of the first reading below the limit since, while the reset is still ahead.
    var belowAt: TimeInterval?
    /// Set while a return waits to be told: the whole percent shown when the window came back.
    var waitsWith: Double?
    /// The next reset the readings have named while the return waits.
    var nextResetsAt: TimeInterval?

    /// How long after its reset a return is still news.
    static let memory: TimeInterval = 8 * 24 * 3600
    /// How long a fall ahead of the reset has to stand before it is believed: Codex can answer 0%
    /// for a window that is still full. The counterpart of `ProviderWatch.settle`.
    static let fallStands: TimeInterval = 5 * 60

    /// The mark after one more reading at the limit. It stays as it is while the reading says the
    /// same, so the preferences are not written at every poll.
    static func seen(_ old: UsedUpMark?, resetsAt: Date, readAt: Date) -> UsedUpMark {
        let reset: TimeInterval? = resetsAt < .distantFuture ? resetsAt.timeIntervalSince1970 : nil
        if let old, old.belowAt == nil, old.waitsWith == nil {
            guard let reset else { return old }
            if let known = old.resetsAt, abs(known - reset) < FiredAlerts.windowMatchTolerance { return old }
        }
        return UsedUpMark(resetsAt: reset ?? old?.resetsAt, seenAt: readAt.timeIntervalSince1970)
    }

    /// Whether a reading below the limit means that the window is back. One taken after the reset
    /// is enough; ahead of it, or with no reset known, one `fallStands` newer than the first has to
    /// agree.
    mutating func isBack(readAt: Date, now: Date) -> Bool {
        let read = readAt.timeIntervalSince1970, clock = now.timeIntervalSince1970
        // A stored date the clock has not reached was written by a clock that ran ahead: any reading
        // is newer than that one.
        guard read > seenAt || clock < seenAt else { return false }
        if let resetsAt, read >= resetsAt { return true }
        guard let first = belowAt, first <= clock else {
            belowAt = read
            return false
        }
        return read - first >= Self.fallStands
    }

    /// Whether a return that waited is still news: nobody has used the window since, and it has not
    /// reset once more.
    func isStillNews(percent: Int, now: Date) -> Bool {
        Double(percent) <= waitsWith ?? 0 && now.timeIntervalSince1970 < nextResetsAt ?? .infinity
    }

    /// Notes the window's next reset once a reading names one, where it is not the one known.
    mutating func noteNextReset(_ resetsAt: Date, now: Date) {
        guard resetsAt > now, resetsAt < .distantFuture else { return }
        let reset = resetsAt.timeIntervalSince1970
        if let known = nextResetsAt, abs(known - reset) < FiredAlerts.windowMatchTolerance { return }
        nextResetsAt = reset
    }

    func isForgotten(now: Date) -> Bool {
        now.timeIntervalSince1970 > max(resetsAt ?? seenAt, seenAt) + Self.memory
    }
}

extension UsedUpMark {
    /// As the preferences keep it.
    var stored: [String: Double] {
        var values = ["seenAt": seenAt]
        values["resetsAt"] = resetsAt
        values["belowAt"] = belowAt
        values["waitsWith"] = waitsWith
        values["nextResetsAt"] = nextResetsAt
        return values
    }

    /// nil for what no run of the app has written: a figure that is no number, a date past `latest`.
    init?(stored: [String: Double], latest: TimeInterval) {
        guard let seenAt = stored["seenAt"], stored.values.allSatisfy(\.isFinite) else { return nil }
        self.init(
            resetsAt: stored["resetsAt"], seenAt: seenAt, belowAt: stored["belowAt"],
            waitsWith: stored["waitsWith"], nextResetsAt: stored["nextResetsAt"]
        )
        let dates: [TimeInterval?] = [resetsAt, seenAt, belowAt, nextResetsAt]
        guard dates.allSatisfy({ ($0 ?? 0) <= latest }) else { return nil }
    }
}

extension LimitBackRules.Window {
    /// A window of the app's own snapshot, as the rule asks for it.
    init(_ window: UsageBucket) {
        self.init(
            percent: window.utilization, resetsAt: window.resetsAt, kind: window.kind.rawValue,
            isBonusPool: window.isBonusPool
        )
    }
}

/// The limit alerts of one poll: the two warnings, and those a session window's last half hour
/// cannot give (spec 2026-12-23 features 4.5 § F6). Pure: the stored marks and the poll's services go
/// in, the alerts to send and the marks to keep come out. The session's two nudges read the history
/// and stay with `UsageNotifier.evaluatePacing`.
enum LimitAlertRules {
    /// A window that ran out is back below this, by the whole percent shown: the margin the
    /// warnings are armed again with.
    static let backBelow = 100 - UsageNotifier.rearmMargin

    /// One poll. Without a network no timing alert is sent and no mark moves.
    static func take(
        _ services: [ServiceSnapshot], fired: FiredAlerts, now: Date, isOnline: Bool, inQuiet: Bool,
        canDeliver: Bool, settings: LimitAlertSettings
    ) -> (alerts: [LimitAlert], fired: FiredAlerts) {
        var next = fired
        // In quiet hours the levels are not looked at, so a warning comes when they end.
        var alerts = settings.limits && !inQuiet
            ? warnings(services, fired: &next, now: now, canDeliver: canDeliver, settings: settings) : []
        if isOnline {
            alerts += timing(services, fired: &next, now: now, canSpeak: canDeliver && !inQuiet, wanted: settings)
        }
        return (alerts, next)
    }

    private static func warnings(
        _ services: [ServiceSnapshot], fired next: inout FiredAlerts, now: Date, canDeliver: Bool,
        settings: LimitAlertSettings
    ) -> [LimitAlert] {
        let final = WarningThresholds.final(stored: settings.finalWarning)
        let first = WarningThresholds.first(stored: settings.firstWarning, final: final)
        var alerts: [LimitAlert] = []
        for service in UsageNotifier.alertableServices(services, now: now) {
            for window in UsageNotifier.watchableBuckets(for: service) {
                guard let level = next.threshold(
                    "\(service.id):\(window.id)", percent: window.clampedPercent, mid: first, high: final,
                    canDeliver: canDeliver
                ) else { continue }
                alerts.append(LimitAlert(
                    kind: .crossed(level: level, isFinal: level >= final), service: service.displayName, window: window
                ))
            }
        }
        return alerts
    }

    static let weekLengths: ClosedRange<TimeInterval> = (6 * 24 * 3600)...(8 * 24 * 3600)
    /// A week younger than this has no pace worth speaking of.
    static let weekMinimumAge: TimeInterval = 24 * 3600
    /// Half of a week, in the whole percent shown.
    static let weekHalf = 50
    /// How long before its reset a week has to run out to be news.
    static let earlyMargin: TimeInterval = 12 * 3600
    /// How close to its reset a week with much left is news.
    static let unusedLead: TimeInterval = 24 * 3600
    /// A week's reset that moves by a second or an hour is still that week's: the next is seven days
    /// away.
    static let weekMatchTolerance: TimeInterval = 24 * 3600

    /// `canSpeak` is false in quiet hours and while macOS would not show a banner: an alert then
    /// waits, and is sent later if it is still true. A window nobody can speak for now fires nothing
    /// and clears nothing.
    private static func timing(
        _ services: [ServiceSnapshot], fired next: inout FiredAlerts, now: Date, canSpeak: Bool,
        wanted: LimitAlertSettings
    ) -> [LimitAlert] {
        var alerts: [LimitAlert] = []
        next.usedUp = next.usedUp.filter { !$0.value.isForgotten(now: now) }

        for service in services {
            guard let current = UsageNotifier.alertable(service, now: now) else { continue }
            // The pay-as-you-go budget is a sum the user set: it neither runs out nor comes back.
            let windows = UsageNotifier.watchableBuckets(for: current)
                .filter { $0.id != AppState.payAsYouGoBudgetBucketID }
            let back = returned(
                windows, of: current, marks: &next.usedUp, now: now, canSpeak: canSpeak, isWanted: wanted.isBack
            )
            if let window = back.first {
                alerts.append(LimitAlert(
                    kind: .isBack, service: service.displayName, window: window, others: Array(back.dropFirst()),
                    standing: standing(of: service, now: now)
                ))
            }
            for window in windows {
                let key = "\(service.id):\(window.id)"
                if wanted.runsOutEarly,
                   let secondsToLimit = runsOutEarly(window, serviceID: service.id, now: now),
                   next.once(
                       "weekpace:\(key)", window: window.resetsAt, now: now, canDeliver: canSpeak,
                       tolerance: weekMatchTolerance
                   ) {
                    alerts.append(LimitAlert(
                        kind: .runsOutEarly(secondsToLimit: secondsToLimit), service: service.displayName, window: window
                    ))
                }
                if wanted.mostlyUnused, endsMostlyUnused(window, serviceID: service.id, now: now),
                   next.once(
                       "unused:\(key)", window: window.resetsAt, now: now, canDeliver: canSpeak,
                       tolerance: weekMatchTolerance
                   ) {
                    alerts.append(LimitAlert(kind: .mostlyUnused, service: service.displayName, window: window))
                }
            }
        }
        return alerts
    }

    /// A limit that runs for about a week, by its length. The kind is not the test: Grok's and
    /// Mistral's `.weekly` are billing months. The length has to be stated, because `windowDuration`
    /// takes any `.weekly` without one for seven days; Claude states none, and its key names it.
    static func isWeekLong(_ window: UsageBucket, serviceID: String) -> Bool {
        guard !window.isBonusPool, window.id != AppState.payAsYouGoBudgetBucketID else { return false }
        if let length = window.windowLength, length > 0 { return weekLengths.contains(length) }
        return serviceID == ClaudeOAuthProvider.serviceID && window.id.hasPrefix("seven_day")
    }

    /// How long until a week reaches its limit at its average pace since it began, when that is more
    /// than `earlyMargin` before its reset; nil otherwise. The half-hour burn rate the session
    /// warning uses says nothing about a week.
    static func runsOutEarly(_ window: UsageBucket, serviceID: String, now: Date) -> TimeInterval? {
        guard isWeekLong(window, serviceID: serviceID), let length = window.windowDuration,
              window.elapsedFraction(now: now) != nil, !LimitStatusCopy.isUsedUp(window),
              (PercentDisplay.whole(window.clampedPercent) ?? 0) >= weekHalf
        else { return nil }
        let untilReset = window.resetsAt.timeIntervalSince(now)
        let elapsed = length - untilReset
        guard elapsed >= weekMinimumAge else { return nil }
        let secondsToLimit = (100 - window.clampedPercent) / window.clampedPercent * elapsed
        return untilReset - secondsToLimit > earlyMargin ? secondsToLimit : nil
    }

    /// Whether a week resets within a day with more than half of it unused, by the percent shown.
    static func endsMostlyUnused(_ window: UsageBucket, serviceID: String, now: Date) -> Bool {
        let untilReset = window.resetsAt.timeIntervalSince(now)
        guard isWeekLong(window, serviceID: serviceID), untilReset > 0, untilReset <= unusedLead,
              let percent = PercentDisplay.whole(window.clampedPercent)
        else { return false }
        return percent < weekHalf
    }

    /// Whether a session window about to reset says so. One that ran out says that it is back
    /// instead, minutes later; an older window's mark says nothing about this one.
    static func saysAboutToReset(_ key: String, resetsAt: Date, wanted: Bool, fired: FiredAlerts) -> Bool {
        guard let marked = fired.usedUp[key]?.resetsAt else { return wanted }
        return wanted && abs(marked - resetsAt.timeIntervalSince1970) >= FiredAlerts.windowMatchTolerance
    }

    /// The windows to call back now, in the provider's order. A window at its limit is marked
    /// whatever may be said: that it ran out is a fact.
    private static func returned(
        _ windows: [UsageBucket], of service: ServiceSnapshot, marks: inout [String: UsedUpMark],
        now: Date, canSpeak: Bool, isWanted: Bool
    ) -> [UsageBucket] {
        var back: [UsageBucket] = []
        for window in windows {
            let key = "\(service.id):\(window.id)"
            let readAt = window.asOf ?? service.fetchedAt
            if LimitStatusCopy.isUsedUp(window) {
                marks[key] = UsedUpMark.seen(marks[key], resetsAt: window.resetsAt, readAt: readAt)
                continue
            }
            guard var mark = marks[key] else { continue }
            let percent = PercentDisplay.whole(window.clampedPercent) ?? 0
            if mark.waitsWith == nil {
                guard percent < backBelow else { continue }
                let isBack = mark.isBack(readAt: readAt, now: now)
                marks[key] = mark
                guard isBack else { continue }
                mark.waitsWith = Double(percent)
            }
            // Told, switched off, or used since: each settles the mark. Switching on later must not
            // announce an old return.
            marks[key] = nil
            guard isWanted, mark.isStillNews(percent: percent, now: now) else { continue }
            if canSpeak {
                back.append(window)
            } else {
                mark.noteNextReset(window.resetsAt, now: now)
                marks[key] = mark
            }
        }
        return back
    }

    /// What is still at its limit, last-known windows included: the set and the order of a row's
    /// "back 14:00", so a row and a banner cannot disagree.
    private static func standing(of service: ServiceSnapshot, now: Date) -> [LimitAlert.Standing] {
        let out: [(label: String, tier: Int, back: Date)] = service.buckets.compactMap { window in
            LimitBackRules.standing(LimitBackRules.Window(window), now: now)
                .map { (label: window.label, tier: $0.tier, back: $0.back) }
        }
        return out
            .sorted { $0.tier == $1.tier ? $0.back > $1.back : $0.tier < $1.tier }
            .map { LimitAlert.Standing(label: $0.label, back: $0.back) }
    }
}
