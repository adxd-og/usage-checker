import Foundation
import Combine

/// Every agent session the app knows about, and what each one is doing right now.
///
/// Two feeds arrive here. Hook events (`apply`) are precise: Claude Code tells us a
/// prompt was submitted, a tool started, an approval is waiting. The passive scan
/// (`mergePassive`) is approximate and only fills in sessions no hook has spoken
/// for. Hook state always wins for a session id we have heard from.
@MainActor
final class AgentSessionStore: ObservableObject {
    static let shared = AgentSessionStore()

    /// Sorted for display: `needsYou` first, then `working`, `done`, `idle`
    /// (`AgentState.rank`), and inside a group the most recently active first.
    @Published private(set) var sessions: [AgentSession] = [] {
        didSet { roster.update(sessions) }
    }
    /// The same list seen from far enough away to stand still during a tool call.
    let roster = AgentRoster()
    /// When the last hook event of any kind arrived — Settings shows it as a
    /// liveness signal for the socket. Not published: it moves with every tool call, and each
    /// view that observes this store would redraw for it (UX pass 2026-12-23 § U1, O16).
    private(set) var lastEventAt: Date?

    /// When each row was last heard from, to the event. A row carries the time as of the last
    /// publish; the order, staleness, the history's `endedAt` and the owner of a shared terminal
    /// (`withExactTimes`) read this one.
    private var heardAt: [String: Date] = [:]

    /// How many sessions have left a record in the history since launch, counted before the list
    /// without them publishes: the Agents tab reads its log again for it.
    private(set) var endedCount = 0

    /// Fires when a session *enters* `needsYou` — once per episode, so a
    /// `PermissionRequest` immediately followed by its `Notification` fallback is one
    /// notification, not two.
    var onNeedsYou: ((AgentSession) -> Void)?
    /// Fires when a session *enters* `done`, same once-per-episode rule.
    var onDone: ((AgentSession) -> Void)?
    /// Fires when a turn stopped on an API error that is no usage limit, once per turn.
    var onStopped: ((AgentSession) -> Void)?

    var needsYouCount: Int { sessions.reduce(0) { $0 + ($1.state == .needsYou ? 1 : 0) } }
    var workingCount: Int { sessions.reduce(0) { $0 + ($1.state == .working ? 1 : 0) } }

    /// A hook-tracked session with no event for this long and no live host process is
    /// assumed dead (`pruneStale`).
    static let staleAfter: TimeInterval = 2 * 3600

    /// A *ghost*: quiet this long and its terminal tab is gone. Closing a tab inside a
    /// still-running terminal leaves the host app alive, so `staleAfter` above never
    /// fires for it and the row used to sit in the popover until the app quit. Five
    /// minutes is long enough that a tab someone is reading is never mistaken for one
    /// they closed.
    static let ghostAfter: TimeInterval = 5 * 60

    private let history: AgentHistoryStore

    /// Sessions a `SessionEnd` hook has closed, with when. The transcript stays
    /// inside the passive scan's window for a while after the CLI quits; without
    /// this the next poll would resurrect the row as "≈ Idle".
    private var endedIDs: [String: Date] = [:]
    /// `AgentSession.id` → request id of the permission Omelette is holding for it.
    /// Kept beside the rows because the broker registers a request *before* the
    /// event that creates the row is applied (see `AppState.bootstrap`).
    private var pendingPermissionIDs: [String: String] = [:]
    /// `AgentSession.id` → the name its own hooks gave (`AgentEvent.sessionTitle`). An event
    /// without one takes nothing away.
    private var hookNames: [String: String] = [:]
    /// `AgentSession.id` → what its CLI's log calls it, as of the last poll (`applyNames`). Kept
    /// beside the rows: the passive scan makes its rows anew and a session can start after the poll
    /// that read its name.
    private var logNames: [String: ChatName] = [:]
    /// When Claude's used-up limit is back, as of the last snapshot (`applyLimitReset`). Kept beside
    /// the rows: a turn can stop before the poll that reads the window full, and after it.
    private var limitResetsAt: Date?
    /// The names you gave your projects (`applyAliases`). Kept beside the rows: a session can start
    /// after the rename.
    private var aliases = ProjectAliases.none
    /// `AgentSession.id` → when the helper stamped the event that ended its last turn. Claude Code's
    /// rows only; the next prompt forgets it.
    private var turnEndedAt: [String: Date] = [:]
    /// And when it stamped the last prompt, the start of the turn that runs.
    private var turnStartedAt: [String: Date] = [:]
    /// Matches the passive scan's `recentWindow`: once the file has aged out of
    /// the scan there is nothing left to suppress.
    static let endedTombstoneTTL: TimeInterval = 30 * 60

