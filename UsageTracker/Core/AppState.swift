import Foundation
import Combine
import SwiftUI
import AppKit

@MainActor
final class AppState: ObservableObject {
    static let shared = AppState()

    @Published private(set) var snapshot: UsageSnapshot = .empty {
        didSet { AgentSessionStore.shared.applyLimitReset(Self.claudeLimitReset(in: snapshot, now: Date())) }
    }
    @Published private(set) var isLoading: Bool = false

    private let coordinator = ProviderCoordinator()
    private var inflight: Task<Void, Never>?
    private var timerTask: Task<Void, Never>?
    private var lastRefreshAt: Date = .distantPast
    private var nextAllowedRefresh: Date = .distantPast
    /// Claude's last fetched answer and when its poll started (spec 2026-11-02 Claude limits
    /// from the status line, § Cadence): what a poll the cadence holds back shows again.
    private var lastClaudeFetch: ClaudePollCadenceRules.LastFetch?
    /// When Claude Code's status line last fed Claude's windows (`StatusLineMergeRules`), at
    /// a poll or between polls: for five minutes after it, Claude's endpoint is asked at
    /// most every five minutes.
    private var statusLineAppliedAt: Date?
    /// A user request that arrived while a poll was in flight, or while macOS's keychain dialog
    /// was up: one more poll runs right after instead of silently dropping it (multiple requests
    /// coalesce into a single rerun).
    private var pendingUserRefresh = false
    /// Polling while the Mac sleeps or the screen is locked is pure waste — the
    /// menu bar isn't visible, and some providers spawn CLI subprocesses per poll.
    private var systemAsleep = false
    private var screenLocked = false
    private var isSuspended: Bool { systemAsleep || screenLocked }
    private var suspensionObservers: [NSObjectProtocol] = []
    /// Last successful readings from disk — the source `retainingLastGoodServices`
    /// falls back to when this session has never seen a provider succeed.
    private var lastKnown: [String: LastKnownService] = [:] {
        didSet { lastKnownServiceIDs = Set(lastKnown.keys) }
    }
    /// Which services have a stored reading. Published so Settings → Providers offers
    /// "Forget last known numbers" only where there is something to forget.
    @Published private(set) var lastKnownServiceIDs: Set<String> = []
    /// The last dollars `StatusCosts` produced. The poll refreshes them; an agent
    /// starting a tool reuses them, because it did not change what you spent today.
    private var lastCosts: [String: StatusFileWriter.CostEntry] = [:] {
        didSet {
            todayCosts = lastCosts.mapValues(\.todayCost)
            weekCosts = lastCosts.mapValues(\.weekCost)
        }
    }
    /// The last chats `StatusCosts` produced, kept for exactly the same reason as
    /// `lastCosts`: an agent starting a tool re-publishes the file, and it did not
    /// change which chats ran this week.
    private var lastSessions: [String: [SessionSummary]] = [:]
    /// The last limit shares `StatusCosts` worked out, per provider, with the windows they
    /// were cut for (spec 2026-10-16 § Published data). Kept for the reason
    /// `lastSessions` is: a write between two polls moved no window's percent.
    /// `StatusFileWriter.build` drops any whose window has gone by the time it writes.
    private var lastShares: [String: PublishedShares] = [:]
    /// Today's dollars per service, mirrored out of `lastCosts` so the All-tab cost
    /// tile can lead with today rather than with the week. A service with no local
    /// cost log is absent here, which is what keeps "no log" apart from "$0 today".
    @Published private(set) var todayCosts: [String: Double] = [:]
    /// The week's dollars per service, mirrored out of `lastCosts` for the same tile:
    /// a subscription's Claude snapshot carries no `weekCost`, so the week comes from
    /// the same gathering as today. Absent where there is no local cost log.
    @Published private(set) var weekCosts: [String: Double] = [:]

    /// What the poll asks for: `polledServiceIDs` of the switches and the admin key, set as
    /// each poll starts. nil until the first one has, which is still "loading". The
    /// dashboard's heal reads it, so its fallback never lands on a provider that is off
    /// (spec 2026-10-25 § Package 1).
    @Published private(set) var polledIDs: Set<String>?

    /// Nothing is on: every switch off and no admin key (spec 2026-10-25 § Package 1,
    /// Nothing on). The tooltip, the floating window and the popover say so rather than
    /// "loading…" for good.
    var pollsNothing: Bool { Self.isNothingOn(polledIDs: polledIDs) }

    /// The rule: an empty set is nothing on; nil — no poll has started yet — is loading.
    /// An admin key alone is something on.
    nonisolated static func isNothingOn(polledIDs: Set<String>?) -> Bool {
        polledIDs?.isEmpty == true
    }

    /// Keeps `status.json` current between polls. `$sessions` rather than the store's
    /// `onNeedsYou` / `onDone` hooks: those two belong to `UsageNotifier`, and a
    /// session moving from working to idle still changes what the file says.
    private var agentObserver: AnyCancellable?
    /// The figures each agent session shows, by session id, as `status.json` last took them from
    /// the monitor (spec 2026-11-19 agent resources § Wire format): every write in between
    /// carries them.
    private var lastResources: [String: AgentResourceRules.Figures] = [:]
    /// When the file last took new figures: at most every 30 s (`AgentResourceRules.publishesToFile`).
    private var lastResourcesAt: Date?
    private var resourceObserver: AnyCancellable?
    /// One trailing write is pending, so the throttle can never swallow the last change.
    private var statusWriteScheduled = false
    /// Bumped by every `publishStatusFileAfterPoll()`. Each poll's gather remembers the
    /// value it started under, and its result is applied only while that value is still
    /// the newest (`appliesGather(started:latest:)`).
    private var statusGatherGeneration = 0
    /// The re-merge a burst of status-line folder events folds into (`statusLineChanged`).
    private var statusLineRemerge: Task<Void, Never>?

    private init() {}

