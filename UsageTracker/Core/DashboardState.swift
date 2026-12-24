import Foundation
import SwiftUI

enum TimeRange: String, CaseIterable, Identifiable {
    case fiveHours = "5h"
    case oneDay = "24h"
    case sevenDays = "7d"
    case thirtyDays = "30d"
    case ninetyDays = "90d"
    case oneYear = "1y"

    var id: String { rawValue }
    var displayName: String { rawValue }

    var seconds: TimeInterval {
        switch self {
        case .fiveHours: return 5 * 3600
        case .oneDay: return 24 * 3600
        case .sevenDays: return 7 * 24 * 3600
        case .thirtyDays: return 30 * 24 * 3600
        case .ninetyDays: return 90 * 24 * 3600
        case .oneYear: return 365 * 24 * 3600
        }
    }
}

/// What the dashboard's cost sections can say about one provider.
///
/// Costs come from local CLI logs, never from the usage APIs, so "no costs here" is a
/// different fact for every provider — one has no log at all, one logs only totals, one
/// isn't parsed yet. The empty states quote `reason` verbatim rather than telling every
/// non-Claude user to switch to Claude.
enum CostSource: Equatable, Sendable {
    /// A per-turn local log: full daily / project / model breakdown.
    /// `shortName` titles the cost sections; `longName` completes a sentence
    /// ("built from …").
    case log(shortName: String, longName: String)
    /// No per-turn local data, and why.
    case unavailable(reason: String)

    var hasBreakdown: Bool {
        if case .log = self { return true }
        return false
    }

    var shortName: String? {
        if case let .log(shortName, _) = self { return shortName }
        return nil
    }

    var longName: String? {
        if case let .log(_, longName) = self { return longName }
        return nil
    }

    var reason: String? {
        if case let .unavailable(reason) = self { return reason }
        return nil
    }
}

@MainActor
final class DashboardState: ObservableObject {
    static let shared = DashboardState()

    @Published var range: TimeRange = .sevenDays
    @Published private(set) var history: [HistoryRecord] = []
    /// `history` is the selected provider's as it stands on disk, an empty one included; false from
    /// a provider change until its records land.
    @Published private(set) var historyLoaded = false
    @Published private(set) var cliBreakdown: CLIBreakdown?
    /// The selected provider's chats over the selected range, for History's Sessions
    /// mode. Empty for a provider whose log names no chat (Grok, and everything with no
    /// cost log at all) and for a range that holds none.
    @Published private(set) var sessions: [SessionSummary] = []
    /// Burn rate for the selected provider's leading window.
    @Published private(set) var sessionBurn: BurnRatePrediction?
    /// Burn rate for *every* provider that has one, keyed by service id. The popover's
    /// tab and the dashboard's picker are separate persisted choices, so a view that
    /// isn't following the picker has to be able to ask about its own provider instead
    /// of borrowing the selected one's verdict.
    @Published private(set) var burnByService: [String: BurnRatePrediction] = [:]
    /// Which bucket `sessionBurn` is about — providers name their session window
    /// differently ("five_hour", "codex_session").
    @Published private(set) var burnBucket: UsageBucket?
    /// Where the selected provider's last 30 days went, for Insights (spec 2026-12-23 features
    /// 4.5 § F3). Loaded with `cliBreakdown` by `refreshCLI()`, on the cost log's actor. nil
    /// for a provider whose log gives no turns (Grok's and Mistral's today) and for 30 days
    /// that cost nothing.
    @Published private(set) var tokenUse: TokenUse?
    /// What ran during the session window that's open right now.
    @Published private(set) var sessionWindow: WindowUsage?
    /// `sessionWindow` is the selected provider's answer, nil included; false from a provider change
    /// until it lands.
    @Published private(set) var sessionWindowLoaded = false
    /// The selected provider's limit share for the Limits tab (spec 2026-10-16): the
    /// current window of one kind on a subscription, the current spend period otherwise.
    /// Loaded by `refreshLimitShare(kind:)`. nil before the first load, for a provider
    /// with no chat log, and for an account with nothing to measure.
    @Published private(set) var limitShare: LimitShareLoad?
    /// What the last finished `refreshLimitShare(kind:)` answered (`LimitsQuery`): set with
    /// every published load, and also when a load found nothing to measure, so the Limits
    /// tab tells "nothing spent" from a load still running. A call that a newer refresh
    /// supersedes publishes neither.
    @Published private(set) var limitShareAnswer: LimitsQuery?
    /// The finished windows the Limits tab's period picker offers for the selected
    /// provider and the window kind last loaded (spec 2026-10-16 limit analytics § The
    /// tab, item 1). nil outside a subscription, before its first load and after a
    /// provider switch.
    @Published private(set) var limitPastWindows: LimitPastWindows?
    /// The selected provider's chartable quota windows, named from the live snapshot
    /// wherever it is still reporting them. Published next to `history` because the
    /// quota views need both at once: a record stores bucket ids and percentages, and
    /// a bucket id with no label is not chartable.
    @Published private(set) var quotaBuckets: [QuotaBucketInfo] = []
    @Published private(set) var isLoadingCLI = false
    @Published private(set) var isLoadingHistory = false
    /// Finished agent sessions, for the dashboard's Agents tab. Not provider-scoped —
    /// an agent run belongs to Claude Code or Codex, not to the usage provider the
    /// picker is on — so switching providers neither clears nor reloads it.
    @Published private(set) var agentRecords: [AgentSessionRecord] = []
    /// The provider picker's options — see `availableServices(recorded:snapshot:disabled:)`.
    @Published private(set) var availableServices: [String] = []