    /// How long after a Codex row's last state change a rollout write has to land
    /// before the passive scan may call the session working again. Codex writes a
    /// turn's last lines a moment before it fires Stop, and the scan calls a file
    /// working for 30 seconds after its last write: without the margin, a poll in
    /// that half minute put a finished session back to working.
    static let scanUpgradeMargin: TimeInterval = 5

    /// Injectable history location — the tests point it at a temp file instead of
    /// `~/Library/Application Support/UsageTracker/agent-sessions.jsonl`.
    init(historyURL: URL = AgentPaths.historyURL) {
        self.history = AgentHistoryStore(fileURL: historyURL)
    }

    /// `"claude:<session_id>"` — a Claude session and a Codex thread could in
    /// principle carry the same uuid, so the source is part of the identity.
    /// One spelling for everyone: `AgentSession` builds its own `id` the same way,
    /// which is what makes a passive row and a hook row collide instead of doubling.
    static func identifier(source: AgentSource, sessionID: String) -> String {
        AgentSession.makeID(source: source, sessionID: sessionID)
    }

    func sessions(for source: AgentSource) -> [AgentSession] {
        sessions.filter { $0.source == source }
    }

    // MARK: - Pending permission (phase 4)

    /// Records which permission request is held for `sessionID` (nil = none). The
    /// broker is the only caller. Publishes only when the row actually changes.
    func setPendingPermission(id: String?, for sessionID: String) {
        if let id {
            pendingPermissionIDs[sessionID] = id
        } else {
            pendingPermissionIDs.removeValue(forKey: sessionID)
        }
        guard let index = sessions.firstIndex(where: { $0.id == sessionID }),
              sessions[index].pendingPermissionID != id else { return }
        sessions[index].pendingPermissionID = id
    }

    /// The user answered this session's request here: the wait is over now, not at the agent's next
    /// event, which for a long command comes when the command ends. The next event corrects the
    /// state as it always did. Two waits outlive the answer: an open question or plan, which is
    /// typed in the terminal, and the parent's own when a subagent asked. A subagent's events never
    /// reach a row, so a wait that began before it asked (`subagentAskedAt`) is not about it.
    func requestAnswered(for sessionID: String, subagentAskedAt: Date? = nil, now: Date = Date()) {
        pendingPermissionIDs.removeValue(forKey: sessionID)
        guard let existing = sessions.first(where: { $0.id == sessionID }) else { return }
        var session = existing
        session.pendingPermissionID = nil
        let isItsWait = subagentAskedAt.map { session.stateSince >= $0 } ?? true
        if session.state == .needsYou, session.attention == nil, session.turnEnd == nil, isItsWait {
            transition(&session, to: .working, now: now)
        }
        guard Self.showsAChange(from: existing, to: session) else { return }
        publish(sessions.filter { $0.id != sessionID } + [session])
    }

    // MARK: - Hook events