    func bootstrap() {
        observeSystemState()
        NetworkPath.shared.start()
        // The names you gave your projects, before the first session is listed and before the first
        // `status.json` is written (spec 2026-12-23 features 4.5 § F8): one small read.
        ProjectAliasModel.shared.load()
        AgentSessionStore.shared.applyAliases(ProjectAliasModel.shared.aliases)
        ProjectAliasModel.shared.onChange = { aliases in
            AgentSessionStore.shared.applyAliases(aliases)
            AppState.shared.republishProjectNames()
        }
        // Package 1's AgentChannel delivers hook events on the main actor. The router
        // registers a held PermissionRequest with the broker before the session store
        // applies it (see AgentEventRouter for why the order matters).
        AgentChannel.shared.onEvent = { event, reply in
            AgentEventRouter.handle(event, reply: reply, store: AgentSessionStore.shared, broker: PermissionBroker.shared)
        }
        observeAgentSessions()
        // CPU and memory per live session with a tty (spec 2026-11-19 agent resources
        // § Sampling): the monitor follows the session list and samples off the main actor.
        AgentResourceMonitor.shared.follow(AgentSessionStore.shared)
        observeAgentResources()
        seedFromLastKnown()
        removeLegacyClaudeTokenCopy()
        refreshNow()
        startTimer()
        // Claude Code's status line leaves Claude's limits in a folder (spec 2026-11-02 Claude
        // limits from the status line, § Design › App). Reading it as it changes dates each
        // reading by the file its API time grew in, and puts it on screen a second later;
        // every poll reads it too.
        Task {
            await StatusLineReadingStore.shared.startWatching {
                // The store's executor, not the main actor: hop explicitly before touching
                // the app's state.
                Task { @MainActor in AppState.shared.statusLineChanged() }
            }
        }
        // Keep awake (spec 2026-10-26 § Behaviour, Visible): what the helper says, once
        // at launch, so a mode armed before a relaunch shows at once. No XPC when the
        // helper was never registered.
        Task { await KeepAwakeModel.shared.refresh() }
    }

    /// When Claude's used-up limit is back, for the rows of the turns that stopped on it (spec
    /// 2026-12-23 features 4.5 § F5).
    nonisolated static func claudeLimitReset(in snapshot: UsageSnapshot, now: Date) -> Date? {
        let buckets = snapshot.services.first { $0.id == ClaudeOAuthProvider.serviceID }?.buckets ?? []
        return LimitBackRules.back(buckets.map { LimitBackRules.Window($0) }, now: now)
    }

    /// The popover opened right after launch was empty for a second — and for a
    /// provider that is closed, empty for good. Seed from disk first: the numbers
    /// are last-known, flagged stale, and the first poll replaces them.
    private func seedFromLastKnown() {
        Task { [weak self] in
            let stored = await LastKnownStore.shared.load()
            // An agy reading after a relaunch borrows the stored plan, account and Argon's
            // name; the provider keeps whatever this run has already read.
            if let antigravity = stored["antigravity"] {
                await AntigravityProvider.shared.seed(from: antigravity)
            }
            await MainActor.run {
                guard let self else { return }
                self.lastKnown = stored
                // The poll started in the same turn may already have landed; fresh
                // data always wins over the file.
                guard !stored.isEmpty, !self.snapshot.hasAnyData else { return }
                self.snapshot = Self.seededSnapshot(from: stored, enabledServiceIDs: self.enabledServiceIDs)
            }
        }
    }

    /// Ruling 1a (spec 2026-10-25 § Package 2): the keychain item where 3.2 and earlier kept a
    /// copy of Claude Code's token goes, once and silently. A keychain that is not certainly
    /// unlocked leaves it for a later launch rather than raise a password panel.
    private func removeLegacyClaudeTokenCopy() {
        Task.detached(priority: .utility) {
            let key = ClaudeCredentialsCache.legacyItemRemovedKey
            let result = ClaudeCredentialsCache.removeLegacyItem(
                alreadyDone: AppDefaults.store.bool(forKey: key),
                keychainUnlocked: KeychainNoUI.isDefaultKeychainCertainlyUnlocked,
                delete: ClaudeCredentialsCache.deleteLegacyItem
            )
            if result == .done { AppDefaults.store.set(true, forKey: key) }
        }
    }

    /// The providers this launch will actually poll, by service id — the same
    /// decisions `performRefresh` hands `ProviderCoordinator.snapshot`, read one turn
    /// earlier. The file remembers every provider that ever reported, so without this
    /// a provider the user has since switched off flashes back onto the All tab at
    /// launch and disappears when the first poll lands. Internal, not private: the
    /// dashboard's heal reads it before the first poll has published `polledIDs`.
    var enabledServiceIDs: Set<String> {
        let adminKey = KeychainStore.loadAdminKey() ?? ""
        return Self.polledServiceIDs(SettingsStore.shared.providerSwitches, hasAdminKey: !adminKey.isEmpty)
    }

    /// The providers on as the switches stand this moment, for what must stop the instant one goes
    /// off, the pet's alert and the ears ("off means off"): `polledIDs` moves only when the next poll
    /// starts, after any slow fetch still running. No keychain: this is read on every draw, so the
    /// admin organisation stays as the poll found it, and it has no switch to flip. nil until the
    /// first poll, like `polledIDs`.
    var switchedOnIDs: Set<String>? {
        Self.switchedOnIDs(polledIDs: polledIDs, switches: SettingsStore.shared.providerSwitches)
    }

    /// `switchedOnIDs` as a rule.
    nonisolated static func switchedOnIDs(
        polledIDs: Set<String>?,
        claudeEnabled: Bool,
        codexEnabled: Bool,
        antigravityEnabled: Bool,
        grokEnabled: Bool,
        mistralEnabled: Bool = false
    ) -> Set<String>? {
        guard let polledIDs else { return nil }
        return polledServiceIDs(
            claudeEnabled: claudeEnabled,
            codexEnabled: codexEnabled,
            antigravityEnabled: antigravityEnabled,
            grokEnabled: grokEnabled,
            mistralEnabled: mistralEnabled,
            hasAdminKey: polledIDs.contains(adminServiceID)
        )
    }

    /// The admin organisation's service id, on while there is a key.
    nonisolated private static let adminServiceID = "anthropic-admin"

    /// `enabledServiceIDs` as a rule: each provider whose switch is on, Claude included
    /// since it has one (spec 2026-10-25 § Package 1), and the admin organisation while
    /// there is a key to call it with. Empty is the "nothing on" state. A stored reading
    /// under any other id — a provider switched off, or one this build no longer polls —
    /// stays in `last-known.json` and is never seeded.
    nonisolated static func polledServiceIDs(
        claudeEnabled: Bool,
        codexEnabled: Bool,
        antigravityEnabled: Bool,
        grokEnabled: Bool,
        // Defaulted so the tests written before Mistral compile unchanged; the app comes
        // through `polledServiceIDs(_:hasAdminKey:)`, which always passes it.
        mistralEnabled: Bool = false,
        hasAdminKey: Bool
    ) -> Set<String> {
        var ids: Set<String> = []
        if claudeEnabled { ids.insert("claude") }
        if codexEnabled { ids.insert("codex") }
        if antigravityEnabled { ids.insert("antigravity") }
        if grokEnabled { ids.insert("grok") }
        if mistralEnabled { ids.insert(MistralProvider.serviceID) }
        if hasAdminKey { ids.insert(adminServiceID) }
        return ids
    }