    static let defaultService = "claude"
    static let selectionKey = "dashboardSelectedService"

    @AppStorage(DashboardState.selectionKey, store: AppDefaults.store) private var storedService: String = DashboardState.defaultService

    /// Providers that have ever recorded a history point. Cached so the poll path can
    /// re-derive the picker's options without scanning the whole log every minute.
    private var recordedServices: [String] = []
    private var didLoadRecordedServices = false

    /// The provider every chart on the dashboard is about.
    var selectedService: String {
        get { storedService }
        set {
            guard newValue != storedService else { return }
            objectWillChange.send()
            storedService = newValue
            // Synchronously, before anything is awaited: a scan already in flight for
            // the old provider can still be inside `await aggregator.refresh()`, and
            // leaving its numbers on screen under the new tab is worse than a blank.
            clearProviderScopedState()
            refreshAll()
        }
    }

    /// Everything on screen that belongs to one provider and no other. `agentRecords`
    /// is deliberately absent: agent runs are not a provider's data.
    private func clearProviderScopedState() {
        cliBreakdown = nil
        tokenUse = nil
        sessions = []
        sessionWindow = nil
        sessionWindowLoaded = false
        limitShare = nil
        limitShareAnswer = nil
        limitPastWindows = nil
        sessionBurn = nil
        burnBucket = nil
        history = []
        historyLoaded = false
        quotaBuckets = []
    }

    /// Back to the default provider without kicking off a reload — the settings reset
    /// that calls this triggers a full refresh of its own straight after.
    func resetSelection() {
        guard storedService != Self.defaultService else { return }
        objectWillChange.send()
        storedService = Self.defaultService
        clearProviderScopedState()
    }

    /// Where the selected provider's dollars come from — or why there are none.
    var costSource: CostSource { Self.costSource(for: selectedService) }

    /// Every provider either writes a local per-turn cost log or has a specific reason
    /// it can't be costed. Claude Code, the Codex CLI, the Grok CLI and Mistral's vibe
    /// all write one; Antigravity keeps no per-turn token log at all, and saying so is
    /// more use than telling its users to switch to Claude.
    nonisolated static func costSource(for serviceID: String) -> CostSource {
        switch serviceID {
        case "claude":
            return .log(shortName: "Claude Code CLI", longName: "Claude Code's session logs")
        case "grok":
            return .log(shortName: "Grok CLI", longName: "the Grok CLI's session logs")
        case "codex":
            return .log(shortName: "Codex CLI", longName: "the Codex CLI's session logs")
        case "mistral":
            return .log(shortName: MistralCopy.logShortName, longName: MistralCopy.logLongName)
        case "antigravity":
            return .unavailable(reason: "Antigravity doesn't keep a local token log, so costs can't be computed. Quota over time is charted instead.")
        default:
            return .unavailable(reason: "This provider keeps no local cost log, so costs can't be computed. Quota over time is charted instead.")
        }
    }

