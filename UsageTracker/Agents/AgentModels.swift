import Foundation

enum AgentSource: String, Codable, Sendable {
    case claude, codex
}

enum AgentState: String, Codable, Sendable, CaseIterable {
    case needsYou, working, done, idle

    /// Sort/grouping order: needsYou < working < done < idle
    var rank: Int {
        switch self {
        case .needsYou: return 0
        case .working: return 1
        case .done: return 2
        case .idle: return 3
        }
    }
}

/// The terminal / IDE process a session runs under, as reported by the helper.
struct AgentHostInfo: Codable, Equatable, Sendable {
    var pid: Int32?
    var bundleID: String?
    var tty: String?
    /// cmux only. cmux addresses its tabs by a workspace id and a surface id over its
    /// own socket — it exposes no tty and no per-tab pid, so these three are the whole
    /// address. Absent for every other terminal, and defaulted so the memberwise
    /// initialiser every other call site uses keeps working.
    var cmuxWorkspace: String? = nil
    var cmuxSurface: String? = nil
    var cmuxSocket: String? = nil
    /// tmux only. Under tmux the parent walk ends at the server — a daemon under
    /// launchd — so `pid` and `bundleID` are nil and `tty` is the *pane's* tty, which
    /// belongs to the shell inside tmux and matches no tab in any terminal. These
    /// three are the way back: the server's socket, the pane, and the tmux binary that
    /// runs the server (Homebrew's path is not on a GUI app's `PATH`). The binary is the
    /// helper's report, and a click runs it only once `SessionActivator.isTmuxBinary` has
    /// accepted it: an absolute path to an executable file named `tmux`; otherwise the
    /// usual install paths are tried (spec 2026-11-10 hook input hardening § Design ›
    /// Tmux address). Defaulted, so every existing call site of the memberwise
    /// initialiser keeps working.
    var tmuxSocket: String? = nil
    var tmuxPane: String? = nil
    var tmuxBinary: String? = nil

    static let none = AgentHostInfo(pid: nil, bundleID: nil, tty: nil)

    /// Wire spelling (`host` object of the helper envelope).
    enum CodingKeys: String, CodingKey {
        case pid
        case bundleID = "bundle_id"
        case tty
        case cmuxWorkspace = "cmux_workspace"
        case cmuxSurface = "cmux_surface"
        case cmuxSocket = "cmux_socket"
        case tmuxSocket = "tmux_socket"
        case tmuxPane = "tmux_pane"
        case tmuxBinary = "tmux_bin"
    }
}

/// What the app reacts to. Decoded from the wire message; `kind` is derived from
/// `payload.hook_event_name` (+ `notification_type`) for Claude and from `payload.type`
/// for Codex.
struct AgentEvent: Equatable, Sendable {
    enum Kind: Equatable, Sendable {
        case sessionStart, promptSubmitted, toolStarted, toolFinished
        case permissionRequested, notificationPermission, notificationIdle
        case stop, sessionEnd
        case codexTurnComplete
        /// The turn stopped on an API error (`StopFailure`), or the user interrupted it.
        case turnFailed, interrupted
        /// Something else stopped it: Claude in another session, a hook or a permission check, or a
        /// rewind (`TurnEndRules.isUsersInterrupt`).
        case turnCut
        /// Claude Code went on after a usage limit had reset; or the limit reset while the Mac slept
        /// and it waits for Enter.
        case limitResumed, limitBack
        case unknown(String)
    }

