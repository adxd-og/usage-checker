import Foundation

/// What the banner with Allow and Deny says.
struct PermissionBanner: Equatable, Sendable {
    let title: String
    let subtitle: String
    let body: String
}

/// Which agent events may page the user, what the banner is filed under, and what
/// it says.
///
/// Pure and static for the same reason as `UsageNotifier.thresholdOutcome` and
/// `watchableBuckets`: the notification centre is out of reach in tests, and the
/// rules are the part worth testing. Nothing here touches disk, but the text comes
/// from a hook payload: `StatusFileWriter` writes the activity line to
/// `status.json`, and macOS keeps the banners it is handed.
enum AgentNotificationRules {
    /// One banner per session, filed under a stable name, so a second approval
    /// prompt for the same session replaces the first instead of stacking, and the
    /// app can withdraw it by name once the session stops waiting.
    static let needsYouPrefix = "agent-needsyou-"
    static let donePrefix = "agent-done-"
    static let stoppedPrefix = "agent-stopped-"
    /// A notification body is one line in Notification Centre. The system truncates
    /// past that anyway; our own ellipsis lands on a nicer boundary than theirs.
    static let maxBodyLength = 120
    /// A permission banner is filed under the *request*, not the session: the app
    /// answers one request id at most once, and a second request from the same
    /// session is a different question that must not quietly replace the first.
    static let permissionPrefix = "agent-permission-"
    /// A permission or attention banner puts the verb in its subtitle, so the body is
    /// free to carry the summary and the first line of the full text under it. Still
    /// nothing but what the summary rules extracted (design doc, security rule 6).
    static let maxPermissionBodyLength = 200

    /// "Needs you" is the alert the feature exists for, so it gets the one
    /// quiet-hours escape hatch in the app (`agentsNeedsYouBypassQuietHours`,
    /// default on): an agent that blocks at 23:30 blocks until morning otherwise.
    ///
    /// `permissionPending` is the phase-4 veto. When a request for that session is
    /// held, the `AGENT_PERMISSION` banner is already on screen asking the same
    /// question with Allow and Deny on it; a second banner that says the same thing
    /// and can do nothing about it is noise, and its withdrawal races the first.
    static func shouldNotifyNeedsYou(
        notifyEnabled: Bool,
        bypassQuietHours: Bool,
        isQuietHours: Bool,
        permissionPending: Bool
    ) -> Bool {
        guard notifyEnabled, !permissionPending else { return false }
        return !isQuietHours || bypassQuietHours
    }

    static func permissionIdentifier(requestID: String) -> String {
        permissionPrefix + requestID
    }

    /// The request id an identifier was built from, or nil when the banner is not a
    /// permission one. Kept apart from `sessionID(fromIdentifier:)` because the two
    /// answer different questions: this one says who to answer, that one where to jump.
    static func requestID(fromIdentifier identifier: String) -> String? {
        guard identifier.hasPrefix(permissionPrefix) else { return nil }
        let id = String(identifier.dropFirst(permissionPrefix.count))
        return id.isEmpty ? nil : id
    }

    /// "Usage tracker · Claude Code". The verb moved into the subtitle: a title that
    /// is a whole sentence pushes the project name out of the banner, and the project
    /// is the part that says *which* agent this is.
    static func permissionTitle(projectName: String, source: AgentSource) -> String {
        "\(AgentToolSummary.shownProject(projectName)) · \(AgentRowText.sourceName(source))"
    }

    /// The agent's name as a banner says it. `AgentRowText.sourceName` says the same
    /// words in the popover; a test pins the two together so they cannot drift.
    static func sourceName(for source: AgentSource) -> String {
        switch source {
        case .claude: return "Claude Code"
        case .codex: return "Codex"
        }
    }