    /// The aggregator behind `costSource`. nil exactly when there's no local log.
    nonisolated static func costAggregator(for serviceID: String) -> (any CostLogAggregating)? {
        switch serviceID {
        case "claude": return JSONLAggregator.shared
        case "codex": return CodexUsageAggregator.shared
        case "grok": return GrokUsageAggregator.shared
        case "mistral": return VibeUsageAggregator.shared
        default: return nil
        }
    }

    /// Whether this provider's log identifies a chat, which is a narrower question than
    /// whether it can be costed. Claude Code writes a `sessionId` on every record,
    /// Codex a `session_meta`, and vibe keeps a directory per session; the Grok CLI
    /// writes per-turn costs and nothing that says which conversation they belonged
    /// to, so its `sessions(from:to:)` keeps the protocol's default and answers `[]`
    /// forever. History asks this, not `costSource.hasBreakdown`, before offering the
    /// Sessions mode.
    nonisolated static func hasSessionLog(for serviceID: String) -> Bool {
        serviceID == "claude" || serviceID == "codex" || serviceID == "mistral"
    }

    /// Whether the Limits tab measures this provider's chats against its windows: Claude
    /// and Codex, whose turns carry their chat and whose session and weekly windows the
    /// share rule cuts. Narrower than `hasSessionLog`: Mistral's vibe log names its chats
    /// (History lists them), but the tab was never built for a monthly allowance (spec
    /// 2026-11-10 Mistral provider § Local usage (P2) does not extend it).
    nonisolated static func measuresLimitShares(for serviceID: String) -> Bool {
        serviceID == "claude" || serviceID == "codex"
    }

    /// One cached answer per provider, range and ingest stamp.
    private struct SessionCacheKey: Hashable, Sendable {
        let service: String
        let range: TimeRange
        let updatedAt: Date
    }

    private var sessionCache: [SessionCacheKey: [SessionSummary]] = [:]

    /// The command a user would type to produce this provider's log — what the
    /// history tab's empty state asks them to run. Not derived from `costSource`:
    /// that carries product names ("Claude Code CLI"), and the empty state needs
    /// the executable. Anything unknown gets `claude`, the commonest CLI.
    nonisolated static func cliCommandName(for serviceID: String) -> String {
        switch serviceID {
        case "codex": return "codex"
        case "grok": return "grok"
        case "mistral": return MistralCopy.command
        default: return "claude"
        }
    }

    private var refreshTask: Task<Void, Never>?
    /// Bumped by every `refreshAll()`. `Task.cancel()` is cooperative and an actor call
    /// already in flight runs to completion regardless, so a pass identifies itself and
    /// checks it is still the current one before publishing anything.
    private var refreshGeneration = 0

    /// One refresh pass's claim on the published state.
    struct RefreshPass: Equatable, Sendable {
        let service: String
        let generation: Int
    }

    /// Whether a pass that started as `pass` may still publish.
    ///
    /// Both halves matter. The generation stops a superseded pass from overwriting a
    /// newer one's result (and from clearing a loading flag the newer pass still owns);
    /// the service stops a pass that was started for Claude — by the poll path, which
    /// has no generation of its own — from painting Claude's costs under the Grok tab.
    nonisolated static func canPublish(
        pass: RefreshPass,
        currentService: String,
        currentGeneration: Int
    ) -> Bool {
        pass.service == currentService && pass.generation == currentGeneration
    }

    private func begin() -> RefreshPass {
        RefreshPass(service: storedService, generation: refreshGeneration)
    }

