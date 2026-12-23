import Combine
import Foundation
import UserNotifications

/// `NSObject` only because `UNUserNotificationCenterDelegate` refines
/// `NSObjectProtocol`: the agent banners need a delegate to route their **Open**
/// action, and the notification centre will only talk to an Objective-C object.
@MainActor
final class UsageNotifier: NSObject {
    static let shared = UsageNotifier()

    /// Which limit alerts have been sent, persisted so a restart (or an app update) doesn't
    /// replay every one the user has seen.
    private var fired: FiredAlerts {
        didSet {
            if fired.levels != oldValue.levels { UserDefaults.standard.set(fired.levels, forKey: Self.firedLevelsKey) }
            if fired.windows != oldValue.windows { UserDefaults.standard.set(fired.windows, forKey: Self.firedWindowsKey) }
            if fired.usedUp != oldValue.usedUp { UserDefaults.standard.set(fired.storedUsedUp, forKey: Self.usedUpWindowsKey) }
        }
    }

    /// What macOS lets Brioche show, asked once per poll: an alert it would not show is not sent.
    /// Injected in `startAgentNotifications`, like the broker.
    private var access: NotificationAccessClient = .live

    /// Session ids that currently have a "needs you" banner on screen. Not
    /// persisted: a banner does not survive a relaunch, so neither should the
    /// record of it.
    private var notifiedNeedsYou: Set<String> = []
    /// The same for the "stopped" banner of a turn that ended on an error.
    private var notifiedStopped: Set<String> = []
    private var agentSessionsObserver: AnyCancellable?
    private lazy var finishedBanners = FinishedBanners(send: { [weak self] in self?.agentDone($0) })

    /// The broker whose held requests this notifier banners. Injected in
    /// `startAgentNotifications` so a caller can hand in another one; `.shared`
    /// until then, because `agentNeedsYou` may be asked before launch finishes.
    private var broker: PermissionBroker = .shared

    static let firedLevelsKey = "notifierFiredLevels"
    static let firedWindowsKey = "notifierFiredWindows"
    static let usedUpWindowsKey = "notifierUsedUpWindows"
    static let providerProblemsKey = "notifierProviderProblems"
    /// How close to a reset counts as "about to start over".
    private static let resetLead: TimeInterval = 15 * 60
    /// How far a reading has to fall below the level it fired at before that level is
    /// armed again. See `thresholdOutcome`.
    nonisolated static let rearmMargin = 3

    /// Which providers have stopped being watched, fed at every poll (spec 2026-12-23 UX pass § U2,
    /// O12). Who has been announced is kept beside the fired levels: a relaunch says nothing twice.
    private var providerWatch: ProviderWatch {
        didSet {
            guard providerWatch.announced != oldValue.announced else { return }
            UserDefaults.standard.set(providerWatch.announced, forKey: Self.providerProblemsKey)
        }
    }

    private override init() {
        fired = FiredAlerts(
            levels: UserDefaults.standard.dictionary(forKey: Self.firedLevelsKey) as? [String: Int] ?? [:],
            windows: UserDefaults.standard.dictionary(forKey: Self.firedWindowsKey) as? [String: Double] ?? [:],
            usedUp: FiredAlerts.usedUp(stored: UserDefaults.standard.dictionary(forKey: Self.usedUpWindowsKey), now: Date())
        )
        providerWatch = ProviderWatch(
            announced: UserDefaults.standard.dictionary(forKey: Self.providerProblemsKey) as? [String: String] ?? [:]
        )
        super.init()
    }

    /// The Mac slept or was locked, or came back from it: polls stopped, so a provider that was
    /// being counted out is counted anew.
    func restartProviderWatch() {
        providerWatch.restart()
    }

    /// Drops every "already fired" record. A settings reset should let the alerts speak
    /// again from the new thresholds rather than inherit the old ones' history.
    func forgetFiredState() {
        fired = FiredAlerts()
        providerWatch = ProviderWatch()
        UserDefaults.standard.removeObject(forKey: Self.providerProblemsKey)
        UserDefaults.standard.removeObject(forKey: Self.firedLevelsKey)
        UserDefaults.standard.removeObject(forKey: Self.firedWindowsKey)
        UserDefaults.standard.removeObject(forKey: Self.usedUpWindowsKey)
    }

    /// What a bucket's current reading does to its stored alert level.
    enum ThresholdOutcome: Equatable, Sendable {
        /// Crossed a level it hasn't fired at yet.
        case fire(level: Int)
        /// Fell far enough below the level it fired at to arm that level again.
        case rearm(level: Int)
        case unchanged
    }

    /// The threshold rule, with hysteresis, as a pure function — the notification centre
    /// is out of reach in tests, and this is the part worth testing.
    ///
    /// A percentage that hovers on a threshold used to alert over and over: 80 fired,
    /// 79 cleared the stored level outright, 80 fired again, every couple of minutes.
    /// Clearing now needs a real retreat — `rearmMargin` points below the level that
    /// fired — and it drops to whichever level the reading still clears, so a fall from
    /// 96% to 90% re-arms the 95% alert without replaying the 80% one.
    nonisolated static func thresholdOutcome(
        percent: Int,
        lastFired: Int,
        mid: Int,
        high: Int,
        rearmMargin: Int = UsageNotifier.rearmMargin
    ) -> ThresholdOutcome {
        let level = percent >= high ? high : (percent >= mid ? mid : 0)
        if level > lastFired { return .fire(level: level) }
        if lastFired > 0, percent < lastFired - rearmMargin { return .rearm(level: level) }
        return .unchanged
    }