    /// "Wants to run Bash", "Wants to use Notion". An MCP tool's name is a wire
    /// identifier — the server is the part a person recognises. A request that *is* a
    /// question or a plan says so instead: Allow there means "go ahead and ask me in
    /// the terminal", which naming the tool would not convey. The names are made legible, so
    /// none can hide or reorder the marks after it.
    static func permissionSubtitle(toolName: String?, attention: AgentAttention? = nil) -> String {
        switch attention {
        case .question:
            return "Wants to ask you a question"
        case .plan:
            return "Wants to show you a plan"
        case nil:
            break
        }
        let tool = AgentToolSummary.trimmedName(toolName)
        guard !tool.isEmpty else { return "Wants to run a tool" }
        if let parts = AgentToolSummary.mcpParts(tool) {
            return "Wants to use \(AgentToolSummary.legibleName(AgentToolSummary.mcpServerName(parts.server)))"
        }
        return "Wants to run \(AgentToolSummary.legibleName(tool))"
    }

    /// The banner's second line: the sentence, and what changes how the call runs.
    static func permissionSubtitle(
        toolName: String?, attention: AgentAttention? = nil, marks: AgentRunMarks
    ) -> String {
        let sentence = permissionSubtitle(toolName: toolName, attention: attention)
        return marks.words.map { "\(sentence) · \($0)" } ?? sentence
    }

    /// The summary, and under it the first line of the full text when that says something the
    /// summary does not. A command nobody described is its own summary: every line of it, on one
    /// line with "⏎" where it breaks and nowhere else. Whatever does not fit is marked "…", because
    /// a banner carries Allow and Allow runs all of it. A description is in quotation marks: those
    /// are the agent's words, the line under them is what runs, and the marks take nothing from its
    /// room. A headline is one line, so nothing in it can stand where that line does; one that is
    /// all there is to run is written as the row writes it (`AgentToolSummary.legibleCall`). With no
    /// headline, or one a name shows nothing of (a command of carriage returns alone), the lines
    /// of the full text stand alone, and the sentence only where there are none.
    static func permissionBody(headline: String?, detail: String?, isDescription: Bool = false) -> String {
        let head = AgentToolSummary.trimmedName(headline)
        guard !head.isEmpty else {
            return AgentToolSummary.oneLine(detail).map { truncate($0, limit: maxPermissionBodyLength) }
                ?? "Waiting for your approval."
        }
        let opening = AgentToolSummary.openingLine(detail)
        let marked = AgentToolSummary.writingOutMarks(head)
        let isAllThereIs = !isDescription && opening == nil
        let words = isAllThereIs ? AgentToolSummary.legibleCall(marked) : AgentToolSummary.legibleName(marked)
        if !isDescription, AgentToolSummary.headline(head, opens: detail) {
            return truncate(AgentToolSummary.oneLine(detail) ?? words, limit: maxPermissionBodyLength)
        }
        var lines = [isDescription ? AgentRowText.quoted(words) : words]
        if let opening { lines.append(opening) }
        return truncate(lines.joined(separator: "\n"), limit: maxPermissionBodyLength + (isDescription ? 2 : 0))
    }

    /// The whole banner of a held request. The project name and the agent's name are the
    /// session's, not the payload's. A request whose session we somehow do not know still has to
    /// name something, and its id carries the source ("codex:<uuid>").
    nonisolated static func permissionBanner(
        for pending: PendingPermission, projectName: String?, source: AgentSource?
    ) -> PermissionBanner {
        PermissionBanner(
            title: permissionTitle(
                projectName: projectName ?? "An agent",
                source: source ?? (pending.sessionID.hasPrefix("codex:") ? .codex : .claude)
            ),
            subtitle: permissionSubtitle(
                toolName: pending.toolName, attention: pending.attention, marks: pending.runMarks
            ),
            body: permissionBody(
                headline: pending.toolSummary, detail: pending.detail, isDescription: pending.summaryIsDescription
            )
        )
    }