    private func canPublish(_ pass: RefreshPass) -> Bool {
        !Task.isCancelled && Self.canPublish(
            pass: pass,
            currentService: storedService,
            currentGeneration: refreshGeneration
        )
    }

    private init() {}

    /// The provider's own display name while it's reporting; otherwise the id,
    /// which still reads ("codex" → "Codex").
    func displayName(for serviceID: String) -> String {
        AppState.shared.snapshot.services.first(where: { $0.id == serviceID })?.displayName
            ?? serviceID.capitalized
    }

    func refreshAll() {
        refreshGeneration &+= 1
        refreshTask?.cancel()
        refreshTask = Task { [weak self] in
            guard let self else { return }
            await self.refreshHistory()
            await self.refreshCLI()
            await self.refreshDerived()
        }
        // The agent log is a separate small file that nothing else on screen waits
        // for, so it loads on its own task: chained after the usage refresh it was
        // starved at launch — every snapshot cancels and restarts the chain above,
        // and the CLI cost ingest ahead of it can take minutes on a cold cache.
        Task { [weak self] in
            await self?.refreshAgentHistory()
        }
    }

    func refreshHistory() async {
        let generation = refreshGeneration
        isLoadingHistory = true
        defer { if refreshGeneration == generation { isLoadingHistory = false } }

        recordedServices = await HistoryStore.shared.recordedServices()
        didLoadRecordedServices = true
        guard refreshGeneration == generation, !Task.isCancelled else { return }
        // Before the service is captured: the heal may change it, and the load below
        // has to be for whatever it settles on.
        healSelection()

        let pass = begin()
        let loaded = await HistoryStore.shared.all(service: pass.service)
        guard canPublish(pass) else { return }
        history = loaded
        // Same pass, same guard: the labels come from the live snapshot and the ids from
        // the records, so deriving them anywhere else would need a second refresh path
        // and could pair one provider's ids with another's names.
        quotaBuckets = QuotaAnalytics.bucketInfos(
            service: AppState.shared.snapshot.services.first(where: { $0.id == pass.service }),
            records: loaded
        )
        historyLoaded = true
    }

    /// The windows a quota chart may summarise for the selected provider — the core
    /// ones, in the provider's own order.
    var quotaCoreBucketIDs: [String] {
        quotaBuckets.filter(\.isCore).map(\.id)
    }

    func refreshCLI() async {
        let pass = begin()
        isLoadingCLI = true
        defer { if refreshGeneration == pass.generation { isLoadingCLI = false } }

        // A provider with no local log has no breakdown to show — clearing it stops the
        // previously selected provider's dollars from lingering under the new tab.
        guard let aggregator = Self.costAggregator(for: pass.service) else {
            if canPublish(pass) {
                cliBreakdown = nil
                tokenUse = nil
            }
            return
        }
        await aggregator.refresh()
        guard canPublish(pass) else { return }
        let breakdown = await aggregator.breakdown()
        guard canPublish(pass) else { return }
        cliBreakdown = breakdown
        // Same pass, same actor, immediately after the numbers it is keyed against: the
        // session aggregate is already in the aggregator's memory once `refresh()` has
        // run, so this is a read of a map, not a second walk of the log tree.
        await refreshSessions()
        // The same turns, up to the moment the breakdown was cut at.
        let use = await aggregator.tokenUse(now: breakdown.updatedAt)
        guard canPublish(pass) else { return }
        tokenUse = use
    }