    let source: AgentSource
    let kind: Kind
    let sessionID: String            // Claude session_id / Codex thread-id
    let cwd: String?
    let toolName: String?
    let toolSummary: String?         // ToolSummary.headline
    /// The full text behind the headline (`ToolSummary.detail`): the command, the
    /// path, the plan. nil when the headline says it all.
    let toolDetail: String?
    /// Set when the tool call *is* the thing the user has to answer — a question or
    /// a plan. Neither can be answered from Omelette.
    let attention: AgentAttention?
    /// `toolSummary` is the agent's own description of the call
    /// (`ToolSummary.headlineIsDescription`).
    let toolSummaryIsDescription: Bool
    /// How the call runs (`ToolSummary.runMarks`).
    let toolRunMarks: AgentRunMarks
    let isSubagent: Bool             // payload has agent_id
    let host: AgentHostInfo
    let receivedAt: Date
    /// Wire v2: the helper's one-shot id for a `PermissionRequest` it is waiting on.
    /// nil for every other event and for a v1 helper.
    let requestID: String?
    /// How a `SessionStart` says its session began: `startup`, `clear`, `resume`, `compact` or
    /// `fork`, the agent's own word (`source` in Claude's payload and in Codex's). nil for every
    /// other event, and for a start that does not say.
    let startSource: String?
    /// The name the user gave the session (`session_title`), cleaned and cut. Claude Code sends it
    /// with `SessionStart` and `UserPromptSubmit`, and only when there is one; nil for every other
    /// event and for Codex.
    let sessionTitle: String?
    /// What a failed turn stopped on (`TurnEndRules.errorKind`); nil for every other event.
    let turnError: String?
    /// How many tasks of each type still run in the background at a `Stop`
    /// (`TurnEndRules.taskCounts`); empty for every other event and for Codex.
    let backgroundTasks: [String: Int]
    /// The folder the chat's log lies in, Claude Code's key for the project the chat was started in
    /// (`AgentEventDecoder.logSlug`); nil for Codex and for an event shortened on its way.
    let logSlug: String?

    init(
        source: AgentSource,
        kind: Kind,
        sessionID: String,
        cwd: String?,
        toolName: String?,
        toolSummary: String?,
        toolDetail: String? = nil,
        attention: AgentAttention? = nil,
        toolSummaryIsDescription: Bool = false,
        toolRunMarks: AgentRunMarks = AgentRunMarks(),
        isSubagent: Bool,
        host: AgentHostInfo,
        receivedAt: Date,
        requestID: String? = nil,
        startSource: String? = nil,
        sessionTitle: String? = nil,
        turnError: String? = nil,
        backgroundTasks: [String: Int] = [:],
        logSlug: String? = nil
    ) {
        self.source = source
        self.kind = kind
        self.sessionID = sessionID
        self.cwd = cwd
        self.toolName = toolName
        self.toolSummary = toolSummary
        self.toolDetail = toolDetail
        self.attention = attention
        self.toolSummaryIsDescription = toolSummaryIsDescription
        self.toolRunMarks = toolRunMarks
        self.isSubagent = isSubagent
        self.host = host
        self.receivedAt = receivedAt
        self.requestID = requestID
        self.startSource = startSource
        self.sessionTitle = sessionTitle
        self.turnError = turnError
        self.backgroundTasks = backgroundTasks
        self.logSlug = logSlug
    }

    /// Whether this start lets the "finished" banner print the turns counted on its row. `startup`
    /// and `clear` begin a session: the row then holds every turn there was, also when a prompt
    /// overtook them, but not once a turn has finished before them, for then the app met the
    /// session halfway. After `resume`, `compact` or `fork` earlier turns exist, and a word not
    /// known here may mean the same. A CLI that does not say keeps its count.
    func vouchesForTurns(afterAFinishedTurn finished: Bool) -> Bool {
        guard kind == .sessionStart else { return false }
        switch startSource {
        case nil: return true
        case "startup", "clear": return !finished
        default: return false
        }
    }
}

/// What ended a Claude Code session's last turn, or what the session still waits for. It stands
/// beside the state; `TurnEndCopy` has the words.
struct AgentTurnEnd: Equatable, Sendable {
    let reason: TurnEndReason
    /// For `.error`: the kind Claude Code named (`TurnEndRules.errorKind`).
    var error: String? = nil
    /// For `.background`: how many agents still run.
    var agents: Int = 0
    /// For `.limit`: when it is back, where Claude's windows say (`LimitBackRules`).
    var resetsAt: Date? = nil
}