    /// `isOnline`: whether the Mac had a network for this poll (`NetworkPath`).
    func evaluate(snapshot: UsageSnapshot, isOnline: Bool) async {
        let now = Date()
        let inQuiet = isInQuietHours(at: now)
        let canDeliver = await access.read().canDeliver

        // Threshold notifications
        if SettingsStore.shared.notificationsEnabled && !inQuiet {
            let thresholdHigh = SettingsStore.shared.finalWarning
            let thresholdMid = SettingsStore.shared.firstWarning

            for service in Self.alertableServices(snapshot.services, now: now) {
                for bucket in Self.watchableBuckets(for: service) {
                    guard let level = fired.threshold(
                        "\(service.id):\(bucket.id)", percent: bucket.clampedPercent,
                        mid: thresholdMid, high: thresholdHigh, canDeliver: canDeliver
                    ) else { continue }
                    fire(
                        title: Self.thresholdTitle(
                            service: service.displayName, window: bucket.label, level: level,
                            mode: SettingsStore.shared.percentMode
                        ),
                        body: Self.thresholdBody(
                            percent: bucket.clampedPercent, resetsAt: bucket.resetsAt,
                            mode: SettingsStore.shared.percentMode, now: now
                        ),
                        critical: level >= thresholdHigh
                    )
                }
            }
        }

        // Before the pacing below, which leaves a window that ran out to this step.
        let settings = SettingsStore.shared
        let limits = LimitAlertRules.take(
            snapshot.services, fired: fired, now: now, isOnline: isOnline, inQuiet: inQuiet,
            canDeliver: canDeliver, settings: LimitAlertSettings(settings)
        )
        fired = limits.fired
        for alert in limits.alerts {
            let banner = LimitAlertCopy.banner(alert, mode: settings.percentMode, now: now)
            fire(title: banner.title, body: banner.body)
        }

        await evaluatePacing(snapshot: snapshot, now: now, inQuiet: inQuiet, canDeliver: canDeliver)

        let problems = providerWatch.take(
            snapshot.services, now: now, isOnline: isOnline,
            speaks: SettingsStore.shared.providerProblemsEnabled && !inQuiet && canDeliver
        )
        if let banner = problems.banner {
            fire(
                title: banner.title, body: banner.body, identifier: banner.identifier,
                category: Self.providerProblemCategory
            )
        }
        if !problems.withdrawn.isEmpty {
            let center = UNUserNotificationCenter.current()
            center.removePendingNotificationRequests(withIdentifiers: problems.withdrawn)
            center.removeDeliveredNotifications(withIdentifiers: problems.withdrawn)
        }

        // Daily summary
        checkDailySummary(
            at: now, inQuiet: inQuiet, canDeliver: canDeliver,
            // The summary is Claude Code's log; whether those dollars are a bill is
            // Claude's account's question.
            isPayAsYouGo: snapshot.services
                .first { $0.id == "claude" }
                .map(CostCopy.isPayAsYouGo) ?? false
        )
    }

    /// Which of a service's windows a threshold alert may fire for.
    ///
    /// Bonus pools don't alert: running a free promo dry costs nothing, and a prepaid
    /// credit pool running dry hands over to the plan's own windows, which alert on
    /// their own. Model-scoped caps ("Fable only") don't page the user either, because
    /// the all-models weekly is "the" limit. Unless scoping is all a provider has:
    /// then its per-model quotas ARE its limits, so they alert, the same fallback
    /// `headlinePercent` makes. An Enterprise spend limit is a real limit and joins
    /// the list.
    ///
    /// Pure and static so the rule can be tested without the notification centre.
    nonisolated static func watchableBuckets(for service: ServiceSnapshot) -> [UsageBucket] {
        var watchable = service.buckets.filter { !$0.isBonusPool && $0.kind != .modelSpecific }
        if watchable.isEmpty {
            watchable = service.buckets.filter { !$0.isBonusPool }
        }
        if let extra = service.extraUsage, extra.isEnabled {
            watchable.append(UsageBucket(
                id: "extra_usage",
                label: extraUsageTitle(plan: service.plan),
                utilization: extra.utilization,
                resetsAt: .distantFuture,
                kind: .other
            ))
        }
        return watchable
    }

    /// The services an alert may speak for, each with the windows that are current: all of them
    /// while it reports; of one that fails, those Claude Code's status line keeps current.
    ///
    /// Any other window of a failing provider is its last reading, not a limit being approached:
    /// a session window frozen at 85% reaches its old reset time and would fire "resets
    /// in 10m, currently 85%" for a window that started over hours ago. Leaving it out of
    /// both loops also leaves its stored alert levels exactly as they were — nothing
    /// fires, nothing is re-armed, nothing is cleared — until it reports again.
    nonisolated static func alertableServices(_ services: [ServiceSnapshot], now: Date = Date()) -> [ServiceSnapshot] {
        services.compactMap { alertable($0, now: now) }
    }