    /// The selected provider's chats over the range History shows
    /// (`HistoryRules.offeredRange`: a day for Agents' 5h).
    ///
    /// Cached per `(provider, range, ingest stamp)`, because the range picker is a
    /// control the user clicks: switching from 7d to 30d and back must not re-enter the
    /// aggregator twice. A refresh moves `cliBreakdown.updatedAt` and retires every
    /// entry that came before it, so the cache can never serve numbers older than the
    /// chart above them.
    ///
    /// Called both from `refreshCLI` (so the list is ready when the tab opens) and from
    /// the History view when the range or the provider changes.
    func refreshSessions() async {
        let pass = begin()
        guard Self.hasSessionLog(for: pass.service),
              let aggregator = Self.costAggregator(for: pass.service)
        else {
            if canPublish(pass) { sessions = [] }
            return
        }
        let range = HistoryRules.offeredRange(self.range)
        let stamp = cliBreakdown?.updatedAt ?? .distantPast
        let key = SessionCacheKey(service: pass.service, range: range, updatedAt: stamp)
        if let cached = sessionCache[key] {
            if canPublish(pass), HistoryRules.offeredRange(self.range) == range { sessions = cached }
            return
        }
        // The days History's chart draws, so the list holds no chat from a day the chart
        // leaves out (`sessionsWindow`).
        let window = Self.sessionsWindow(range: range, now: Date(), calendar: .current)
        let loaded = await aggregator.sessions(from: window.lowerBound, to: window.upperBound)
        guard canPublish(pass), HistoryRules.offeredRange(self.range) == range else { return }
        // One provider and one ingest stamp at a time: a refresh has moved every
        // range's numbers, and a provider switch already threw its published list away.
        sessionCache = sessionCache.filter { $0.key.service == pass.service && $0.key.updatedAt == stamp }
        sessionCache[key] = loaded
        sessions = loaded
    }

    /// The span History's chat list asks the aggregators for: the days its chart draws
    /// (`HistoryRules.windowStart`) through now. For 7d, 30d, 90d and 1y that is that
    /// many calendar days ending today; 24h and 5h stay the local day `range` ago, the
    /// day the aggregators widened `now − range` to before.
    nonisolated static func sessionsWindow(range: TimeRange, now: Date, calendar: Calendar) -> ClosedRange<Date> {
        HistoryRules.windowStart(range: range, now: now, calendar: calendar)...now
    }

    func refreshDerived() async {
        // Which providers have ever recorded used to be read only when the dashboard
        // window opened. Loading it once per launch here is what lets the heal below run
        // on the poll path — and, just as importantly, what stops it from mistaking a
        // provider's first failed poll for a provider that has nothing to show.
        if !didLoadRecordedServices {
            didLoadRecordedServices = true
            recordedServices = await HistoryStore.shared.recordedServices()
        }
        // The poll path calls this directly, so it is also where a stale selection gets
        // corrected on a machine whose dashboard is never opened.
        healSelection()
        let pass = begin()

        // Burn rate needs only the last half hour of history — fetching that
        // slice directly keeps the per-poll path from copying the whole array
        // onto the main actor (and re-publishing it) every minute. One call for
        // every provider rather than one per provider: the popover needs them all.
        let cutoff = Date().addingTimeInterval(-31 * 60)
        let recent = await HistoryStore.shared.recentByService(since: cutoff)
        guard canPublish(pass) else { return }

        var burns: [String: BurnRatePrediction] = [:]
        for service in AppState.shared.snapshot.services {
            guard let bucket = Self.burnBucket(of: service.id),
                  let burn = Analytics.burnRate(records: recent[service.id] ?? [], bucketId: bucket.id)
            else { continue }
            burns[service.id] = burn
        }
        burnByService = burns
        burnBucket = Self.burnBucket(of: pass.service)
        sessionBurn = burns[pass.service]

        await refreshSessionWindow()
    }

    /// The burn prediction for one provider, whoever is asking. nil when that provider
    /// has no window worth predicting or not enough history yet.
    func burn(for serviceID: String) -> BurnRatePrediction? {
        burnByService[serviceID]
    }

    /// The picker's options, and the answer to "is the stored selection still real?".
    ///
    /// History alone was not enough. It is written only for providers that have polled
    /// `.ok` at least once, so a Grok-only user — whose Claude never reports — kept the
    /// default "claude" selection, and the floating window and popover followed it into
    /// an empty tab. The live snapshot answers for a provider that is reporting right
    /// now; recorded history keeps a signed-out provider's past readable; a provider
    /// switched off in Settings is not on offer at all; and history left by a provider
    /// this build no longer polls (`ProviderCoordinator.serviceIDs`) stays on disk but
    /// is not offered, since its tab could never fill again.
    nonisolated static func availableServices(
        recorded: [String],
        snapshot: UsageSnapshot,
        disabled: Set<String>
    ) -> [String] {
        let live = snapshot.services
            .filter { !$0.buckets.isEmpty || $0.weekCost != nil }
            .map(\.id)
        let polled = recorded.filter { ProviderCoordinator.serviceIDs.contains($0) }
        var seen = Set<String>()
        return (live + polled.sorted()).filter {
            !disabled.contains($0) && seen.insert($0).inserted
        }
    }