    /// "Finished" is opt-in and stays inside quiet hours like every usage alert.
    static func shouldNotifyDone(notifyEnabled: Bool, isQuietHours: Bool) -> Bool {
        notifyEnabled && !isQuietHours
    }

    static func identifier(for session: AgentSession) -> String {
        needsYouPrefix + session.id
    }

    static func doneIdentifier(for session: AgentSession) -> String {
        donePrefix + session.id
    }

    static func stoppedIdentifier(for session: AgentSession) -> String {
        stoppedPrefix + session.id
    }

    /// What the banner of a turn that stopped on an error says, under `attentionTitle`; nil for any
    /// other end.
    static func stoppedBody(for session: AgentSession) -> String? {
        guard let end = session.turnEnd, end.reason == .error else { return nil }
        return TurnEndCopy.stopped(error: end.error)
    }

    /// The session id an identifier was built from, or nil when the notification is
    /// not one of ours (threshold and summary alerts carry a UUID). Session ids
    /// contain a colon — `claude:abc-123` — so a known prefix is stripped rather
    /// than the string split on a separator.
    static func sessionID(fromIdentifier identifier: String) -> String? {
        for prefix in [needsYouPrefix, donePrefix, stoppedPrefix] where identifier.hasPrefix(prefix) {
            let id = String(identifier.dropFirst(prefix.count))
            return id.isEmpty ? nil : id
        }
        return nil
    }

    /// "Usage tracker needs you": the state's one name. The body says what for.
    static func title(for session: AgentSession) -> String {
        "\(AgentToolSummary.shownProject(session.projectName)) needs you"
    }

    static func doneTitle(for session: AgentSession) -> String {
        "\(AgentToolSummary.shownProject(session.projectName)) finished"
    }

    // MARK: - Questions and plans

    /// The same shape as the permission banner, because it is the same interruption
    /// without the two buttons: this one can only be answered in the terminal.
    static func attentionTitle(for session: AgentSession) -> String {
        "\(AgentToolSummary.shownProject(session.projectName)) · \(AgentRowText.sourceName(session.source))"
    }

    static func attentionSubtitle(_ attention: AgentAttention) -> String {
        switch attention {
        case .question(let count, _):
            return count > 1 ? "\(count) questions for you" : "Has a question for you"
        case .plan:
            return "Plan ready for review"
        }
    }

    /// The question or the plan title, then what the terminal is offering: the first
    /// three options of a question, or the two lines of plan under its title. A plan's line
    /// loses the spaces and tabs at its ends, and one of nothing else is no line.
    ///
    /// The subtitle above has already said "Plan ready for review" / "Has a question
    /// for you", so the headline's own version of those words comes off first — a
    /// banner is three short lines and none of them can afford to say it twice.
    ///
    /// The words are the agent's: which lines stand here is decided on them as they came, and each
    /// is then written as on the banner with Allow, the lead as its headline is (`attentionLead`)
    /// and a line of the text as its text is (`legibleLine`).
    static func attentionBody(headline: String?, detail: String?, attention: AgentAttention) -> String {
        let head = attentionLead(headline: headline, attention: attention)
        let lines = (detail ?? "").split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        let extra: [String]
        switch attention {
        case .question:
            extra = Array(lines.filter { $0.hasPrefix("• ") }.prefix(3))
        case .plan:
            extra = Array(
                lines.map { AgentToolSummary.trimmedDetail($0) }
                    .filter { !$0.isEmpty }
                    .dropFirst()
                    .prefix(2)
            )
        }
        let body = ([head] + extra.map(legibleLine)).filter { !$0.isEmpty }.joined(separator: "\n")
        guard !body.isEmpty else { return "Waiting for your answer in the terminal." }
        return truncate(body, limit: maxPermissionBodyLength)
    }

    /// `AgentToolSummary.legible`, but for a line of spaces and nothing else, which stays as it is:
    /// beside Allow it is written out because it could run, and nothing under this banner runs.
    private static func legibleLine(_ line: String) -> String {
        let isBlank = line.unicodeScalars.allSatisfy { $0.properties.generalCategory == .spaceSeparator }
        return isBlank ? line : AgentToolSummary.legible(line)
    }