    /// One service as the alerts see it; nil when none of its windows is current. A failing
    /// provider's extra usage never is: the status line does not carry it.
    nonisolated static func alertable(_ service: ServiceSnapshot, now: Date) -> ServiceSnapshot? {
        guard service.state != .ok else { return service }
        let current = service.buckets.filter { !service.isLastKnown($0, now: now) }
        guard !current.isEmpty else { return nil }
        return ServiceSnapshot(
            id: service.id, displayName: service.displayName, icon: service.icon, plan: service.plan,
            accountLabel: service.accountLabel, buckets: current, extraUsage: nil, weekCost: service.weekCost,
            state: service.state, stateMessage: service.stateMessage, fetchedAt: service.fetchedAt,
            retryAfter: service.retryAfter, isCarriedOver: service.isCarriedOver,
            signedOutReason: service.signedOutReason
        )
    }

    // MARK: - Pace and reset

    /// Two nudges a percentage can't express: "at this pace the window runs out before it
    /// resets" and "the window you're squeezed against is about to start over".
    ///
    /// Only session windows qualify. A weekly cap resets on a horizon nobody can act on,
    /// and burn rate over a week is dominated by whether you worked yesterday.
    private func evaluatePacing(snapshot: UsageSnapshot, now: Date, inQuiet: Bool, canDeliver: Bool) async {
        guard !inQuiet, SettingsStore.shared.notificationsEnabled else { return }
        let wantsPace = SettingsStore.shared.paceAlertsEnabled
        let wantsReset = SettingsStore.shared.resetAlertsEnabled
        guard wantsPace || wantsReset else { return }

        let lead = TimeInterval(max(5, SettingsStore.shared.paceAlertLeadMinutes) * 60)
        let highWaterMark = Double(SettingsStore.shared.firstWarning)
        // Fetched lazily and at most once per provider: most polls have no session
        // window worth predicting, and history is per service now.
        var recent: [String: [HistoryRecord]] = [:]

        for service in Self.alertableServices(snapshot.services, now: now) {
            for bucket in service.buckets where bucket.kind == .session && !bucket.isPromotional {
                guard bucket.resetsAt < .distantFuture else { continue }
                let untilReset = bucket.resetsAt.timeIntervalSince(now)
                guard untilReset > 0 else { continue }
                let percent = bucket.clampedPercent
                let key = "\(service.id):\(bucket.id)"

                var prediction: BurnRatePrediction?
                if wantsPace, percent < 100 {
                    if recent[service.id] == nil {
                        // Same slice the dashboard's burn rate uses.
                        recent[service.id] = await HistoryStore.shared.records(
                            since: now.addingTimeInterval(-31 * 60),
                            service: service.id
                        )
                    }
                    prediction = Analytics.burnRate(records: recent[service.id] ?? [], bucketId: bucket.id)
                }

                switch Analytics.pacingAdvice(
                    percent: percent,
                    untilReset: untilReset,
                    prediction: prediction,
                    leadSeconds: lead,
                    resetLeadSeconds: Self.resetLead,
                    highWaterMark: highWaterMark,
                    wantsPace: wantsPace,
                    wantsReset: LimitAlertRules.saysAboutToReset(
                        key, resetsAt: bucket.resetsAt, wanted: wantsReset, fired: fired
                    )
                ) {
                case .aboutToReset:
                    fireOncePerWindow(
                        key: "reset:\(key)",
                        window: bucket.resetsAt, now: now, canDeliver: canDeliver,
                        title: Self.aboutToResetTitle(service: service.displayName, window: bucket.label, untilReset: untilReset),
                        body: Self.aboutToResetBody(percent: percent, mode: SettingsStore.shared.percentMode)
                    )
                case .burningFast(let secondsToLimit):
                    fireOncePerWindow(
                        key: "pace:\(key)",
                        window: bucket.resetsAt, now: now, canDeliver: canDeliver,
                        title: "\(Self.limitName(service: service.displayName, window: bucket.label)) burning fast",
                        body: Self.burningFastBody(secondsToLimit: secondsToLimit, untilReset: untilReset),
                        critical: true
                    )
                case nil:
                    break
                }
            }
        }
    }

    /// Fires at most once for a given window (`FiredAlerts.once`).
    private func fireOncePerWindow(
        key: String,
        window: Date,
        now: Date,
        canDeliver: Bool,
        title: String,
        body: String,
        critical: Bool = false
    ) {
        guard fired.once(key, window: window, now: now, canDeliver: canDeliver) else { return }
        fire(title: title, body: body, critical: critical)
    }

    // MARK: - The limit banners' words

    // Every percent here counts the way the user set the app to (spec 2026-12-23 UX pass § U2,
    // O7): a banner is read with no ring beside it.

    /// "Claude — All models": whose limit a banner is about.
    nonisolated static func limitName(service: String, window: String) -> String {
        "\(service) — \(window)"
    }

    /// "Claude — All models at 80% used" / "… at 20% left": the warning that was crossed.
    nonisolated static func thresholdTitle(
        service: String, window: String, level: Int, mode: PercentDisplay.Mode
    ) -> String {
        "\(limitName(service: service, window: window)) at \(PercentDisplay.worded(Double(level), mode: mode))"
    }