    /// The selection to use when the stored one is no longer on offer. Falls back to the
    /// stored value when there is nothing to heal to, so an empty first launch doesn't
    /// blank the picker — but only for a provider that is polled. `polled` is what the last
    /// poll asked for (`AppState.polledIDs`), or the switches and the key as they stand
    /// before the first one (`polledNow`); never `ProviderCoordinator.serviceIDs`, which
    /// holds Claude whatever its switch, so the caller always says. A stored id that is gone or switched off goes to Claude while Claude
    /// is polled, else to the first polled provider by id, and with nothing polled to no
    /// provider at all (`noSelection`): the fallback never lands on a provider that is off
    /// (spec 2026-10-25 § Package 1), whose history would fill the tab and whose cost log
    /// would be read.
    nonisolated static func healedSelection(
        stored: String,
        available: [String],
        polled: Set<String>
    ) -> String {
        if available.contains(stored) { return stored }
        guard available.isEmpty else { return available[0] }
        if polled.contains(stored) { return stored }
        if polled.contains("claude") { return "claude" }
        return polled.sorted().first ?? noSelection
    }

    /// The selection with nothing polled: no provider's history, chats or dollars load.
    nonisolated static let noSelection = ""

    /// What the poll asks for: the last poll's set, or — before the first poll has
    /// published one — the switches and the key as they stand now. Never
    /// `ProviderCoordinator.serviceIDs`, which holds Claude whatever its switch.
    private static var polledNow: Set<String> {
        AppState.shared.polledIDs ?? AppState.shared.enabledServiceIDs
    }

    /// Providers that are off: switched off in Settings, Claude included since its switch
    /// (spec 2026-10-25 § Package 1), and the admin organisation while there is no key
    /// to poll it with. Their recorded history is not on offer.
    private static var disabledServices: Set<String> {
        switchedOff(polled: polledNow)
    }

    /// `disabledServices` as a rule: every provider this build can poll that the poll
    /// does not ask for.
    nonisolated static func switchedOff(polled: Set<String>) -> Set<String> {
        ProviderCoordinator.serviceIDs.subtracting(polled)
    }

    /// Rebuilds the picker's options and moves the selection onto one of them if it has
    /// fallen off. Cheap and synchronous, so the poll path can run it too — it used to
    /// happen only inside `refreshHistory()`, i.e. only while the dashboard was open.
    private func healSelection() {
        let options = Self.availableServices(
            recorded: recordedServices,
            snapshot: AppState.shared.snapshot,
            disabled: Self.disabledServices
        )
        if options != availableServices { availableServices = options }

        let healed = Self.healedSelection(
            stored: storedService,
            available: options,
            polled: Self.polledNow
        )
        guard healed != storedService else { return }
        objectWillChange.send()
        storedService = healed
        clearProviderScopedState()
    }

    /// The live snapshot's entry for `serviceID`, handed to the rule below.
    private static func burnBucket(of serviceID: String) -> UsageBucket? {
        guard let service = AppState.shared.snapshot.services.first(where: { $0.id == serviceID })
        else { return nil }
        return Self.burnBucket(of: service)
    }

    /// The window worth predicting: the session one when the provider has it,
    /// otherwise whichever window is furthest along that is not a bonus pool — a
    /// provider whose every limit is a per-model quota has no session window at all,
    /// and neither a free promo nor a prepaid credit pool is a limit to run into.
    nonisolated static func burnBucket(of service: ServiceSnapshot) -> UsageBucket? {
        if let session = service.buckets.first(where: { $0.kind == .session && !$0.isPromotional }) {
            return session
        }
        return service.buckets
            .filter { !$0.isBonusPool }
            .max(by: { $0.clampedPercent < $1.clampedPercent })
    }