    func apply(_ event: AgentEvent, now: Date = Date()) {
        // Subagents are a session's internals, not sessions of their own: a Task tool
        // running five agents must not put five rows in the popover.
        guard !event.isSubagent else { return }
        // Timestamps come from our own clock rather than `event.receivedAt`: the list
        // is sorted by them, and a message that waited in the socket queue must not
        // sort ahead of one that arrived after it.
        lastEventAt = now

        let id = Self.identifier(source: event.source, sessionID: event.sessionID)

        if case .sessionEnd = event.kind {
            endedIDs[id] = now
            pendingPermissionIDs.removeValue(forKey: id)
            guard let ended = sessions.first(where: { $0.id == id }) else { return }
            archive(ended, endedAt: now)
            publish(sessions.filter { $0.id != id })
            return
        }

        let existing = sessions.first(where: { $0.id == id })
        // An event we don't model, for a session we've never seen, tells us nothing
        // worth a row — all we would have is an id.
        if case .unknown = event.kind, existing == nil { return }
        // Hooks are async: the last tool call's event can arrive after the event that ended its
        // turn, and that one after the next prompt. The session was heard from, and that is all a
        // late event says.
        if existing != nil, TurnEndRules.isLate(event, startedAt: turnStartedAt[id], endedAt: turnEndedAt[id]) {
            heardAt[id] = now
            return
        }
        rememberTurn(event, of: id)

        var session = existing ?? makeSession(from: event, now: now)
        let previousState: AgentState? = existing?.state

        if let cwd = event.cwd, !cwd.isEmpty {
            session.cwd = cwd
            session.startFolder = session.startFolder ?? cwd
            session.folderName = ProjectName.display(path: cwd)
        }
        if let logSlug = event.logSlug { session.logSlug = logSlug }
        if event.host.pid != nil || event.host.bundleID != nil || event.host.tty != nil {
            session.host = event.host
        }
        if let title = event.sessionTitle { hookNames[id] = title }
        session = aliased(named(session))
        // Hooks are async: a prompt can overtake its own start, so the start may find a row that
        // an earlier event of the same session made.
        if event.vouchesForTurns(afterAFinishedTurn: session.hasFinishedATurn) {
            session.startWasSeen = true
        }
        // A hook has spoken for this id, so whatever the passive scan guessed is
        // superseded from here on: its approximate row, and a working it lifted.
        session.isApproximate = false
        session.workingFromScan = false
        session.stateBeforeScan = nil
        session.lastEventAt = now

        switch event.kind {
        case .sessionStart:
            // What the session waited for can be over with the process it waited in.
            let endsTheWait = session.turnEnd.map {
                TurnEndRules.startEnds($0.reason, source: event.startSource)
            } ?? false
            if endsTheWait { Self.setTurnEnd(nil, on: &session, now: now) }
            // A prompt can overtake its own start, and a compaction sends one in the middle of a
            // turn: the agent works on.
            if endsTheWait || !Self.aHookSaidWorking(existing) { transition(&session, to: .idle, now: now) }
        case .promptSubmitted:
            session.turns += 1
            session.activity = nil
            session.activityDetail = nil
            session.attention = nil
            Self.setTurnEnd(nil, on: &session, now: now)
            transition(&session, to: .working, now: now)
        case .toolStarted, .toolFinished:
            // The agent works, whatever ended the turn before.
            Self.setTurnEnd(nil, on: &session, now: now)
            // A held request owns the row the same way an open question does. Tool
            // calls arrive *during* a hold — Claude Code runs pre-approved ones, and
            // a parallel subagent shares the session id — and rewriting the row would
            // leave Allow and Deny sitting under somebody else's text.
            if pendingPermissionIDs[id] != nil { break }
            if event.kind == .toolFinished, Self.clearsAttention(event.toolName) {
                // The answer has been typed. The row stops asking and goes quiet
                // until the next tool starts.
                session.attention = nil
                session.activity = nil
                session.activityDetail = nil
                transition(&session, to: .working, now: now)
            } else if event.kind == .toolStarted, let attention = event.attention {
                session.attention = attention
                Self.applyActivity(event, to: &session)
                transition(&session, to: .needsYou, now: now)
            } else if session.attention == nil {
                Self.applyActivity(event, to: &session)
                transition(&session, to: .working, now: now)
            }
            // A session waiting on a question keeps showing the question: anything
            // else the agent runs meanwhile is its own business, not the answer.
        case .permissionRequested, .notificationPermission:
            Self.setTurnEnd(nil, on: &session, now: now)
            Self.applyActivity(event, to: &session)
            transition(&session, to: .needsYou, now: now)
        case .notificationIdle:
            // "Waiting for your input" fires 60 seconds into an open question. It is
            // the same wait said again, so a session that is asking something stays
            // in `needsYou` — going idle would withdraw the banner and hide the row
            // while the terminal still has the prompt up. A reason is not over either: the row goes
            // on to say why it is idle, or waits for an Enter nobody has pressed. A wait for
            // background agents is: Claude Code's documentation says that since 2.1.288 it sends the
            // notice only while none of them runs, which nobody has seen live yet. An older one may
            // send it while they still run, and the row then stops saying that it waits for them.
            if session.turnEnd?.reason == .background { Self.setTurnEnd(nil, on: &session, now: now) }
            if session.attention == nil, session.turnEnd == nil {
                transition(&session, to: .idle, now: now)
            }
        case .stop, .codexTurnComplete:
            session.hasFinishedATurn = true
            session.attention = nil
            if TurnEndRules.holdsFinished(tasks: event.backgroundTasks) {
                // Claude Code goes on when they end: "finished" is for the Stop after that.
                let agents = TurnEndRules.backgroundAgents(in: event.backgroundTasks)
                transition(&session, to: .working, now: now)
                Self.setTurnEnd(AgentTurnEnd(reason: .background, agents: agents), on: &session, now: now)
            } else {
                Self.setTurnEnd(nil, on: &session, now: now)
                transition(&session, to: .done, now: now)
            }
        case .turnFailed:
            // Over as surely as after a Stop, for the count of turns too.
            session.hasFinishedATurn = true
            session.attention = nil
            transition(&session, to: .idle, now: now)
            Self.setTurnEnd(TurnEndRules.failed(error: event.turnError), on: &session, now: now)
            // An hour that has passed is the last limit's: the poll that says so is still to come.
            if let limitResetsAt, limitResetsAt > now { session = dated(session) }
        case .limitResumed:
            Self.setTurnEnd(nil, on: &session, now: now)
            transition(&session, to: .working, now: now)
        case .limitBack:
            // The Mac slept through the reset: Claude Code goes on after an Enter in its terminal.
            transition(&session, to: .needsYou, now: now)
            Self.setTurnEnd(AgentTurnEnd(reason: .limitBack), on: &session, now: now)
        case .interrupted, .turnCut:
            session.hasFinishedATurn = true
            session.attention = nil
            transition(&session, to: .idle, now: now)
            // Only the user's own interrupt is worth a word.
            let end = event.kind == .interrupted ? AgentTurnEnd(reason: .interrupted) : nil
            Self.setTurnEnd(end, on: &session, now: now)
        case .unknown:
            break // lastEventAt is already refreshed; the state is left alone.
        case .sessionEnd:
            break // handled above — the row is gone, attention with it
        }

        if session.state == .needsYou, previousState != .needsYou {
            session.needsYouCount += 1
        }
        // The broker is the only authority on a held permission: it clears the id when
        // the hold ends, whatever the terminal did. Tool events can arrive *during* a
        // hold (Claude Code runs pre-approved calls alongside the one that is waiting),
        // and the buttons must not vanish while the banner is still up. Only
        // `sessionEnd` (above) forgets the id on its own.
        session.pendingPermissionID = pendingPermissionIDs[id]
        heardAt[id] = now
        // Most events of a working agent say again what the row already shows. A `SessionStart`
        // always goes out: the CPU figures compare its time with the age of the tty's processes
        // (`AgentResourceRules.isOwnTree`).
        guard event.kind == .sessionStart || Self.showsAChange(from: existing, to: session) else { return }
        publish(sessions.filter { $0.id != id } + [session])

        if session.state != previousState {
            switch session.state {
            case .needsYou: onNeedsYou?(session)
            case .done: onDone?(session)
            case .working, .idle: break
            }
        }
        if event.kind == .turnFailed, session.turnEnd?.reason == .error, existing?.turnEnd != session.turnEnd {
            onStopped?(session)
        }
    }