    /// "Currently 82% used. Resets in 1h 10m." A window with no reset says nothing about one.
    nonisolated static func thresholdBody(
        percent: Double, resetsAt: Date, mode: PercentDisplay.Mode, now: Date
    ) -> String {
        let reset = ResetCopy.relative(resetsAt: resetsAt, now: now).map { " Resets \($0)." } ?? ""
        return "Currently \(PercentDisplay.worded(percent, mode: mode)).\(reset)"
    }

    /// "Claude — Current session resets in 12m".
    nonisolated static func aboutToResetTitle(service: String, window: String, untilReset: TimeInterval) -> String {
        "\(limitName(service: service, window: window)) resets in \(DurationCopy.compact(untilReset))"
    }

    nonisolated static func aboutToResetBody(percent: Double, mode: PercentDisplay.Mode) -> String {
        "Currently \(PercentDisplay.worded(percent, mode: mode)). It's about to start over."
    }

    nonisolated static func burningFastBody(secondsToLimit: TimeInterval, untilReset: TimeInterval) -> String {
        "At this pace you'll reach the limit in about \(DurationCopy.compact(secondsToLimit)), "
            + "and it doesn't reset for another \(DurationCopy.compact(untilReset))."
    }

    // MARK: - Quiet hours

    func isInQuietHours(at date: Date = Date()) -> Bool {
        Self.isQuiet(
            hour: Calendar.current.component(.hour, from: date),
            enabled: SettingsStore.shared.quietHoursEnabled,
            start: SettingsStore.shared.quietHoursStart,
            end: SettingsStore.shared.quietHoursEnd
        )
    }

    /// Whether an hour of the day is a quiet one. Equal ends are no quiet hours at all.
    nonisolated static func isQuiet(hour: Int, enabled: Bool, start: Int, end: Int) -> Bool {
        guard enabled, start != end else { return false }
        // Wraps over midnight: 23:00 → 9:00
        return start < end ? hour >= start && hour < end : hour >= start || hour < end
    }

    // MARK: - Daily summary