    /// The headline with the words the subtitle already said taken off: "Plan ready
    /// for review: Rework the ring" → "Rework the ring", "3 questions: Tabs or
    /// spaces?" → "Tabs or spaces?". A headline that was *only* those words leaves
    /// nothing, and the body starts with the lines under it instead. What is left is one legible
    /// line (`AgentToolSummary.legibleName`).
    static func attentionLead(headline: String?, attention: AgentAttention) -> String {
        let head = AgentToolSummary.trimmedName(headline)
        guard !head.isEmpty else { return "" }
        let prefixes: [String]
        let bare: [String]
        switch attention {
        case .plan:
            prefixes = ["Plan ready for review: "]
            bare = ["Plan ready for review"]
        case .question(let count, _):
            prefixes = ["Question: ", "\(count) questions: "]
            bare = ["Question for you", "\(count) questions for you"]
        }
        for prefix in prefixes where head.hasPrefix(prefix) {
            return AgentToolSummary.legibleName(String(head.dropFirst(prefix.count)))
        }
        return bare.contains(head) ? "" : AgentToolSummary.legibleName(head)
    }

    /// The tool the session is blocked on — "Bash: xcodegen generate". A needsYou
    /// that arrived as a `Notification` hook rather than `PermissionRequest` has no
    /// tool input, hence the fallback sentence. A call that was cut and shows nothing says that it was
    /// cut (`AgentSession.shownActivity`). A limit that is back is blocked on nothing but Enter.
    /// The words are the tool's or the agent's, so they are one legible line, here and in `doneBody`.
    static func body(for session: AgentSession) -> String {
        if session.turnEnd?.reason == .limitBack { return TurnEndCopy.limitBack }
        return truncate(session.shownActivity.map(AgentToolSummary.legibleName) ?? "Waiting for your approval.")
    }

    /// What the turn did and how many turns the session took. The number stands only when the
    /// app saw the session begin, or its CLI does not say how it began
    /// (`AgentSession.startWasSeen`): after a relaunch, or for a session resumed or met halfway,
    /// it would be short by every turn before, "1 turn" on a long session. Without it, or at
    /// zero, the activity stands alone; with no activity either, the title does.
    static func doneBody(for session: AgentSession) -> String {
        let counted = session.startWasSeen ? session.turns : 0
        let turns: String? = counted < 1 ? nil : counted == 1 ? "1 turn" : "\(counted) turns"
        switch (session.activity.map(AgentToolSummary.legibleName), turns) {
        case let (activity?, turns?): return truncate("\(activity) · \(turns)")
        case let (activity?, nil): return truncate(activity)
        case let (nil, turns?): return turns
        case (nil, nil): return ""
        }
    }

    static func truncate(_ text: String, limit: Int = maxBodyLength) -> String {
        guard text.count > limit else { return text }
        return String(text.prefix(limit - 1)) + "…"
    }

    /// Sessions whose "stopped" banner should come down: the row is there and says something else by
    /// now. One that is gone keeps its banner, which is all that is left to say what happened.
    static func resumedSessionIDs(stopped: Set<String>, sessions: [AgentSession]) -> Set<String> {
        stopped.intersection(sessions.filter { $0.turnEnd?.reason != .error }.map(\.id))
    }

    /// Sessions whose banner should come down: every id we banner-ed that is no
    /// longer waiting, whether because its state moved on or because the session is
    /// gone. Keyed by session id, not identifier, so the caller updates its own
    /// bookkeeping from the same answer.
    static func resolvedSessionIDs(
        notified: Set<String>,
        sessions: [AgentSession]
    ) -> Set<String> {
        let waiting = Set(sessions.filter { $0.state == .needsYou }.map(\.id))
        return notified.subtracting(waiting)
    }
}