    // MARK: - Passive scan

    /// Folds one `PassiveSessionScanner` result into the list.
    ///
    /// Precedence: a session id a hook has spoken for is never rewritten by a file
    /// mtime — the hook knows whether the agent is waiting for you, the file only
    /// knows that bytes were appended. The single exception is Codex, which has no
    /// "turn started" hook at all: a rollout written more than `scanUpgradeMargin`
    /// after the row's last state change is the only evidence its agent is running
    /// again, so it may lift a Codex session out of `done`/`idle` into `working`. A
    /// write from before that is the turn that just ended. The lift is a guess
    /// (`workingFromScan`, with the state it replaced in `stateBeforeScan`): a later
    /// scan that finds the file quiet restores that state, and any hook event makes
    /// the row the hook's again.
    ///
    /// Passive-only sessions mirror the scan exactly: added when they appear, updated
    /// while they are in it, dropped when they fall out of the 30-minute window.
    func mergePassive(_ scanned: [AgentSession], now: Date = Date()) {
        let scannedByID = Dictionary(scanned.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var merged: [AgentSession] = []
        merged.reserveCapacity(max(sessions.count, scanned.count))

        for existing in sessions.map(heard) {
            guard existing.isApproximate else {
                let reading = scannedByID[existing.id]
                let settled = settledIfTheScanWentQuiet(existing, reading, now: now)
                merged.append(started(upgradedIfCodexIsWorking(settled, reading, now: now), as: reading))
                continue
            }
            guard var fresh = scannedByID[existing.id] else { continue } // gone from the scan
            fresh.startedAt = min(existing.startedAt, fresh.startedAt)
            if fresh.state == existing.state {
                fresh.stateSince = existing.stateSince
            }
            merged.append(fresh)
        }

        endedIDs = endedIDs.filter { now.timeIntervalSince($0.value) < Self.endedTombstoneTTL }
        let known = Set(sessions.map(\.id))
        for fresh in scanned where !known.contains(fresh.id) && endedIDs[fresh.id] == nil {
            merged.append(fresh)
        }
        merged = merged.map { aliased(named($0)) }

        for row in merged { heardAt[row.id] = row.lastEventAt }
        // The poll runs every few seconds and almost always finds the same files, a few bytes
        // longer: publishing that would redraw every observer for nothing.
        guard Self.showsAChange(from: sessions, to: merged) else { return }
        publish(merged)
    }

    // MARK: - Names

    /// What the logs called each chat when this poll read them, by `AgentSession.id`. The rows go
    /// out only when one of them has another name now. A name is no news of the session: nothing is
    /// notified and no time moves (spec 2026-12-23 features 4.5 § F4).
    func applyNames(_ names: [String: ChatName]) {
        logNames = names
        let live = Set(sessions.map(\.id))
        hookNames = hookNames.filter { live.contains($0.key) }
        let rows = sessions.map(named)
        guard Self.showsAChange(from: sessions, to: rows) else { return }
        publish(rows)
    }

    private func named(_ row: AgentSession) -> AgentSession {
        var row = row
        row.name = AgentNameRules.name(hook: hookNames[row.id], log: logNames[row.id])
        return row
    }

    /// What the snapshot says about the limit a turn stopped on. Like a name, it is no news of the
    /// session: nothing is notified and no time moves. A snapshot with no full window takes nothing
    /// back: the row goes on to say since when the limit is back (`TurnEndCopy`).
    func applyLimitReset(_ resetsAt: Date?) {
        limitResetsAt = resetsAt
        let rows = sessions.map(dated)
        guard Self.showsAChange(from: sessions, to: rows) else { return }
        publish(rows)
    }

    private func dated(_ row: AgentSession) -> AgentSession {
        guard row.turnEnd?.reason == .limit, let limitResetsAt else { return row }
        var row = row
        row.turnEnd?.resetsAt = limitResetsAt
        return row
    }

    /// The names you gave your projects, as they are now. Like a chat's name, one is no news of the
    /// session: nothing is notified and no time moves (spec 2026-12-23 features 4.5 § F8).
    func applyAliases(_ aliases: ProjectAliases) {
        self.aliases = aliases
        let rows = sessions.map(aliased)
        guard Self.showsAChange(from: sessions, to: rows) else { return }
        publish(rows)
    }

    private func aliased(_ row: AgentSession) -> AgentSession {
        var row = row
        row.alias = aliases.project(source: row.source, logSlug: row.logSlug, startFolder: row.startFolder)
        return row
    }

    /// Drops sessions that have gone quiet for `staleAfter` and whose host process is
    /// no longer running, and sessions quiet for `ghostAfter` whose tty nothing holds
    /// any more. A session whose tab is still open is kept however quiet it is — the
    /// user can see it and would not expect it to vanish.
    func pruneStale(
        now: Date = Date(),
        ttyAlive: (String) -> Bool = AgentSessionStore.systemTTYAlive
    ) {
        var kept: [AgentSession] = []
        var dropped: [AgentSession] = []
        for session in sessions.map(heard) {
            if Self.isStale(session, now: now, ttyAlive: ttyAlive) {
                dropped.append(session)
            } else {
                kept.append(session)
            }
        }
        guard !dropped.isEmpty else { return }
        for session in dropped {
            archive(session, endedAt: session.lastEventAt)
        }
        publish(kept)
    }

    /// Where a hook's row began, by the head of its log: Brioche can have met the chat halfway, after
    /// a relaunch. The log a hook named stands.
    private func started(_ session: AgentSession, as scanned: AgentSession?) -> AgentSession {
        guard let scanned else { return session }
        var session = session
        session.startFolder = scanned.startFolder ?? session.startFolder
        session.logSlug = session.logSlug ?? scanned.logSlug
        return session
    }

    /// Codex only: a scan that saw the rollout written after the row last changed
    /// state lifts a `done`/`idle` row to `working`. The write has to come more than
    /// `scanUpgradeMargin` after `stateSince`; an earlier one is the turn that just
    /// ended, not a new one.
    private func upgradedIfCodexIsWorking(
        _ session: AgentSession, _ scanned: AgentSession?, now: Date
    ) -> AgentSession {
        guard session.source == .codex,
              let scanned, scanned.state == .working,
              session.state == .done || session.state == .idle,
              scanned.lastEventAt > session.stateSince.addingTimeInterval(Self.scanUpgradeMargin)
        else { return session }
        var upgraded = session
        upgraded.state = .working
        upgraded.stateSince = now
        upgraded.lastEventAt = max(session.lastEventAt, scanned.lastEventAt)
        upgraded.workingFromScan = true
        upgraded.stateBeforeScan = session.state
        return upgraded
    }

    /// Takes back a `working` the scan itself guessed (`workingFromScan`) once the
    /// scan finds the rollout quiet — idle, or gone from the 30-minute window. The row
    /// returns to the state the lift replaced (`stateBeforeScan`), counted from the
    /// file's last write when the scan still has it and from now when it does not.
    /// No callback fires: it is the same `done` or `idle` the user was already told
    /// about. A `working` a hook reported is never touched.
    private func settledIfTheScanWentQuiet(
        _ session: AgentSession, _ scanned: AgentSession?, now: Date
    ) -> AgentSession {
        guard session.workingFromScan, session.state == .working, scanned?.state != .working
        else { return session }
        var settled = session
        settled.state = session.stateBeforeScan ?? .idle
        settled.stateSince = scanned?.stateSince ?? now
        settled.workingFromScan = false
        settled.stateBeforeScan = nil
        return settled
    }

    /// Stale two ways: quiet for `staleAfter` with a dead (or unknown) host process,
    /// **or** quiet for `ghostAfter` with a tty no process is attached to any more.
    /// `ttyAlive` is injected so the rule is testable without a terminal.
    static func isStale(_ session: AgentSession, now: Date, ttyAlive: (String) -> Bool) -> Bool {
        let quiet = now.timeIntervalSince(session.lastEventAt)
        if quiet >= staleAfter {
            guard let pid = session.host.pid else { return true }
            if !isProcessAlive(pid) { return true }
        }
        guard quiet >= ghostAfter, let tty = session.host.tty, !tty.isEmpty else { return false }
        return !ttyAlive(tty)
    }

    /// `kill(pid, 0)` sends no signal and only reports whether the process exists.
    /// `EPERM` means it exists but belongs to someone else — still alive.
    private static func isProcessAlive(_ pid: Int32) -> Bool {
        guard pid > 0 else { return false }
        if kill(pid, 0) == 0 { return true }
        return errno == EPERM
    }

    /// Whether any process on this machine still has `path` as its controlling
    /// terminal. The kernel's own answer, asked directly: `ps` would mean spawning a
    /// process on every poll, and a tab that closed is exactly the case where the
    /// terminal app is still there to be asked about.
    ///
    /// Two traps live in here. `proc_listallpids` returns a **pid count**, not a byte
    /// count (unlike `proc_listpids`, it divides by `sizeof(int)` itself) — treating it
    /// as bytes silently reads only a quarter of the process table. And
    /// `proc_pidinfo(PROC_PIDTBSDINFO)` refuses processes belonging to other users, so
    /// a short read is skipped rather than counted as a mismatch; the tty we care about
    /// is the current user's, and its shell is the current user's too.
    ///
    /// Fails *open*: if the process table cannot be read at all, the answer is "alive",
    /// which keeps a readable row on screen instead of deleting it on a bad guess.
    nonisolated static func systemTTYAlive(_ path: String) -> Bool {
        var node = stat()
        // The device node itself is gone: no process can be attached to it.
        guard stat(path, &node) == 0 else { return false }
        let device = UInt32(bitPattern: node.st_rdev)

        let capacity = proc_listallpids(nil, 0)
        guard capacity > 0 else { return true }
        var pids = [pid_t](repeating: 0, count: Int(capacity) + 64)
        let found = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.size))
        guard found > 0 else { return true }
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        for index in 0..<min(Int(found), pids.count) where pids[index] > 0 {
            var info = proc_bsdinfo()
            guard proc_pidinfo(pids[index], PROC_PIDTBSDINFO, 0, &info, size) == size else { continue }
            if info.e_tdev == device { return true }
        }
        return false
    }

    // MARK: - Private

    private func makeSession(from event: AgentEvent, now: Date) -> AgentSession {
        AgentSession(
            sessionID: event.sessionID,
            source: event.source,
            projectName: Self.projectName(for: event.cwd),
            cwd: event.cwd,
            state: .idle,
            activity: nil,
            stateSince: now,
            lastEventAt: now,
            startedAt: now,
            host: event.host,
            isApproximate: false,
            turns: 0,
            needsYouCount: 0
        )
    }

    static func projectName(for cwd: String?) -> String {
        guard let cwd, !cwd.isEmpty else { return "Unknown project" }
        return ProjectName.display(path: cwd)
    }

    /// `stateSince` is what the UI counts up from ("working 4m"), so it moves only on
    /// a real change: five tool events in a row are one stretch of working.
    private func transition(_ session: inout AgentSession, to state: AgentState, now: Date) {
        guard session.state != state else { return }
        session.state = state
        session.stateSince = now
    }

    private func rememberTurn(_ event: AgentEvent, of id: String) {
        guard event.source == .claude else { return }
        switch event.kind {
        case .promptSubmitted:
            turnStartedAt[id] = event.receivedAt
            turnEndedAt.removeValue(forKey: id)
        case .stop, .turnFailed, .interrupted, .turnCut: turnEndedAt[id] = event.receivedAt
        default: break
        }
    }

    /// The reason beside the state. The time on the row counts from what the row says, so it starts
    /// over when another reason comes or one goes; another count of agents or another reset time is
    /// the same reason.
    private static func setTurnEnd(_ end: AgentTurnEnd?, on session: inout AgentSession, now: Date) {
        if session.turnEnd?.reason != end?.reason { session.stateSince = now }
        session.turnEnd = end
    }

    /// Whether a hook, not the passive scan, put this row in `working`. Asked of the row as it was
    /// before the event: `apply` has already made the new one the hook's.
    private static func aHookSaidWorking(_ row: AgentSession?) -> Bool {
        guard let row else { return false }
        return row.state == .working && !row.isApproximate && !row.workingFromScan
    }

    /// `PostToolUse` for the two tools that *are* a question: `AskUserQuestion` and
    /// `ExitPlanMode` fire it once the user has answered in the terminal.
    private static func clearsAttention(_ toolName: String?) -> Bool {
        toolName == "AskUserQuestion" || toolName == "ExitPlanMode"
    }

    /// `activity` and `activityDetail` move as a pair, or not at all: a headline from
    /// one tool over the detail of another would expand into a lie. `PostToolUse`
    /// usually carries no summary, and then the one from `PreToolUse` stays up. A call that was cut
    /// and shows nothing takes the place of the one before it, with no headline and the notice for
    /// its detail (`AgentSession.shownActivity`), until the next call that arrives whole. Not at a
    /// call's end: a short call is cut there too, for what it gave back.
    private static func applyActivity(_ event: AgentEvent, to session: inout AgentSession) {
        if event.toolSummary == nil {
            let isCutCall = event.toolDetail != nil
            if isCutCall, event.kind == .toolFinished { return }
            let endsACutCall = event.toolName != nil && session.activity == nil
            guard isCutCall || endsACutCall else { return }
        }
        session.activity = event.toolSummary
        session.activityDetail = event.toolDetail
    }

    /// One assignment for one change, so every observer redraws once. The rows leave sorted, each
    /// with the exact time it was last heard from, the quiet ones included.
    private func publish(_ rows: [AgentSession]) {
        let ids = Set(rows.map(\.id))
        heardAt = heardAt.filter { ids.contains($0.key) }
        turnEndedAt = turnEndedAt.filter { ids.contains($0.key) }
        turnStartedAt = turnStartedAt.filter { ids.contains($0.key) }
        sessions = rows.map(heard).sorted(by: Self.displayOrder)
    }

    /// `rows` with the exact time each was last heard from, for a reader that compares them:
    /// `AgentResourceMonitor` decides by it whose a shared terminal is.
    func withExactTimes(_ rows: [AgentSession]) -> [AgentSession] { rows.map(heard) }

    private func heard(_ row: AgentSession) -> AgentSession {
        guard let at = heardAt[row.id] else { return row }
        var row = row
        row.lastEventAt = at
        return row
    }

    /// Whether anything but the time of the last event differs. Wider than what the row draws:
    /// the pet, the ears, `status.json` and the CPU monitor read the other fields through the
    /// same publisher.
    static func showsAChange(from old: AgentSession?, to new: AgentSession) -> Bool {
        guard var old else { return true }
        old.lastEventAt = new.lastEventAt
        return old != new
    }

    static func showsAChange(from old: [AgentSession], to new: [AgentSession]) -> Bool {
        guard old.count == new.count else { return true }
        let before = Dictionary(old.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return new.contains { showsAChange(from: before[$0.id], to: $0) }
    }

    /// State group first, then most recent activity, then id so the order is stable
    /// when two sessions share a timestamp (they do: one poll merges many at once).
    private static func displayOrder(_ a: AgentSession, _ b: AgentSession) -> Bool {
        if a.state.rank != b.state.rank { return a.state.rank < b.state.rank }
        if a.lastEventAt != b.lastEventAt { return a.lastEventAt > b.lastEventAt }
        return a.id < b.id
    }

    /// A session leaves the list into the history log. Approximate (passive) sessions
    /// are dropped without a record: their `turns` is 0 and their `startedAt` is only
    /// when we first noticed the file, so writing them would put numbers in the
    /// phase-3 history that never happened.
    private func archive(_ session: AgentSession, endedAt: Date) {
        guard !session.isApproximate else { return }
        endedCount += 1
        let record = AgentSessionRecord(
            id: session.id,
            source: session.source,
            // The folder's name, not yours for it.
            project: session.folderName,
            startedAt: session.startedAt,
            endedAt: endedAt,
            turns: session.turns,
            needsYouCount: session.needsYouCount
        )
        do {
            try history.append(record)
        } catch {
            NSLog("[UT] agent history append failed: %@", String(describing: error))
        }
    }
}