    /// Local calendar day key, "2026-08-27".
    ///
    /// The stored key used to be `ISO8601DateFormatter().string(from: startOfDay)` — a
    /// GMT rendering of a *local* midnight, so the stored string moved with the machine's
    /// timezone and told you nothing about which local day it meant. Built per call
    /// rather than cached in a static so a timezone change takes effect immediately.
    nonisolated static func dayKey(for date: Date, calendar: Calendar = .current) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.calendar = calendar
        f.timeZone = calendar.timeZone
        f.dateFormat = "yyyy-MM-dd"
        return f.string(from: date)
    }

    /// Whether a stored `lastDailySummaryDay` refers to `day`. Understands the current
    /// local key and the GMT ISO8601 timestamp older builds wrote, so upgrading doesn't
    /// send a second summary on the day it happens.
    nonisolated static func isSameDay(storedKey: String, as day: Date, calendar: Calendar = .current) -> Bool {
        guard !storedKey.isEmpty else { return false }
        if storedKey == dayKey(for: day, calendar: calendar) { return true }
        guard let legacy = ISO8601DateFormatter().date(from: storedKey) else { return false }
        return calendar.isDate(legacy, inSameDayAs: day)
    }

    /// Whether the daily summary goes out now. It is Claude Code's log, so it follows
    /// Claude's switch (spec 2026-10-25 § Package 1, ruling 2026-10-27): with Claude off
    /// nothing is read, nothing is sent and the day is not marked, so switching Claude
    /// back on later that day still sends it. The same while macOS would not show it
    /// (`canDeliver`), and allowing notifications later that day still sends it.
    nonisolated static func dailySummaryDue(
        summaryEnabled: Bool,
        claudeEnabled: Bool,
        inQuiet: Bool,
        canDeliver: Bool,
        lastSentKey: String,
        summaryHour: Int,
        now: Date,
        calendar: Calendar = .current
    ) -> Bool {
        guard summaryEnabled, claudeEnabled, !inQuiet, canDeliver else { return false }
        let today = calendar.startOfDay(for: now)
        guard !isSameDay(storedKey: lastSentKey, as: today, calendar: calendar) else { return false }
        return calendar.component(.hour, from: now) >= summaryHour
    }

    /// The hour a summary is set to: the stored number, read into the day. The menu stores no other;
    /// `defaults write` can.
    nonisolated static func summaryHour(stored: Int) -> Int {
        min(23, max(0, stored))
    }

    /// The hour a summary set to `hour` goes out: its own, or the first one after quiet hours let
    /// go. Nil when the day ends before they do, because the next day's summary waits for its own
    /// hour (`dailySummaryDue`).
    nonisolated static func dailySummaryArrival(hour: Int, quietEnabled: Bool, quietStart: Int, quietEnd: Int) -> Int? {
        (0..<24).first { $0 >= hour && !isQuiet(hour: $0, enabled: quietEnabled, start: quietStart, end: quietEnd) }
    }

    private func checkDailySummary(at now: Date, inQuiet: Bool, canDeliver: Bool, isPayAsYouGo: Bool) {
        let settings = SettingsStore.shared
        let cal = Calendar.current
        guard Self.dailySummaryDue(
            summaryEnabled: settings.dailySummaryEnabled,
            claudeEnabled: settings.claudeProviderEnabled,
            inQuiet: inQuiet,
            canDeliver: canDeliver,
            lastSentKey: settings.lastDailySummaryDay,
            summaryHour: settings.summaryHour,
            now: now,
            calendar: cal
        ) else { return }
        let today = cal.startOfDay(for: now)

        settings.lastDailySummaryDay = Self.dayKey(for: today, calendar: cal)
        Task {
            await JSONLAggregator.shared.refresh()
            let breakdown = await JSONLAggregator.shared.breakdown()
            let yesterday = cal.date(byAdding: .day, value: -1, to: today) ?? today
            let yesterdaySummary = breakdown.daily.first(where: { cal.isDate($0.day, inSameDayAs: yesterday) })

            let body = Self.dailySummaryBody(
                cost: yesterdaySummary?.totalCost ?? 0,
                turns: yesterdaySummary?.turns ?? 0,
                isPayAsYouGo: isPayAsYouGo
            )
            await MainActor.run {
                // Read once more at the end: the switch may have gone off while the log
                // was read, and off means no summary (Codex plan review F3).
                guard SettingsStore.shared.claudeProviderEnabled else { return }
                self.fire(title: "Brioche — daily summary", body: body)
            }
        }
    }

    /// "Yesterday: $4.20 across 23 turns. (API-equivalent)" — the dollars come from
    /// Claude Code's own log at list prices, which on a subscription is not the bill.
    nonisolated static func dailySummaryBody(cost: Double, turns: Int, isPayAsYouGo: Bool) -> String {
        guard cost > 0 else { return "No Claude Code activity yesterday." }
        let line = "Yesterday: \(MoneyCopy.cents(cost)) across \(HistoryCopy.turns(turns))."
        guard !isPayAsYouGo else { return line }
        return "\(line) \(CostCopy.apiEquivalentSuffix)"
    }

    // MARK: - Agent sessions

    static let providerProblemCategory = "PROVIDER_PROBLEM"
    static let agentNeedsYouCategory = "AGENT_NEEDS_YOU"
    /// `nonisolated`: `providerPage` reads it off the main actor.
    nonisolated static let agentOpenAction = "AGENT_OPEN"
    static let agentHooksPromptCategory = "AGENT_HOOKS_PROMPT"
    static let agentHooksEnableAction = "AGENT_HOOKS_ENABLE"
    /// Fixed, because there is only ever one of these.
    static let agentHooksPromptIdentifier = "agent-hooks-prompt"
    static let agentPermissionCategory = "AGENT_PERMISSION"
    static let agentAllowAction = "AGENT_ALLOW"
    static let agentDenyAction = "AGENT_DENY"

    /// What a "needs you" banner says. A question or a plan is the same interruption
    /// as an approval with no buttons on it, so it gets the permission banner's
    /// shape — project and provider in the title, the verb in the subtitle — while a
    /// plain approval keeps the sentence it has always had. Pure, so the wording is
    /// tested rather than eyeballed in Notification Centre.
    nonisolated static func needsYouBanner(
        for session: AgentSession
    ) -> (title: String, subtitle: String?, body: String) {
        guard let attention = session.attention else {
            return (AgentNotificationRules.title(for: session), nil, AgentNotificationRules.body(for: session))
        }
        return (
            AgentNotificationRules.attentionTitle(for: session),
            AgentNotificationRules.attentionSubtitle(attention),
            AgentNotificationRules.attentionBody(
                headline: session.activity, detail: session.activityDetail, attention: attention
            )
        )
    }

    /// Installs the notification-centre delegate, registers the agent category and
    /// starts watching the session store. Called once at launch.
    ///
    /// The delegate comes before `NotificationLaunch.run` in
    /// `applicationDidFinishLaunching` deliberately: a notification the user acts on
    /// must find a delegate already installed, including on the launch that tap
    /// causes.
    ///
    /// Four categories carry a button: a provider's problem and "needs you" (**Open**), the
    /// one-time hooks prompt (**Install hooks**) and a held permission request (**Allow** / **Deny**).
    /// "Finished" needs none — its whole body is the action, and a click on the body
    /// arrives as `UNNotificationDefaultActionIdentifier`, which `handleAgentResponse`
    /// routes exactly like **Open**.
    func startAgentNotifications(
        store: AgentSessionStore = .shared,
        broker: PermissionBroker = .shared,
        access: NotificationAccessClient = .live
    ) {
        self.access = access
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        // Allow / Deny banners from a previous run have dead buttons: pending
        // requests live in memory only (design doc, rule 4), so nothing can answer
        // them any more. Sweep them before anything new is filed.
        center.getDeliveredNotifications { delivered in
            // Re-fetched inside: the centre object is not Sendable, and the
            // callback runs on the framework's own queue.
            let stale = delivered.map(\.request.identifier)
                .filter { $0.hasPrefix(AgentNotificationRules.permissionPrefix) }
            if !stale.isEmpty {
                UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: stale)
            }
        }
        center.setNotificationCategories([
            UNNotificationCategory(
                identifier: Self.providerProblemCategory,
                actions: [
                    UNNotificationAction(
                        identifier: Self.agentOpenAction,
                        title: "Open",
                        options: [.foreground]
                    )
                ],
                intentIdentifiers: [],
                options: []
            ),
            UNNotificationCategory(
                identifier: Self.agentNeedsYouCategory,
                actions: [
                    UNNotificationAction(
                        identifier: Self.agentOpenAction,
                        title: "Open",
                        options: [.foreground]
                    )
                ],
                intentIdentifiers: [],
                options: []
            ),
            UNNotificationCategory(
                identifier: Self.agentHooksPromptCategory,
                actions: [
                    UNNotificationAction(
                        identifier: Self.agentHooksEnableAction,
                        title: AgentListCopy.installHooks,
                        options: [.foreground]
                    )
                ],
                intentIdentifiers: [],
                options: []
            ),
            // Neither action is `.foreground`. Brioche is an accessory app, so
            // activating it steals focus from the terminal the user is in — for a
            // button that exists to answer *without* going anywhere, that is the
            // wrong outcome, and the delegate receives the response perfectly well
            // in the background. Allow asks for an unlock first: the presence rule
            // holds requests while the screen is locked, and a lock screen must not
            // be a way to approve `rm -rf`.
            UNNotificationCategory(
                identifier: Self.agentPermissionCategory,
                actions: [
                    UNNotificationAction(
                        identifier: Self.agentAllowAction,
                        title: "Allow",
                        options: [.authenticationRequired]
                    ),
                    UNNotificationAction(
                        identifier: Self.agentDenyAction,
                        title: "Deny",
                        options: [.destructive]
                    ),
                ],
                intentIdentifiers: [],
                options: []
            ),
        ])

        // `AgentSessionStore` and `UsageNotifier` are both `@MainActor`, and the store
        // documents these callbacks as delivered on main — so they are plain calls,
        // no `assumeIsolated` hop needed.
        store.onNeedsYou = { [weak self] session in
            self?.agentNeedsYou(session)
        }
        store.onDone = { [weak self] session in
            self?.finishedBanners.finished(session)
        }
        store.onStopped = { [weak self] session in
            self?.agentStopped(session)
        }
        // The store announces a session *entering* `needsYou`; nothing announces it
        // leaving, so the leaving edge is diffed out of the published list.
        agentSessionsObserver = store.$sessions.sink { [weak self] sessions in
            self?.clearResolvedNeedsYou(in: sessions)
            self?.finishedBanners.follow(sessions)
            self?.clearResumedStops(in: sessions)
        }

        // The broker is `@MainActor` like this object, so these are plain calls too.
        self.broker = broker
        broker.onPending = { [weak self] pending in
            self?.agentPermissionPending(pending)
        }
        broker.onResolved = { [weak self] pending, resolution in
            self?.permissionResolved(pending, resolution)
        }
    }

    /// The soft prompt's other half: one banner, once per install, for someone
    /// who has been running Claude Code without hooks and has no reason to know
    /// what they are missing. It never repeats — `agentsHooksPromptNotified` is
    /// set the moment it is scheduled — and it writes nothing by itself.
    ///
    /// Quiet hours skip it *without* burning the one shot: a prompt is not
    /// urgent, so it waits for a launch at a civilised hour instead.
    func promptForHooksIfNeeded() {
        guard !SettingsStore.shared.agentsHooksPromptNotified, !isInQuietHours() else { return }
        guard AgentHooksPrompt.shouldShow(
            claudePresent: AgentHooksPrompt.claudeIsPresent(),
            status: AgentHooksInstaller.claudeStatus(
                settingsURL: AgentPaths.claudeSettingsURL,
                helperPath: AgentPaths.helperSymlinkURL.path
            ),
            dismissed: SettingsStore.shared.agentsHooksPromptDismissed
        ) else { return }

        SettingsStore.shared.agentsHooksPromptNotified = true
        fire(
            title: AgentHooksPrompt.bannerTitle,
            body: AgentHooksPrompt.bannerBody,
            identifier: Self.agentHooksPromptIdentifier,
            category: Self.agentHooksPromptCategory
        )
    }

    /// **Install hooks** on that banner installs them; a click on the body opens the
    /// popover, where the same offer is a row with a "Not now" next to it.
    private func handleHooksPromptResponse(action: String) {
        switch action {
        case Self.agentHooksEnableAction:
            do {
                try AgentHooksPrompt.installClaudeHooks()
            } catch {
                // `openSettings()` is a View's environment action and there is no
                // View here, so the tab request is parked for the next time
                // Settings opens — where the Agents tab shows what stopped it —
                // and the popover comes up with the offer still standing.
                SettingsRoute.shared.pendingTab = SettingsRoute.agentsTab
                NotificationCenter.default.post(name: .showPopover, object: nil)
            }
        case UNNotificationDefaultActionIdentifier:
            NotificationCenter.default.post(name: .showPopover, object: nil)
        default:
            break
        }
    }

    /// **Allow** and **Deny** answer the held request; anything else on that banner
    /// — a click on the body, "Close" — opens the popover, where the same two
    /// buttons sit on the row. A press that arrives after the hold window is a
    /// no-op: the broker has already released that id and forgotten it, and it
    /// answers each id at most once (design doc, rule 3).
    private func handlePermissionResponse(requestID: String, action: String) {
        switch action {
        case Self.agentAllowAction:
            broker.answer(id: requestID, .allow)
        case Self.agentDenyAction:
            broker.answer(id: requestID, .deny)
        case UNNotificationDefaultActionIdentifier:
            NotificationCenter.default.post(name: .showPopover, object: nil)
        default:
            break
        }
    }

    private func agentNeedsYou(_ session: AgentSession) {
        guard AgentNotificationRules.shouldNotifyNeedsYou(
            notifyEnabled: SettingsStore.shared.agentsNotifyNeedsYou,
            bypassQuietHours: SettingsStore.shared.agentsNeedsYouBypassQuietHours,
            isQuietHours: isInQuietHours(),
            permissionPending: broker.pending(for: session.id) != nil
        ) else { return }

        // Recorded only once the banner is actually scheduled: a suppressed alert
        // has nothing to withdraw later.
        notifiedNeedsYou.insert(session.id)
        let banner = Self.needsYouBanner(for: session)
        fire(
            title: banner.title,
            subtitle: banner.subtitle,
            body: banner.body,
            identifier: AgentNotificationRules.identifier(for: session),
            category: Self.agentNeedsYouCategory,
            timeSensitive: true
        )
    }

    /// A turn that stopped on an error waits for the user as much as a question does: the same
    /// switch and the same way through quiet hours. The session's next turn takes it down
    /// (`clearResumedStops`).
    private func agentStopped(_ session: AgentSession) {
        guard let body = AgentNotificationRules.stoppedBody(for: session),
              AgentNotificationRules.shouldNotifyNeedsYou(
                  notifyEnabled: SettingsStore.shared.agentsNotifyNeedsYou,
                  bypassQuietHours: SettingsStore.shared.agentsNeedsYouBypassQuietHours,
                  isQuietHours: isInQuietHours(),
                  permissionPending: false
              )
        else { return }
        fire(
            title: AgentNotificationRules.attentionTitle(for: session),
            body: body,
            identifier: AgentNotificationRules.stoppedIdentifier(for: session),
            category: Self.agentNeedsYouCategory,
            timeSensitive: true
        )
        notifiedStopped.insert(session.id)
    }

    /// A request the broker decided to hold. It follows the "needs you" toggle and
    /// its quiet-hours escape hatch, because it *is* that interruption — with two
    /// buttons on it. `permissionPending: false` is not a contradiction: the flag
    /// suppresses the *other* banner, and this is the one it suppresses it for.
    private func agentPermissionPending(_ pending: PendingPermission) {
        guard AgentNotificationRules.shouldNotifyNeedsYou(
            notifyEnabled: SettingsStore.shared.agentsNotifyNeedsYou,
            bypassQuietHours: SettingsStore.shared.agentsNeedsYouBypassQuietHours,
            isQuietHours: isInQuietHours(),
            permissionPending: false
        ) else { return }

        // Belt and braces against ordering: `AppState` registers with the broker
        // before the store applies the event, so `agentNeedsYou` already vetoed
        // itself — but a needs-you banner that slipped through would sit next to
        // this one asking the same question with no buttons. Pending *and*
        // delivered, because a request added a millisecond ago is still pending.
        let needsYouID = AgentNotificationRules.needsYouPrefix + pending.sessionID
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: [needsYouID])
        center.removeDeliveredNotifications(withIdentifiers: [needsYouID])
        notifiedNeedsYou.remove(pending.sessionID)

        let session = AgentSessionStore.shared.sessions.first { $0.id == pending.sessionID }
        let banner = AgentNotificationRules.permissionBanner(
            for: pending, projectName: session?.projectName, source: session?.source
        )
        fire(
            title: banner.title,
            subtitle: banner.subtitle,
            body: banner.body,
            identifier: AgentNotificationRules.permissionIdentifier(requestID: pending.id),
            category: Self.agentPermissionCategory,
            timeSensitive: true
        )
    }

    /// Answered, expired, or released because you switched back to the terminal —
    /// either way the buttons are dead. A banner whose **Allow** no longer allows
    /// anything is worse than no banner (design doc, rule 5). An *expired* hold is
    /// the one case where nobody saw the two-minute banner: the terminal prompt is
    /// up now, so the plain needs-you banner (**Open**) takes its place — through
    /// `agentNeedsYou`, so `notifiedNeedsYou` and `clearResolvedNeedsYou` keep
    /// working. The broker has already dropped the id, so the veto inside it is off.
    private func permissionResolved(_ pending: PendingPermission, _ resolution: PermissionResolution) {
        // Pending *and* delivered: a request resolved milliseconds after `onPending`
        // (the helper was already gone) has a banner that is still in the queue.
        let identifier = AgentNotificationRules.permissionIdentifier(requestID: pending.id)
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: [identifier])
        center.removeDeliveredNotifications(withIdentifiers: [identifier])
        guard resolution == .expired,
              let session = AgentSessionStore.shared.sessions.first(where: { $0.id == pending.sessionID }),
              session.state == .needsYou
        else { return }
        agentNeedsYou(session)
    }

    private func agentDone(_ session: AgentSession) {
        guard AgentNotificationRules.shouldNotifyDone(
            notifyEnabled: SettingsStore.shared.agentsNotifyDone,
            isQuietHours: isInQuietHours()
        ) else { return }
        fire(
            title: AgentNotificationRules.doneTitle(for: session),
            body: AgentNotificationRules.doneBody(for: session),
            identifier: AgentNotificationRules.doneIdentifier(for: session)
        )
    }

    /// Takes down banners for sessions that stopped waiting — you approved it in the
    /// terminal, or the session ended. Nothing else clears them: a notification with
    /// no identifier of ours is left alone.
    private func clearResolvedNeedsYou(in sessions: [AgentSession]) {
        let resolved = AgentNotificationRules.resolvedSessionIDs(
            notified: notifiedNeedsYou,
            sessions: sessions
        )
        guard !resolved.isEmpty else { return }
        notifiedNeedsYou.subtract(resolved)
        UNUserNotificationCenter.current().removeDeliveredNotifications(
            withIdentifiers: resolved.map { AgentNotificationRules.needsYouPrefix + $0 }
        )
    }

    /// Takes down the "stopped" banner of a session that went on. The store publishes the failed row
    /// before it calls `onStopped`, so a banner is never taken for an answered one.
    private func clearResumedStops(in sessions: [AgentSession]) {
        let resumed = AgentNotificationRules.resumedSessionIDs(stopped: notifiedStopped, sessions: sessions)
        guard !resumed.isEmpty else { return }
        notifiedStopped.subtract(resumed)
        UNUserNotificationCenter.current().removeDeliveredNotifications(
            withIdentifiers: resumed.map { AgentNotificationRules.stoppedPrefix + $0 }
        )
    }

    /// The provider whose page a response to its "provider problems" banner opens: a click on the
    /// body or on **Open**. Nil for any other banner, and for one that was only closed.
    nonisolated static func providerPage(identifier: String, action: String) -> String? {
        guard action == UNNotificationDefaultActionIdentifier || action == agentOpenAction else { return nil }
        return ProviderProblemCopy.serviceID(fromIdentifier: identifier)
    }

    /// Routes a tap on an agent notification to the session it names. A session that
    /// has since ended has nothing to jump to, so the popover — where the remaining
    /// sessions are — opens instead. The three banners that name no session are handled
    /// first: a provider's problem, which opens that provider's page, the hooks prompt,
    /// and a permission request (which names a request id).
    func handleAgentResponse(identifier: String, action: String) {
        if let serviceID = Self.providerPage(identifier: identifier, action: action) {
            NotificationCenter.default.post(name: .showPopover, object: serviceID)
            return
        }
        if identifier == Self.agentHooksPromptIdentifier {
            handleHooksPromptResponse(action: action)
            return
        }
        if let requestID = AgentNotificationRules.requestID(fromIdentifier: identifier) {
            handlePermissionResponse(requestID: requestID, action: action)
            return
        }
        guard action == UNNotificationDefaultActionIdentifier || action == Self.agentOpenAction,
              let sessionID = AgentNotificationRules.sessionID(fromIdentifier: identifier)
        else { return }
        notifiedNeedsYou.remove(sessionID)
        if let session = AgentSessionStore.shared.sessions.first(where: { $0.id == sessionID }) {
            SessionActivator.jump(to: session)
        } else {
            NotificationCenter.default.post(name: .showPopover, object: nil)
        }
    }

    // MARK: - Plumbing

    /// The identifier defaults to a fresh UUID — a usage alert is a one-off. Agent
    /// alerts pass a stable one instead, which is what makes a repeat replace the
    /// banner and lets `clearResolvedNeedsYou` take it down again.
    private func fire(
        title: String,
        subtitle: String? = nil,
        body: String,
        critical: Bool = false,
        identifier: String? = nil,
        category: String? = nil,
        timeSensitive: Bool = false
    ) {
        let content = UNMutableNotificationContent()
        content.title = title
        if let subtitle, !subtitle.isEmpty { content.subtitle = subtitle }
        content.body = body
        content.sound = critical ? .defaultCritical : .default
        if critical || timeSensitive {
            // Best effort: without the time-sensitive entitlement the system quietly
            // treats this as `.active`. The critical usage alerts already ask for it.
            content.interruptionLevel = .timeSensitive
        }
        if let category {
            content.categoryIdentifier = category
        }
        let request = UNNotificationRequest(
            identifier: identifier ?? UUID().uuidString,
            content: content,
            trigger: nil
        )
        UNUserNotificationCenter.current().add(request)
    }
}

extension UsageNotifier: UNUserNotificationCenterDelegate {
    /// Tapping the banner, or its **Open** action, goes where `handleAgentResponse` says.
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        let identifier = response.notification.request.identifier
        let action = response.actionIdentifier
        // Only the two `String`s cross the isolation boundary. The completion handler
        // is an Objective-C block and is not `Sendable`, so it is called here instead
        // of being carried into the hop — the system only needs to know we took
        // delivery promptly, and the jump itself is fire-and-forget UI work.
        Task { @MainActor in
            self.handleAgentResponse(identifier: identifier, action: action)
        }
        completionHandler()
    }

    /// Brioche activates itself when you act on a notification (the **Open** action
    /// is `.foreground`), so without this the next banner would be swallowed as
    /// "the app is already frontmost" — which for an accessory app the user is not
    /// even looking at would simply lose the alert.
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .sound])
    }
}