    /// Bounds the selected provider's open session window from its own reset time and
    /// asks that provider's cost log what ran inside it. Nothing to show before the
    /// first poll, on a plan whose session window the API doesn't report, for a provider
    /// with no local cost log, or for one with no session window at all — Grok reports a
    /// billing-period bucket and nothing shorter, and inventing a window for it would be
    /// worse than showing none.
    func refreshSessionWindow() async {
        let pass = begin()
        guard let aggregator = Self.costAggregator(for: pass.service),
              let session = Self.sessionBucket(
                  of: AppState.shared.snapshot.services.first(where: { $0.id == pass.service })
              ),
              let duration = session.windowDuration
        else {
            if canPublish(pass) { publishSessionWindow(nil) }
            return
        }
        let end = Date()
        let start = session.resetsAt.addingTimeInterval(-duration)
        guard start < end else {
            if canPublish(pass) { publishSessionWindow(nil) }
            return
        }
        let usage = await aggregator.usage(from: start, to: end)
        guard canPublish(pass) else { return }
        publishSessionWindow(usage)
    }

    private func publishSessionWindow(_ usage: WindowUsage?) {
        sessionWindow = usage
        sessionWindowLoaded = true
    }

    /// The provider's session window, where it has one that says when it ends.
    nonisolated static func sessionBucket(of service: ServiceSnapshot?) -> UsageBucket? {
        guard let session = service?.buckets.first(where: { $0.kind == .session }),
              session.resetsAt < .distantFuture, session.windowDuration != nil
        else { return nil }
        return session
    }

    /// One limit share on screen, and what it was asked for.
    struct LimitShareLoad: Equatable, Sendable {
        let serviceID: String
        let kind: BucketKind
        let request: LimitShareRequest
        let share: LimitShare
        /// The period the picker had on screen when it was asked for (spec 2026-10-16
        /// limit analytics § The tab, item 1).
        var period: LimitsPeriod = .current
        /// Each chat's stretches in the period, by chat id (§ The tab, item 5).
        var stretches: [String: [ChatStretch]] = [:]
        /// "A percent buys about N % less than usual", on the current week only (§ Design,
        /// Change signal).
        var change: LimitChangeSignal? = nil
    }

    /// The finished windows a load found for the period picker (§ The tab, item 1), and
    /// the provider and window kind they are of.
    struct LimitPastWindows: Equatable, Sendable {
        let serviceID: String
        let kind: BucketKind
        /// Newest first, inside the 31-day turn horizon.
        let windows: [LimitPastWindow]
    }

    /// Bumped by every `refreshLimitShare(kind:)`. If the window switch is clicked twice
    /// within one refresh generation, only the later load publishes.
    private var limitShareGeneration = 0