    /// `polledServiceIDs` from the switches as Settings reads them (`SettingsStore.providerSwitches`).
    nonisolated static func polledServiceIDs(_ switches: ProviderSwitches, hasAdminKey: Bool) -> Set<String> {
        polledServiceIDs(
            claudeEnabled: switches.claude,
            codexEnabled: switches.codex,
            antigravityEnabled: switches.antigravity,
            grokEnabled: switches.grok,
            mistralEnabled: switches.mistral,
            hasAdminKey: hasAdminKey
        )
    }

    /// `switchedOnIDs` from the same value.
    nonisolated static func switchedOnIDs(polledIDs: Set<String>?, switches: ProviderSwitches) -> Set<String>? {
        guard let polledIDs else { return nil }
        return polledServiceIDs(switches, hasAdminKey: polledIDs.contains(adminServiceID))
    }

    /// Stored readings as a snapshot: the numbers, no state message, and the quiet
    /// `.notRunning` chip — nothing has been polled yet this session. `fetchedAt` is
    /// the newest stored reading, so the header says "Updated 3h ago" rather than
    /// claiming the app just refreshed.
    ///
    /// `enabledServiceIDs` is the set this launch will poll; a stored provider outside
    /// it is dropped rather than shown for a second. nil means "don't filter" — the
    /// seeding call always passes a set, and the default keeps the rule callable on
    /// its own terms in a test.
    nonisolated static func seededSnapshot(
        from stored: [String: LastKnownService],
        enabledServiceIDs: Set<String>? = nil
    ) -> UsageSnapshot {
        let stored = enabledServiceIDs.map { enabled in
            stored.filter { enabled.contains($0.key) }
        } ?? stored
        guard !stored.isEmpty else { return .empty }
        let services = stored
            .sorted { ($0.value.order, $0.key) < ($1.value.order, $1.key) }
            .map { pair in
                ServiceSnapshot(
                    id: pair.key,
                    displayName: pair.value.displayName,
                    icon: pair.value.icon,
                    plan: pair.value.plan,
                    accountLabel: pair.value.accountLabel,
                    buckets: pair.value.buckets,
                    extraUsage: pair.value.extraUsage,
                    weekCost: pair.value.weekCost,
                    state: .notRunning,
                    stateMessage: nil,
                    fetchedAt: pair.value.fetchedAt,
                    // Stored numbers are an earlier reading by definition; the flag is
                    // what lets a spend-only entry dim like one with windows.
                    isCarriedOver: true
                )
            }
        return UsageSnapshot(
            services: services,
            fetchedAt: services.map(\.fetchedAt).max() ?? .distantPast,
            isStale: true,
            lastError: nil
        )
    }