struct AgentSession: Identifiable, Equatable, Sendable {
    let id: String                   // "\(source.rawValue):\(sessionID)"
    let sessionID: String
    let source: AgentSource
    /// The own name of the folder the agent is in (`ProjectName.display` of `cwd`): what the log of
    /// finished sessions keeps.
    var folderName: String
    var cwd: String?
    /// The folder the chat was started in, as far as Brioche knows: the first one the session
    /// reported, or the first in its log. `cwd` moves with the agent; this does not.
    var startFolder: String?
    /// The folder the chat's log lies in: Claude Code's key for its project, the one History files
    /// the chat under. nil for Codex and until a hook or the scan has named the log.
    var logSlug: String? = nil
    var state: AgentState
    var activity: String?            // last tool summary headline
    /// The full text behind `activity`, for the row's expanded block. Moves with
    /// `activity` as a pair — a headline from one tool over the detail of another
    /// would expand into a lie. Without an `activity` only for a call that was cut and shows
    /// nothing: then it is the notice.
    var activityDetail: String?
    /// What a row and a banner say the session is about: `activity`, or, while it waits for you on a
    /// call that was cut and shows nothing (`AgentToolSummary.make`), the notice that says so.
    var shownActivity: String? {
        guard activity == nil, state == .needsYou, activityDetail == AgentToolSummary.truncationNotice else {
            return activity
        }
        return activityDetail
    }
    /// The session is waiting on a question or a plan, which is a `needsYou` with no
    /// Allow / Deny: the answer has to be typed in the terminal.
    var attention: AgentAttention?
    var stateSince: Date
    var lastEventAt: Date
    var startedAt: Date
    var host: AgentHostInfo
    var isApproximate: Bool          // true for passive-scan sessions
    var turns: Int
    var needsYouCount: Int
    /// The `request_id` of a permission request Omelette is holding for this session
    /// (Allow / Deny buttons in the popover). Owned by `PermissionBroker`, written only
    /// through `AgentSessionStore.setPendingPermission(id:for:)`.
    var pendingPermissionID: String?
    /// Set when the passive scan, not a hook, put this row in `working`: a Codex
    /// rollout written after the session's last state change
    /// (`AgentSessionStore.mergePassive`). A guess, so a later scan that finds the file
    /// quiet takes it back, and any hook event clears it.
    var workingFromScan: Bool = false
    /// The state that lift replaced (`done` or `idle`), which the undo restores. nil
    /// whenever `workingFromScan` is false. Neither field is an `init` parameter:
    /// every row starts as the hook's or the scan's own, never as a lifted one.
    var stateBeforeScan: AgentState? = nil
    /// The "finished" banner may print `turns`: the app saw this session begin, or its CLI does not
    /// say how it began (`AgentEvent.vouchesForTurns`). False for a session met halfway: after a
    /// relaunch, resumed, or read from its log. Only the store sets it; not an `init` parameter
    /// either.
    var startWasSeen: Bool = false
    /// A turn of this row has finished. A start that comes after it cannot vouch for the turns
    /// before. Only the store sets it.
    var hasFinishedATurn: Bool = false
    /// The chat's name, shown after the project (`AgentNameRules.name`). nil when nobody has
    /// named it. Never in a banner, which macOS shows on a locked screen. Only the store sets it.
    var name: String? = nil
    /// The name you gave the project this chat was started in (`ProjectAliases.project`), nil when
    /// you gave none. Only the store sets it; not an `init` parameter either.
    var alias: ProjectAlias? = nil
    /// What the project is called wherever this session is shown or published.
    var projectName: String { alias?.name ?? folderName }
    /// Why the session is in this state when its last turn did not end in the usual way. nil for
    /// Codex. Only the store sets it.
    var turnEnd: AgentTurnEnd? = nil

    static func makeID(source: AgentSource, sessionID: String) -> String {
        "\(source.rawValue):\(sessionID)"
    }

    init(
        sessionID: String,
        source: AgentSource,
        projectName: String,
        cwd: String?,
        state: AgentState,
        activity: String? = nil,
        activityDetail: String? = nil,
        attention: AgentAttention? = nil,
        stateSince: Date,
        lastEventAt: Date,
        startedAt: Date,
        host: AgentHostInfo = .none,
        isApproximate: Bool = false,
        turns: Int = 0,
        needsYouCount: Int = 0,
        pendingPermissionID: String? = nil
    ) {
        self.id = Self.makeID(source: source, sessionID: sessionID)
        self.sessionID = sessionID
        self.source = source
        self.folderName = projectName
        self.cwd = cwd
        self.startFolder = cwd?.isEmpty == false ? cwd : nil
        self.state = state
        self.activity = activity
        self.activityDetail = activityDetail
        self.attention = attention
        self.stateSince = stateSince
        self.lastEventAt = lastEventAt
        self.startedAt = startedAt
        self.host = host
        self.isApproximate = isApproximate
        self.turns = turns
        self.needsYouCount = needsYouCount
        self.pendingPermissionID = pendingPermissionID
    }
}