    /// Loads the selected provider's limit share for the Limits tab (spec 2026-10-16
    /// § Packages 1 and 3): the period `period` of the window of `kind` on a subscription,
    /// of the spend period otherwise, with its chats' stretches, the finished windows the
    /// period picker offers, and on the current week the change signal. All of it is
    /// `LimitShareRules.loadResult`'s; this method fetches, and publishes through
    /// `LimitsRules.published`, which always answers the query, period included.
    ///
    /// The turns come from the cost log's actor, back to the turn horizon for every period:
    /// the change signal prices the usual weeks with them, and the stretches find the
    /// turn before a break among them (`LimitShareRules.turnSpan`). The readings come from
    /// `HistoryStore`'s, for the turn horizon, so the past windows are found from them
    /// too. The worktree links come from `WorktreeStore`'s, so a worktree's chats count
    /// under its repository. The rule runs on a detached task, and only the result comes
    /// back to the main actor.
    ///
    /// Guarded like `refreshSessionWindow()`: a pass started for another provider or
    /// another refresh generation publishes nothing, and neither does an older call of
    /// this method. It reads what `refreshCLI()` has already ingested. The dashboard's
    /// Limits tab (`LimitsView`) calls it.
    func refreshLimitShare(kind: BucketKind, period: LimitsPeriod = .current) async {
        limitShareGeneration &+= 1
        let generation = limitShareGeneration
        let pass = begin()
        func isCurrent() -> Bool { canPublish(pass) && limitShareGeneration == generation }

        let now = Date()
        let weeklyBudget = SettingsStore.shared.claudeWeeklyBudgetUSD
        guard Self.measuresLimitShares(for: pass.service),
              let aggregator = Self.costAggregator(for: pass.service),
              let service = AppState.shared.snapshot.services.first(where: { $0.id == pass.service })
        else {
            if isCurrent() {
                let published = LimitsRules.published(
                    serviceID: pass.service, kind: kind, request: nil, share: nil, period: period
                )
                limitShare = published.load
                limitShareAnswer = published.answer
                limitPastWindows = nil
            }
            return
        }
        let request = LimitsRules.request(
            for: service, kind: kind, period: period, weeklyBudgetUSD: weeklyBudget, now: now, calendar: .current
        )
        // The window the readings are of: a subscription's core bucket of `kind`, open or
        // not, so its past windows are listed while none is open.
        let bucket = LimitShareRules.mode(of: service, weeklyBudgetUSD: weeklyBudget) == .subscription
            ? LimitShareRules.coreBucket(kind: kind, in: service)
            : nil

        let log: TurnCostLog
        if let request {
            let span = LimitShareRules.turnSpan(request: request, now: now)
            log = await aggregator.turnCosts(from: span.start, to: span.end)
            guard isCurrent() else { return }
        } else {
            log = .empty
        }
        let readings: [HistoryRecord]
        if bucket != nil {
            readings = await HistoryStore.shared.records(
                since: now.addingTimeInterval(-LimitShareRules.turnHorizon), service: pass.service
            )
            guard isCurrent() else { return }
        } else {
            readings = []
        }
        let dailySpend: [CLIDailySummary]
        if let request, case .spendLimit = request.mode {
            // The month's local spend from the day totals, which outlive the turns.
            dailySpend = await aggregator.breakdown().daily
            guard isCurrent() else { return }
        } else {
            dailySpend = []
        }
        let links = await WorktreeStore.shared.links()
        guard isCurrent() else { return }
        let folds = ProjectWorktrees.folds(links, serviceID: pass.service)
        let serviceID = pass.service
        let isCurrentPeriod = period == .current
        let result = await Task.detached(priority: .userInitiated) {
            LimitShareRules.loadResult(
                request: request, kind: kind, isCurrent: isCurrentPeriod, bucket: bucket,
                serviceID: serviceID, log: log, records: readings, dailySpend: dailySpend,
                projectFolds: folds, now: now
            )
        }.value
        guard isCurrent() else { return }
        let published = LimitsRules.published(
            serviceID: pass.service, kind: kind, request: request, share: result.share,
            period: period, stretches: result.stretches, change: result.change
        )
        limitShare = published.load
        limitShareAnswer = published.answer
        limitPastWindows = bucket == nil
            ? nil
            : LimitPastWindows(serviceID: pass.service, kind: kind, windows: result.pastWindows)
    }

    /// Reads `agent-sessions.jsonl` off the main actor. Guarded by the generation
    /// alone, not `canPublish(_:)`: the log is not provider-scoped, so a pass started
    /// under another provider's tab still holds the right answer.
    /// Not guarded by `refreshGeneration`: agent runs are not provider-scoped, and
    /// a load is never made wrong by a usage refresh that started after it. With
    /// the guard, launch-time snapshot churn threw every load away and the tab
    /// stayed empty until a hook event re-keyed the view's task.
    func refreshAgentHistory(historyURL: URL = AgentPaths.historyURL) async {
        let loaded = await Task.detached(priority: .utility) { () -> [AgentSessionRecord] in
            (try? AgentHistoryStore(fileURL: historyURL).load()) ?? []
        }.value
        agentRecords = loaded
    }
}