    private func observeSystemState() {
        let workspace = NSWorkspace.shared.notificationCenter
        let distributed = DistributedNotificationCenter.default()
        // @Sendable because NotificationCenter hands the block to its own queue;
        // it captures only two Bools and a weak main-actor reference.
        func handler(asleep: Bool? = nil, locked: Bool? = nil) -> @Sendable (Notification) -> Void {
            { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.setSuspension(asleep: asleep, locked: locked)
                }
            }
        }
        suspensionObservers = [
            workspace.addObserver(forName: NSWorkspace.willSleepNotification, object: nil,
                                  queue: .main, using: handler(asleep: true)),
            workspace.addObserver(forName: NSWorkspace.didWakeNotification, object: nil,
                                  queue: .main, using: handler(asleep: false)),
            distributed.addObserver(forName: .init("com.apple.screenIsLocked"), object: nil,
                                    queue: .main, using: handler(locked: true)),
            distributed.addObserver(forName: .init("com.apple.screenIsUnlocked"), object: nil,
                                    queue: .main, using: handler(locked: false)),
        ]
        // Back from Terminal after Sign in (spec 2026-10-25 § Package 2).
        suspensionObservers.append(
            NotificationCenter.default.addObserver(
                forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in await self?.refreshIfSignInPending() }
            }
        )
    }

    private func setSuspension(asleep: Bool?, locked: Bool?) {
        let wasSuspended = isSuspended
        if let asleep { systemAsleep = asleep }
        if let locked { screenLocked = locked }
        if wasSuspended != isSuspended {
            AgentResourceMonitor.shared.setSuspended(isSuspended)
            UsageNotifier.shared.restartProviderWatch()
        }
        // Coming back from sleep/lock: the data on screen is stale — refresh
        // right away instead of waiting out the remainder of the poll interval.
        if wasSuspended && !isSuspended {
            refreshNow(userInitiated: false)
            Task { await KeepAwakeModel.shared.pollIfNeeded() }
        }
    }

    /// Omelette came to the front. While a sign-in launched from the button is pending, poll at
    /// once rather than a poll interval later, so the numbers are there when the user is. Any
    /// other activation (Settings, the dashboard) keeps the poll's own rhythm and its
    /// Retry-After backoff.
    private func refreshIfSignInPending() async {
        guard await ClaudeRenewalGate.shared.isSignInPending(now: Date()) else { return }
        refreshNow()
    }

    /// User-initiated by default (settings toggles, Refresh buttons). A user
    /// request is never silently dropped: mid-flight it's remembered and rerun
    /// once the current poll finishes, and it bypasses the Retry-After backoff
    /// (one deliberate request isn't a hammer — a re-enabled provider used to
    /// stay invisible for up to the backoff/interval because of this). The
    /// timer passes `userInitiated: false` and keeps honoring the backoff.
    /// Opening the popover is not a reason to ignore a 429 backoff or to hit the
    /// usage endpoint again seconds after the last poll: opening and closing it a
    /// few times while debugging is exactly how the endpoint was driven into a
    /// burst of 429s on 2026-09-03. Ten seconds keeps "open = fresh" true in
    /// practice (the timer runs every 60 s) without letting clicks multiply calls.
    /// The window `applyPayAsYouGo` invents for an account that reports none of its
    /// own. Named here because `StatusFileWriter` has to tell it apart from a window a
    /// provider actually reported — a budget Omelette made up is not evidence of a
    /// subscription.
    nonisolated static let payAsYouGoBudgetBucketID = "claude_weekly_budget"

    nonisolated static let popoverRefreshFloor: TimeInterval = 10

    nonisolated static func shouldRefreshOnPopoverOpen(lastRefreshAt: Date, now: Date) -> Bool {
        now.timeIntervalSince(lastRefreshAt) >= popoverRefreshFloor
    }

    /// The popover's entry point: a poll only if the last one is old enough, and
    /// even then subject to the server's Retry-After like the timer's polls.
    func refreshForPopover() {
        guard Self.shouldRefreshOnPopoverOpen(lastRefreshAt: lastRefreshAt, now: Date()) else { return }
        // Not a user request — it keeps the Retry-After backoff — but it asks Claude's
        // endpoint whatever the status line feeds (spec 2026-11-02 § Cadence).
        refreshNow(userInitiated: false, trigger: .asked)
    }

    /// `trigger` says whether this poll may hold Claude's endpoint back while Claude Code's
    /// status line feeds it (spec 2026-11-02 § Cadence). Left out, a user request asks and
    /// the timer or a wake may hold.
    func refreshNow(userInitiated: Bool = true, trigger: ClaudePollCadenceRules.Trigger? = nil) {
        switch Self.refreshCall(
            isPolling: inflight != nil, isAsking: ClaudeKeychainAccessModel.shared.isAsking,
            userInitiated: userInitiated
        ) {
        case .start:
            break
        case .keep:
            // Only a user request pends: `ClaudePollCadenceRules.pendingRerunTrigger` rests on it.
            pendingUserRefresh = true
            return
        case .drop:
            return
        }
        let now = Date()
        if !userInitiated {
            // Respect a server Retry-After from a previous 429 instead of hammering the endpoint.
            if now < nextAllowedRefresh { return }
            if now.timeIntervalSince(lastRefreshAt) < 0.5 { return }
        }
        startRefresh(at: now, trigger: ClaudePollCadenceRules.trigger(explicit: trigger, userInitiated: userInitiated))
    }

    enum RefreshCall: Equatable, Sendable {
        case start
        /// Remembered (`pendingUserRefresh`), and run by `runPendingRefresh`.
        case keep
        case drop
    }

    /// One poll at a time, and none while macOS's keychain dialog is up: a poll's first read waits,
    /// on the main thread, for the lock the dialog holds (spec 2026-12-23 UX pass § U3, O17).
    nonisolated static func refreshCall(isPolling: Bool, isAsking: Bool, userInitiated: Bool) -> RefreshCall {
        guard isPolling || isAsking else { return .start }
        return userInitiated ? .keep : .drop
    }

    nonisolated static func runsPending(pending: Bool, isPolling: Bool, isAsking: Bool) -> Bool {
        pending && !isPolling && !isAsking
    }

    /// Called where what a kept request waited for has ended: a poll, or a keychain dialog that was
    /// denied. A granted one polls by itself.
    func runPendingRefresh() {
        guard Self.runsPending(
            pending: pendingUserRefresh, isPolling: inflight != nil,
            isAsking: ClaudeKeychainAccessModel.shared.isAsking
        ) else { return }
        startRefresh(at: Date(), trigger: ClaudePollCadenceRules.pendingRerunTrigger)
    }

    private func startRefresh(at now: Date, trigger: ClaudePollCadenceRules.Trigger) {
        // This poll is the one a kept request waited for.
        pendingUserRefresh = false
        // Decided before the stamp (spec 2026-11-02 § Cadence; session ruling 2026-11-02): a
        // poll that shows Claude's last answer instead of asking does not move the popover's
        // floor, so an island opened right after it still asks.
        let claudeHeld = ClaudePollCadenceRules.heldAnswer(
            last: lastClaudeFetch,
            claudeEnabled: SettingsStore.shared.claudeProviderEnabled,
            trigger: trigger,
            statusLineAppliedAt: statusLineAppliedAt,
            refreshIntervalSeconds: SettingsStore.shared.refreshIntervalSeconds,
            now: now
        )
        lastRefreshAt = ClaudePollCadenceRules.refreshStamp(
            previous: lastRefreshAt, pollAt: now, held: claudeHeld != nil
        )
        inflight = Task { [weak self] in
            await self?.performRefresh(claudeHeld: claudeHeld, startedAt: now)
            await MainActor.run {
                guard let self else { return }
                self.inflight = nil
                self.runPendingRefresh()
            }
        }
    }

    /// What a poll knows before it asks any provider.
    struct PollStart: Equatable, Sendable {
        let polled: Set<String>
        let adminKey: String?
    }

    /// A poll's first steps, in the order that matters (spec 2026-12-23 UX pass § U3, O17): the
    /// Admin key is read once, first. After the wait for the price table macOS's keychain dialog
    /// may be up, and a read then would hold the main thread until it is answered.
    static func pollStart(
        switches: ProviderSwitches,
        readAdminKey: @MainActor () -> String?,
        publish: @MainActor (Set<String>) -> Void,
        refreshPrices: @MainActor () async -> Void
    ) async -> PollStart {
        let adminKey = readAdminKey()
        // The same rule the launch seed uses (`enabledServiceIDs`).
        let polled = polledServiceIDs(switches, hasAdminKey: adminKey?.isEmpty == false)
        // Published before anything is awaited, so every reader sees it while the poll runs.
        publish(polled)
        await refreshPrices()
        return PollStart(polled: polled, adminKey: adminKey)
    }

    private func performRefresh(claudeHeld: ServiceSnapshot?, startedAt: Date) async {
        isLoading = true
        defer { isLoading = false }

        let polledBefore = polledIDs
        let start = await Self.pollStart(
            switches: SettingsStore.shared.providerSwitches,
            readAdminKey: { KeychainStore.loadAdminKey() },
            // Only when it moved: every assignment redraws whatever observes the app.
            publish: { if polledIDs != $0 { polledIDs = $0 } },
            // Cheap daily no-op: keeps CLI cost rates current from models.dev.
            refreshPrices: { await ModelsDevPricing.refreshIfStale() }
        )
        let polled = start.polled
        let polledMoved = polledBefore != polled
        let held = ClaudePollCadenceRules.honouredHeld(claudeHeld, polled: polled)

        let beta = SettingsStore.shared.anthropicBetaHeader
        let preferAdmin = SettingsStore.shared.preferAdminWhenAvailable
        var next = await coordinator.snapshot(
            polled: polled,
            adminKey: start.adminKey,
            betaHeader: beta,
            preferAdmin: preferAdmin,
            // While Claude Code's status line feeds Claude's two windows, a held poll shows
            // Claude's last answer instead of asking (spec 2026-11-02 Claude limits from the
            // status line, § Cadence). The other providers poll as before.
            claudeHeld: held
        )
        // Claude's answer as the provider gave it, before anything below dresses it, dated by
        // the poll's start: what the interval is measured from.
        lastClaudeFetch = ClaudePollCadenceRules.lastFetch(
            after: next.services, held: held, previous: lastClaudeFetch, at: startedAt
        )
        // Before retention: a Codex account that answered without the windows it had a
        // poll ago becomes a failure, so the step below keeps its old numbers, dimmed.
        next = CodexProvider.flaggingMissingWindows(in: next, previous: snapshot, stored: lastKnown)
        next = await Self.applyPayAsYouGo(to: next)
        // Claude Code's status line, read at every poll as well as on the folder's own
        // events (spec 2026-11-02 Claude limits from the status line, § Design › App).
        let statusLineNow = Date()
        let statusLine = await StatusLineReadingStore.shared.load(now: statusLineNow)
        // Per service, never the whole array: a failed provider keeps its last good
        // reading beside its state chip, and a provider this poll no longer returned
        // (switched off) is gone. Then Claude's session and weekly windows from the status
        // line, where its reading is newer. From here on `next` is what the app shows.
        let shown = Self.shownAfterPoll(
            previous: snapshot,
            next: next,
            stored: lastKnown,
            statusLine: statusLine,
            defaultConfigDir: StatusLineMergeRules.defaultConfigDir(
                home: FileManager.default.homeDirectoryForCurrentUser
            ),
            now: statusLineNow
        )
        next = shown.snapshot
        // A window the status line fed keeps Claude's endpoint slow for five minutes.
        if shown.applied { statusLineAppliedAt = statusLineNow }
        snapshot = next
        // The Sign in button follows what Claude just said (spec 2026-10-25 § Package 2).
        ClaudeSignInModel.shared.pollLanded(claude: next.services.first { $0.id == ClaudeOAuthProvider.serviceID })

        // The disk copy, for the next launch and for retention on a later poll. Only
        // ok readings with windows or spend are written; the store skips unchanged numbers.
        await LastKnownStore.shared.remember(snapshot.services)
        lastKnown = await LastKnownStore.shared.load()

        // Back off polling until any server-requested Retry-After elapses (clamped to 5m);
        // a clean fetch clears the backoff.
        if let backoff = next.services.compactMap(\.retryAfter).max(), backoff > 0 {
            nextAllowedRefresh = Date().addingTimeInterval(min(backoff, 300))
        } else {
            nextAllowedRefresh = .distantPast
        }

        // Every poll, an empty one too: `WidgetBridge.publish` decides whether the file
        // changes, and a widget never told "nothing to show" keeps the last numbers.
        WidgetBridge.publish(
            next.services, at: next.fetchedAt, mode: SettingsStore.shared.percentMode,
            polled: polledIDs
        )
        // Every healthy provider gets a history point, not just Claude — the
        // dashboard's charts and the pace prediction are per service now.
        var recordedAny = false
        for service in next.services where service.state == .ok {
            await HistoryStore.shared.append(snapshot: service)
            recordedAny = true
        }
        // Also when the polled set moved with nothing recorded (every provider off, or
        // failing): the heal inside must still move a selection off a provider that is
        // off, dashboard open or not.
        if recordedAny || polledMoved {
            await DashboardState.shared.refreshDerived()
        }
        // Deliberately after the history append: the pace alert predicts from a slice
        // that has to include this poll's data point to be current.
        await UsageNotifier.shared.evaluate(snapshot: next, isOnline: NetworkPath.shared.isOnline)
        NotificationCenter.default.post(name: .snapshotUpdated, object: nil)
        await scanAgentsPassively()
        publishStatusFileAfterPoll()
    }

    /// Sessions no hook has spoken for, read from the CLIs' own logs. Riding the poll
    /// tick means it inherits the 60-second cadence and, more importantly, the
    /// sleep/lock suspension — a laptop with the lid shut walks no log trees. The scan
    /// itself is file I/O over two directory trees, and for Claude's rows a look at their
    /// processes, so it runs off the main actor and only the merge comes back.
    private func scanAgentsPassively() async {
        let claudeProjects = AgentPaths.claudeProjectsURL
        let codexSessions = AgentPaths.codexSessionsURL
        let claudeSessions = AgentPaths.claudeSessionsURL
        let renewalDirectory = ClaudeRenewalProbe.directory
        let scanned = await Task.detached(priority: .utility) {
            // Omelette's own renewal start of Claude Code is not a session.
            let renewal = ClaudeRenewalProbe.storedSessionID(in: renewalDirectory).map { [$0] } ?? []
            return PassiveSessionScanner.scan(
                claudeProjects: claudeProjects, codexSessions: codexSessions,
                ignoringClaudeSessions: Set(renewal), claudeSessions: claudeSessions
            )
        }.value
        AgentSessionStore.shared.mergePassive(scanned)
        AgentSessionStore.shared.pruneStale()
        // Which repository each worktree a session runs in belongs to, looked up while the
        // worktree is on disk, so the Limits tab still counts its chats under that
        // repository once it is removed (`WorktreeStore`). The poll does not wait for it.
        let paths = AgentSessionStore.shared.sessions.compactMap(\.cwd)
        Task.detached(priority: .utility) {
            await WorktreeStore.shared.learn(paths: paths)
        }
    }

    /// `status.json` for the `omelette` CLI: the numbers this poll produced, plus the
    /// dollars from the cost logs. Gathering and writing both happen off the main
    /// actor — the aggregators are actors and their scan is file I/O — so a slow log
    /// tree delays the file, never the poll or the menu bar.
    ///
    /// Each chat's limit shares are worked out in the same task, once per poll: the
    /// snapshot and the budget are read here, on the main actor, and the rule runs in
    /// `gather`, which this poll does not wait for.
    private func publishStatusFileAfterPoll() {
        statusGatherGeneration &+= 1
        let generation = statusGatherGeneration
        let services = snapshot.services
        let ids = Set(services.map(\.id))
        let weeklyBudgetUSD = SettingsStore.shared.claudeWeeklyBudgetUSD
        Task { [weak self] in
            let gathered = await StatusCosts.gather(
                serviceIDs: ids, services: services, weeklyBudgetUSD: weeklyBudgetUSD
            )
            await MainActor.run {
                guard let self,
                      AppState.appliesGather(started: generation, latest: self.statusGatherGeneration)
                else { return }
                self.lastCosts = gathered.costs
                self.lastSessions = gathered.sessions
                self.lastShares = gathered.shares
                // Before the write, so this poll's file has the names.
                AgentSessionStore.shared.applyNames(gathered.names)
                self.publishStatusFile(
                    costs: gathered.costs, sessions: gathered.sessions, shares: gathered.shares
                )
            }
        }
    }

    /// Whether a gather's costs, chats and shares may still be applied: only while no
    /// later poll has started a gather of its own. Gathers run concurrently and can
    /// finish out of order. One that finished last would put an older poll's numbers
    /// back on disk, and into the caches the writes between polls reuse.
    nonisolated static func appliesGather(started generation: Int, latest: Int) -> Bool {
        generation == latest
    }

    /// The display mode changed. Not one number moved, but two files on disk carry
    /// the mode with them — the widget's App Group snapshot and `status.json` — and
    /// a desktop widget that keeps counting up until the next poll (five minutes, on
    /// the slowest refresh setting) reads as a switch that does not work.
    ///
    /// The costs and chats are reused rather than re-gathered: flipping a display
    /// preference did not change what was spent today, and re-walking two log trees
    /// on a toggle would be a second of file I/O for no new information.
    func republishDisplayMode() {
        WidgetBridge.publish(
            snapshot.services, at: snapshot.fetchedAt, mode: SettingsStore.shared.percentMode,
            polled: polledIDs
        )
        // The writer's own throttle may swallow this one; it schedules a trailing
        // write when it does, so the last state always reaches disk.
        publishStatusFile(costs: lastCosts, sessions: lastSessions, shares: lastShares)
    }

    /// A project has another name now. Not one number moved: the chats of the last poll are written
    /// again under the new names, for the CLI and the MCP server.
    func republishProjectNames() {
        publishStatusFile(costs: lastCosts, sessions: lastSessions, shares: lastShares)
    }

    /// Claude Code's status line changed between polls (spec 2026-11-02 Claude limits from
    /// the status line, § Design › App; session ruling 2026-11-02). A second after the last
    /// folder event of a burst, the newest reading goes into the snapshot on screen, so
    /// Claude's two windows follow Claude Code's answers rather than the poll — during a
    /// Retry-After backoff too, since nothing is fetched. On the main actor: the store's
    /// listener hops here explicitly.
    func statusLineChanged() {
        statusLineRemerge?.cancel()
        statusLineRemerge = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(AppState.statusLineRemergeDelay * 1_000_000_000))
            guard !Task.isCancelled else { return }
            let sessions = await StatusLineReadingStore.shared.sessions
            self?.applyStatusLine(sessions)
        }
    }

    /// The re-merge itself: the snapshot, the widget and `status.json`. `LastKnownStore`,
    /// history and the notifications wait for the next poll, which carries the same numbers.
    private func applyStatusLine(_ sessions: [StatusLineFreshnessRules.Session]) {
        let now = Date()
        guard let fed = Self.statusLineRemerged(
            snapshot,
            sessions: sessions,
            defaultConfigDir: StatusLineMergeRules.defaultConfigDir(
                home: FileManager.default.homeDirectoryForCurrentUser
            ),
            now: now
        ) else { return }
        // A reading put on screen between polls keeps Claude's endpoint slow as well.
        statusLineAppliedAt = now
        snapshot = fed.snapshot
        WidgetBridge.publish(
            snapshot.services, at: snapshot.fetchedAt, mode: SettingsStore.shared.percentMode,
            polled: polledIDs
        )
        publishStatusFile(costs: lastCosts, sessions: lastSessions, shares: lastShares)
    }

    /// The agent list changes far more often than the poll does, and the CLI's flag
    /// count comes from it. `@Published` sends on the main actor because the store is
    /// `@MainActor`, which is what makes `assumeIsolated` true here rather than hopeful.
    private func observeAgentSessions() {
        agentObserver = Self.agentSummaries(of: AgentSessionStore.shared.$sessions)
            .sink { agents in
                MainActor.assumeIsolated {
                    AppState.shared.publishStatusFile(
                        costs: AppState.shared.lastCosts,
                        sessions: AppState.shared.lastSessions,
                        shares: AppState.shared.lastShares,
                        agents: agents
                    )
                }
            }
    }

    /// New figures go into `status.json` with the costs, chats and shares the last poll left, at
    /// most every 30 s, and at once when a session gains or loses its figures
    /// (`AgentResourceRules.publishesToFile`): the 5 s readings while the island or the Agents tab
    /// is open feed the views only (spec 2026-11-19 agent resources § Sampling). `@Published`
    /// sends before the value lands, so the sent figures are the ones kept.
    private func observeAgentResources() {
        resourceObserver = Self.resourceWrites(of: AgentResourceMonitor.shared)
            .sink { write in
                MainActor.assumeIsolated {
                    let app = AppState.shared
                    let now = Date()
                    guard AgentResourceRules.publishesToFile(
                        write.figures, over: app.lastResources, lastAt: app.lastResourcesAt, now: now
                    ) else { return }
                    app.lastResources = write.figures
                    app.lastResourcesAt = now
                    app.publishStatusFile(
                        costs: app.lastCosts, sessions: app.lastSessions, shares: app.lastShares,
                        agents: write.agents
                    )
                }
            }
    }

    /// What a write for a change of the monitor's figures carries: the figures it sent, and the
    /// agents from the list the monitor was handed. A session
    /// that ends changes `bySession` inside the session store's own `willSet` (the monitor's
    /// `follow` sink recomputes it synchronously), when `AgentSessionStore.shared.sessions` still
    /// holds the list from before the change; the monitor stores the new list before it
    /// recomputes, so the session that ended does not come back in the file.
    static func resourceWrites(
        of monitor: AgentResourceMonitor
    ) -> AnyPublisher<(figures: [String: AgentResourceRules.Figures], agents: StatusFileWriter.AgentSummary), Never> {
        monitor.$bySession
            .dropFirst()
            .map { figures in
                MainActor.assumeIsolated {
                    (figures: figures, agents: StatusFileWriter.AgentSummary(sessions: monitor.sessions))
                }
            }
            .eraseToAnyPublisher()
    }

    /// What the file should say about the agents, from the list the store's publisher
    /// hands its subscribers. `@Published` delivers in `willSet`: while a subscriber runs,
    /// the store's own `sessions` still holds the list from before the change, so a
    /// session `SessionEnd` just removed is still in it. Reading the property there kept
    /// an ended session in `status.json` — the status line, `omelette status`,
    /// `get_agents` — until the next poll.
    nonisolated static func agentSummaries(
        of sessions: Published<[AgentSession]>.Publisher
    ) -> AnyPublisher<StatusFileWriter.AgentSummary, Never> {
        sessions
            .map { StatusFileWriter.AgentSummary(sessions: $0) }
            .eraseToAnyPublisher()
    }

    /// Writes the file, or schedules one write for when the throttle allows it — the
    /// last change has to reach disk, or a status line spends the rest of the day
    /// showing a flag for an agent that stopped waiting an hour ago. `agents` is the list
    /// the agent observer was handed; the poll's writes and the trailing write read the
    /// store, which holds the current list by then.
    private func publishStatusFile(
        costs: [String: StatusFileWriter.CostEntry],
        sessions: [String: [SessionSummary]],
        shares: [String: PublishedShares],
        agents: StatusFileWriter.AgentSummary? = nil
    ) {
        let built = StatusFileWriter.build(
            aliases: ProjectAliasModel.shared.aliases,
            services: snapshot.services,
            costs: costs,
            sessions: sessions,
            shares: shares,
            // Read at every write: a cleared budget drops its share at once.
            weeklyBudgetUSD: SettingsStore.shared.claudeWeeklyBudgetUSD,
            agents: agents ?? StatusFileWriter.AgentSummary(sessions: AgentSessionStore.shared.sessions),
            resources: lastResources,
            now: Date(),
            mode: SettingsStore.shared.percentMode
        )
        Task { [weak self] in
            let wrote = await StatusFileWriter.shared.write(built)
            guard !wrote else { return }
            await MainActor.run { self?.scheduleTrailingStatusWrite() }
        }
    }

    private func scheduleTrailingStatusWrite() {
        guard !statusWriteScheduled else { return }
        statusWriteScheduled = true
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(StatusFileWriter.minimumInterval * 1_000_000_000))
            await MainActor.run {
                guard let self else { return }
                self.statusWriteScheduled = false
                self.publishStatusFile(costs: self.lastCosts, sessions: self.lastSessions, shares: self.lastShares)
            }
        }
    }

    /// Pay-as-you-go accounts (Enterprise API billing) get no rate-limit windows from
    /// the usage endpoint, which used to leave the menu bar empty. Give them a
    /// presence anyway: local CLI spend as `weekCost` ($ pill + "Last 7 days" row),
    /// and — when the user sets a weekly budget — a synthetic bucket that lights up
    /// the whole percentage UI: bars, hero header, threshold notifications.
    private static func applyPayAsYouGo(to snapshot: UsageSnapshot) async -> UsageSnapshot {
        guard let idx = snapshot.services.firstIndex(where: { $0.id == "claude" && $0.state == .ok }) else {
            return snapshot
        }
        var claude = snapshot.services[idx]
        // Debug hook: `defaults write com.usagetracker.app debugForcePAYG -bool true`
        // simulates a windowless account on a subscription machine.
        if AppDefaults.store.bool(forKey: "debugForcePAYG") {
            claude = Self.strippingBuckets(claude)
        }
        guard claude.buckets.isEmpty else { return snapshot }

        await JSONLAggregator.shared.refresh()
        let breakdown = await JSONLAggregator.shared.breakdown()
        guard breakdown.weekCost > 0 else { return snapshot }

        var buckets: [UsageBucket] = []
        let budget = SettingsStore.shared.claudeWeeklyBudgetUSD
        if budget > 0 {
            buckets.append(UsageBucket(
                id: Self.payAsYouGoBudgetBucketID,
                label: "Weekly budget",
                utilization: breakdown.weekCost / budget * 100,
                resetsAt: .distantFuture,
                kind: .weekly
            ))
        }
        NSLog("[UT] PAYG mode: weekCost $%.2f, budget %@", breakdown.weekCost,
              budget > 0 ? String(format: "%.0f%%", breakdown.weekCost / budget * 100) : "off")

        var services = snapshot.services
        services[idx] = ServiceSnapshot(
            id: claude.id,
            displayName: claude.displayName,
            icon: claude.icon,
            plan: claude.plan,
            accountLabel: claude.accountLabel,
            buckets: buckets,
            extraUsage: claude.extraUsage,
            weekCost: breakdown.weekCost,
            state: .ok,
            stateMessage: claude.stateMessage,
            fetchedAt: claude.fetchedAt,
            retryAfter: claude.retryAfter
        )
        return UsageSnapshot(
            services: services,
            fetchedAt: snapshot.fetchedAt,
            isStale: snapshot.isStale,
            lastError: snapshot.lastError
        )
    }

    /// Per-service last-good retention. The whole-snapshot keep-on-failure logic
    /// stopped helping once there were several providers: with Codex healthy, a
    /// rate-limited Claude replaced its bars with a bare error tile. Instead, a
    /// service that comes back failed keeps its previous data (bars, plan, costs)
    /// alongside the error state — the badge says what's wrong, the numbers stay.
    ///
    /// Two sources, in order: this session's own last good poll, then the file. The
    /// file is what carries Antigravity's numbers through a relaunch with the app
    /// closed, which nothing did before.
    nonisolated static func retainingLastGoodServices(
        previous: UsageSnapshot,
        next: UsageSnapshot,
        stored: [String: LastKnownService] = [:]
    ) -> UsageSnapshot {
        let services = next.services.map { service -> ServiceSnapshot in
            guard service.state != .ok, service.buckets.isEmpty else { return service }
            let source: LastKnownService? = {
                // A previous reading counts when it has content — windows, or a
                // pay-as-you-go account's dollars — and was a reading: healthy, or itself
                // carried over. A signed-out Grok's live spend is neither, and taking it
                // as a source would freeze that spend at its first value.
                if let prev = previous.services.first(where: { $0.id == service.id }),
                   prev.hasContent, prev.state == .ok || prev.isRetained {
                    return LastKnownService(from: prev, order: 0)
                }
                guard let entry = stored[service.id], entry.hasContent else { return nil }
                return entry
            }()
            guard let source else { return service }
            return ServiceSnapshot(
                id: service.id,
                displayName: service.displayName,
                icon: service.icon,
                plan: source.plan,
                accountLabel: source.accountLabel,
                buckets: source.buckets,
                extraUsage: source.extraUsage,
                weekCost: source.weekCost,
                state: service.state,
                stateMessage: service.stateMessage,
                fetchedAt: source.fetchedAt,
                retryAfter: service.retryAfter,
                isCarriedOver: true,
                signedOutReason: service.signedOutReason
            )
        }
        return UsageSnapshot(
            services: services,
            fetchedAt: next.fetchedAt,
            isStale: next.isStale,
            lastError: next.lastError
        )
    }

    /// What the app shows after a poll: this poll's services, each failed one carrying
    /// only what `retainingLastGoodServices` kept for it.
    ///
    /// Replaces the whole-snapshot fallback, which kept the *previous* array whenever the
    /// new one had no windows at all. It predated per-service retention, and with several
    /// providers it resurrected one the user had just switched off: Codex the only
    /// provider with windows, Claude signed out, Codex disabled — the coordinator drops
    /// it, the poll has no windows, and the old array came back with Codex `.ok` on every
    /// poll until relaunch. So a service absent from `next` is gone, and a previous `.ok`
    /// never stands in for a new failure: the failure keeps its state and its last reading.
    ///
    /// `isStale` says every service failed. `fetchedAt` is then the newest retained
    /// reading, so "Updated …" and "showing data from …" date the numbers rather than the
    /// attempt that failed to replace them.
    nonisolated static func mergingPoll(
        previous: UsageSnapshot,
        next: UsageSnapshot,
        stored: [String: LastKnownService] = [:]
    ) -> UsageSnapshot {
        let merged = retainingLastGoodServices(previous: previous, next: next, stored: stored)
        let allFailed = !merged.services.isEmpty && merged.services.allSatisfy { $0.state != .ok }
        return UsageSnapshot(
            services: merged.services,
            fetchedAt: allFailed
                ? (merged.services.compactMap(\.retainedAt).max() ?? merged.fetchedAt)
                : merged.fetchedAt,
            isStale: allFailed,
            lastError: merged.lastError
        )
    }

    /// What the app shows after a poll: `mergingPoll`'s retention first, then Claude's
    /// session and weekly windows from Claude Code's status line where its reading is newer
    /// (`StatusLineMergeRules`, spec 2026-11-02 § Design › App). In that order: a failed
    /// Claude keeps its last-known numbers, dimmed, and the status line then freshens the
    /// two it knows; the next poll's retention carries the windows it fed, tag and all.
    nonisolated static func shownAfterPoll(
        previous: UsageSnapshot,
        next: UsageSnapshot,
        stored: [String: LastKnownService],
        statusLine: [StatusLineFreshnessRules.Session],
        defaultConfigDir: String,
        now: Date
    ) -> StatusLineMergeRules.Result {
        StatusLineMergeRules.merge(
            mergingPoll(previous: previous, next: next, stored: stored),
            sessions: statusLine,
            defaultConfigDir: defaultConfigDir,
            now: now
        )
    }

    /// How long a burst of status-line folder events is folded into one re-merge: Claude
    /// Code renames each drop over the last, and one answer can rewrite it more than once.
    nonisolated static let statusLineRemergeDelay: TimeInterval = 1

    /// What to show when Claude Code's status line changed between polls (session ruling
    /// 2026-11-02): the snapshot on screen with the newest reading merged in
    /// (`StatusLineMergeRules`), or nil when that changes nothing. No fetch and no
    /// retention — the snapshot on screen already is retention's output, and the next poll
    /// does both — so it runs as well while a Retry-After backoff holds every poll.
    nonisolated static func statusLineRemerged(
        _ shown: UsageSnapshot,
        sessions: [StatusLineFreshnessRules.Session],
        defaultConfigDir: String,
        now: Date
    ) -> StatusLineMergeRules.Result? {
        let fed = StatusLineMergeRules.merge(shown, sessions: sessions, defaultConfigDir: defaultConfigDir, now: now)
        guard fed.applied, fed.snapshot != shown else { return nil }
        return fed
    }

    private static func strippingBuckets(_ s: ServiceSnapshot) -> ServiceSnapshot {
        ServiceSnapshot(
            id: s.id, displayName: s.displayName, icon: s.icon, plan: s.plan,
            accountLabel: s.accountLabel, buckets: [], extraUsage: s.extraUsage,
            weekCost: s.weekCost, state: s.state, stateMessage: s.stateMessage,
            fetchedAt: s.fetchedAt, retryAfter: s.retryAfter
        )
    }

    /// How long the poll loop waits for a stored refresh interval, in seconds: 15 at the least and a day
    /// at the most. Settings offers half a minute to five; a number written from outside can be any,
    /// and the nanoseconds of the largest do not fit the sleep. What is stored stays as it is.
    nonisolated static func pollWait(storedSeconds: Int) -> Int {
        min(86_400, max(15, storedSeconds))
    }

    private func startTimer() {
        timerTask?.cancel()
        timerTask = Task { [weak self] in
            while !Task.isCancelled {
                let wait = Self.pollWait(storedSeconds: SettingsStore.shared.refreshIntervalSeconds)
                do {
                    try await Task.sleep(nanoseconds: UInt64(wait) * 1_000_000_000)
                } catch {
                    return // cancelled
                }
                guard !Task.isCancelled else { return }
                guard let self, !self.isSuspended else { continue }
                self.refreshNow(userInitiated: false)
                // The marker must not outlive a mode the helper ended (floor, restart, stop),
                // and an arm whose reply was lost must still show: ask the helper on every
                // tick while armed or unreconciled. Its own task, so a slow reply never holds
                // the loop; outside a poll's Retry-After backoff, which is about the usage API.
                Task { await KeepAwakeModel.shared.pollIfNeeded() }
            }
        }
    }

    /// Settings → Providers → "Forget last known numbers". The stored entry and the
    /// dimmed numbers on screen go in the same turn: a button whose effect only shows
    /// up after the next poll reads as broken. The file write is the slow half and
    /// rides its own task.
    func forgetLastKnown(serviceID: String) {
        lastKnown.removeValue(forKey: serviceID)
        snapshot = Self.droppingRetained(serviceID: serviceID, from: snapshot)
        // The widget shows the same numbers on the desktop. Without this it kept the
        // forgotten ones until a poll brought windows, and with no other provider
        // reporting, that poll never came.
        WidgetBridge.publish(
            snapshot.services, at: snapshot.fetchedAt, mode: SettingsStore.shared.percentMode,
            polled: polledIDs
        )
        Task { await LastKnownStore.shared.forget(serviceID: serviceID) }
    }

    /// The pure half: the named service loses everything it was only showing because
    /// it was retained — the windows, the plan, the account, the costs. A live service
    /// keeps all of it; so does every other service in the snapshot. The state and its
    /// message stay, because the chip still has to say why the provider went quiet.
    nonisolated static func droppingRetained(serviceID: String, from snapshot: UsageSnapshot) -> UsageSnapshot {
        let services = snapshot.services.map { service -> ServiceSnapshot in
            guard service.id == serviceID, service.isRetained else { return service }
            return ServiceSnapshot(
                id: service.id,
                displayName: service.displayName,
                icon: service.icon,
                plan: nil,
                accountLabel: nil,
                buckets: [],
                extraUsage: nil,
                weekCost: nil,
                state: service.state,
                stateMessage: service.stateMessage,
                fetchedAt: service.fetchedAt,
                retryAfter: service.retryAfter,
                signedOutReason: service.signedOutReason
            )
        }
        return UsageSnapshot(
            services: services,
            fetchedAt: snapshot.fetchedAt,
            isStale: snapshot.isStale,
            lastError: snapshot.lastError
        )
    }

    func restartTimer() {
        startTimer()
    }
}
