import SwiftUI

/// The state dot's shape, so a state reads without its colour (UX pass 2026-12-23 § U1, S7).
enum AgentDotShape: Equatable, Sendable {
    case filled, check, ring
}

/// What a row shows while a request is held (UX pass 2026-12-23 § U1, O1). Read from the hold
/// itself: the session's `activity` can still be the previous tool's.
struct AgentHeldLook: Equatable, Sendable {
    /// The second line.
    let summary: String
    /// The same for VoiceOver, which reads no quotation marks.
    let spokenSummary: String
    /// Up to three lines of what Allow allows, over the buttons.
    let excerpt: String?
    /// What the chevron opens; nil when the excerpt is all there is.
    let fullText: String?
    /// What changes how the call runs, right over the buttons.
    var marks: String? = nil
}

/// The row's last line: the buttons while a request is held, or what became of the last one.
struct AgentRowFoot: Equatable, Sendable {
    let showsButtons: Bool
    let line: String?
}

/// A row's title, part by part, in the order they are drawn: "Usage tracker · auth refactor ·
/// Needs you" (spec 2026-12-23 features 4.5 § F4).
struct AgentRowTitle: Equatable, Sendable {
    let project: String
    /// The chat's name (`AgentNameRules.name`).
    let name: String?
    /// "Needs you", in the dashboard's row only.
    let badge: String?
}

/// How wide the title's project and name are drawn (`AgentRowText.titleWidths`).
struct AgentTitleWidths: Equatable, Sendable {
    let project: CGFloat
    /// nil when the name is left out.
    let name: CGFloat?
}

/// Pure text rules for an agent row. They live outside the view so the wording
/// and the clock arithmetic are unit-tested instead of eyeballed in a preview.
enum AgentRowText {
    /// What the agent is doing, in one line: the tool summary when we have one,
    /// otherwise the state itself. Log-scanned sessions get "≈ " — their state is
    /// inferred from file mtimes, not reported by a hook, and the row should not
    /// pretend otherwise.
    static func subtitle(for session: AgentSession, showsState: Bool = false) -> String {
        let activity = session.shownActivity?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let text: String
        if activity.isEmpty {
            text = statePhrase(session.state)
        } else if showsState {
            // Provider tab: no group heading says the state, so the row does.
            text = "\(statePhrase(session.state)) · \(activity)"
        } else {
            text = activity
        }
        return session.isApproximate ? "≈ \(text)" : text
    }

    static func statePhrase(_ state: AgentState) -> String {
        switch state {
        case .needsYou: return NeedsYouCopy.state
        case .working: return "Working"
        case .done: return "Done"
        case .idle: return "Idle"
        }
    }

    /// How long the session has been in its current state. Live states read as a
    /// running duration ("14m", "2h 5m"); finished ones read as a moment in the
    /// past ("5m ago") because nothing is ticking any more.
    static func elapsed(since: Date, now: Date = Date(), state: AgentState) -> String {
        let seconds = now.timeIntervalSince(since)
        guard isFinished(state) else { return seconds < 60 ? "now" : DurationCopy.compact(seconds) }
        return seconds < 60 ? DurationCopy.justNow : DurationCopy.ago(since, now: now)
    }

    /// VoiceOver reads "14m" as "fourteen m", so the spoken form spells the units.
    static func spokenElapsed(since: Date, now: Date = Date(), state: AgentState) -> String {
        let seconds = now.timeIntervalSince(since)
        guard isFinished(state) else { return "for \(DurationCopy.spoken(seconds))" }
        return seconds < 60 ? DurationCopy.justNow : "\(DurationCopy.spoken(seconds, units: 1)) ago"
    }

    /// "1:45": how long a held request can still be answered here. Rounded up, so "0:00" is the
    /// moment it goes back.
    static func timeLeft(until expiry: Date, now: Date) -> String {
        let seconds = secondsLeft(until: expiry, now: now)
        return String(format: "%d:%02d", seconds / 60, seconds % 60)
    }

    /// The same where there is room for the word.
    static func timeLeftLabel(until expiry: Date, now: Date) -> String {
        "\(timeLeft(until: expiry, now: now)) left"
    }

    static func spokenTimeLeft(until expiry: Date, now: Date) -> String {
        let seconds = secondsLeft(until: expiry, now: now)
        var parts: [String] = []
        if seconds >= 60 { parts.append(plural(seconds / 60, "minute")) }
        if seconds % 60 > 0 || seconds == 0 { parts.append(plural(seconds % 60, "second")) }
        return "\(parts.joined(separator: " ")) left to answer"
    }

    private static func secondsLeft(until expiry: Date, now: Date) -> Int {
        max(0, Int(expiry.timeIntervalSince(now).rounded(.up)))
    }

    static func sourceName(_ source: AgentSource) -> String {
        switch source {
        case .claude: return "Claude Code"
        case .codex: return "Codex"
        }
    }

    /// Whether the row offers Allow / Deny. Both sources can be held since 2.4 —
    /// Codex has its own `PermissionRequest` hook — so what decides it is the id
    /// alone: a blank id is not an id, and buttons that answer nothing are worse
    /// than no buttons. `source` stays in the signature for the call sites and for
    /// the day one of them needs it again.
    static func permissionButtonsVisible(pendingPermissionID: String?, source: AgentSource) -> Bool {
        let id = pendingPermissionID?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return !id.isEmpty
    }

    /// Whether the row offers the chevron that expands the full text. A detail that
    /// only repeats the summary is already nil by the time it gets here
    /// (`AgentToolSummary`), so this is the blank check and nothing more: a detail of spaces, tabs
    /// and line feeds has nothing to open, and one of any other character has.
    static func detailIsExpandable(_ activityDetail: String?) -> Bool {
        !AgentToolSummary.trimmedDetail(activityDetail).isEmpty
    }

    static let allowTitle = "Allow"
    static let denyTitle = "Deny"

    static func allowHelp(_ source: AgentSource) -> String {
        "Answers \(sourceName(source)) with allow, once, for this tool call"
    }

    static func denyHelp(_ source: AgentSource) -> String {
        "Answers \(sourceName(source)) with deny for this one tool call; the agent carries on"
    }

    /// As much of a command's first line as a button reads out.
    static let maxSpokenCall = 200

    /// The call a button answers: "Bash: npm test", "Edit a.swift", "Notion: create page". Never the
    /// agent's description of it, which can say anything. The tool's name goes in front only where
    /// the words do not say what is being done, and what is not read out is said to be there. The
    /// text's first line is the call where the headline is not: under a description, where the
    /// headline only opens the text, and where a name shows nothing of it. The notice alone is no
    /// call: it is read out after the tool's name as what is not there.
    static func heldCall(_ held: PendingPermission?) -> String {
        let tool = AgentToolSummary.legibleName(AgentToolSummary.trimmedName(held?.toolName))
        let headline = AgentToolSummary.trimmedName(held?.toolSummary)
        let isDescribed = held?.summaryIsDescription == true
        let lines = AgentToolSummary.leadingLines(held?.detail, limit: 2)
        let words = lines.isEmpty ? AgentToolSummary.legibleCall(headline) : AgentToolSummary.legibleName(headline)
        var call = isDescribed ? "" : words
        var rest = ""
        let textIsTheCall = isDescribed || headline.isEmpty || AgentToolSummary.headline(headline, opens: held?.detail)
        if textIsTheCall, lines == [AgentToolSummary.truncationNotice] {
            rest = ", \(AgentToolSummary.truncationNotice)"
        } else if let first = lines.first, textIsTheCall {
            call = String(first.prefix(maxSpokenCall))
            if first.count > maxSpokenCall { rest += ", the line goes on" }
            if lines.count > 1 { rest += ", more lines follow" }
        }
        guard !call.isEmpty else { return (tool.isEmpty ? "this tool call" : tool) + rest }
        let saysItself = tool.isEmpty || tool == "apply_patch"
            || AgentToolSummary.mcpParts(tool) != nil || call.hasPrefix("\(tool) ")
        return (saysItself ? call : "\(tool): \(call)") + rest
    }

    /// "Allow Bash: npm test, in Usage tracker". A description comes last and is said to be the
    /// agent's.
    static func answerLabel(_ verb: String, held: PendingPermission?, project: String) -> String {
        let marks = held?.runMarks.words.map { ", \($0)" } ?? ""
        let label = "\(verb) \(heldCall(held))\(marks), in \(AgentToolSummary.shownProject(project))"
        guard let held, held.summaryIsDescription else { return label }
        let words = AgentToolSummary.legibleName(AgentToolSummary.trimmedName(held.toolSummary))
        return words.isEmpty ? label : "\(label); in its own words, \(words)"
    }

    /// What VoiceOver hears a double-tap on the row's text does.
    static func jumpHint(for session: AgentSession) -> String {
        opensTheFolder(session)
            ? "Opens the project folder in Finder"
            : "Brings the window running this agent to the front"
    }

    /// The same two, with what this session's last jump left undone.
    static func jumpHelp(for session: AgentSession, missedTab: Bool, home: String = NSHomeDirectory()) -> String {
        ProjectAliasCopy.help(
            noting(missedTab, after: jumpHelp(for: session)), folder: session.alias?.folder, home: home
        )
    }

    static func jumpHint(for session: AgentSession, missedTab: Bool, home: String = NSHomeDirectory()) -> String {
        ProjectAliasCopy.help(
            noting(missedTab, after: jumpHint(for: session)), folder: session.alias?.folder, home: home
        )
    }

    private static func noting(_ missedTab: Bool, after words: String) -> String {
        missedTab ? "\(words). Last time \(AgentRowTraceRules.text(.withoutTab))" : words
    }

    /// No terminal is known for this row: one the scan found, or hooks that named none. A click can
    /// only open its folder. tmux is taken to be there, so nothing touches the disk for a tooltip.
    static func opensTheFolder(_ session: AgentSession) -> Bool {
        SessionActivator.route(for: session.host, tmuxBinaryExists: { _ in true }) == .finder
    }

    /// The chevron's tooltip and VoiceOver label.
    static func disclosureLabel(expanded: Bool) -> String {
        expanded ? "Hide the full text" : "Show the full text"
    }

    /// The agent's own words, marked as such: a description can say anything, and Allow runs
    /// the command under it.
    static func quoted(_ words: String) -> String { "“\(words)”" }

    /// A held request in the row's words, and what changes how it runs.
    static func heldLook(of request: PendingPermission) -> AgentHeldLook {
        var look = wordsLook(of: request)
        look.marks = request.runMarks.words
        return look
    }

    private static func wordsLook(of request: PendingPermission) -> AgentHeldLook {
        let headline = AgentToolSummary.trimmedName(request.toolSummary)
        let words = AgentToolSummary.legibleName(headline)
        let excerpt = AgentToolSummary.excerpt(request.detail)
        let fullText = heldFullText(request.detail)
        let asks = AgentToolSummary.legible(
            AgentNotificationRules.permissionSubtitle(toolName: request.toolName, attention: request.attention)
        )
        guard !words.isEmpty else {
            return AgentHeldLook(summary: asks, spokenSummary: asks, excerpt: excerpt, fullText: fullText)
        }
        if request.summaryIsDescription {
            let spoken = "in its own words, \(words)"
            let tool = AgentToolSummary.legibleName(AgentToolSummary.trimmedName(request.toolName))
            // A command under the words is taken for a shell's: only Bash's needs no name over it. The
            // notice of a cut call is no command.
            let needsNoName = excerpt != nil && (tool == "Bash" || request.detail == AgentToolSummary.truncationNotice)
            guard !needsNoName, !tool.isEmpty else {
                return AgentHeldLook(summary: quoted(words), spokenSummary: spoken, excerpt: excerpt, fullText: fullText)
            }
            return AgentHeldLook(
                summary: "\(tool): \(quoted(words))", spokenSummary: "\(tool), \(spoken)", excerpt: excerpt,
                fullText: fullText
            )
        }
        guard let excerpt else {
            // The headline is all there is to run: it goes where three lines of it fit, by the rule
            // a detail's lines go there, and keeps its own.
            return AgentHeldLook(
                summary: asks, spokenSummary: asks, excerpt: AgentToolSummary.excerpt(headline),
                fullText: heldFullText(headline)
            )
        }
        let line = AgentToolSummary.headline(headline, opens: request.detail) ? asks : words
        return AgentHeldLook(summary: line, spokenSummary: line, excerpt: excerpt, fullText: fullText)
    }

    /// The look of this row's own hold, or of the one its line is about; nil when it has neither,
    /// or when the hold at hand is not the one the row's buttons answer.
    static func heldLook(
        for session: AgentSession, held: PendingPermission?, trace: AgentRowTrace? = nil
    ) -> AgentHeldLook? {
        if let held, held.id == session.pendingPermissionID { return heldLook(of: held) }
        guard session.pendingPermissionID == nil else { return nil }
        return trace?.request.map(heldLook(of:))
    }

    /// A hold beats the line of the one before it; a jump's line stands under the buttons.
    static func foot(showsButtons: Bool, trace: AgentRowTrace?) -> AgentRowFoot {
        let shown = trace.flatMap { showsButtons && AgentRowTraceRules.endsAHold($0.kind) ? nil : $0 }
        return AgentRowFoot(showsButtons: showsButtons, line: shown.map { AgentRowTraceRules.text($0.kind) })
    }

    /// What the chevron opens for a held request's text, or for the headline that is all there is
    /// to run. nil when it holds nothing but spaces, tabs and line feeds, and when the row's three
    /// lines are certain to hold it.
    private static func heldFullText(_ text: String?) -> String? {
        guard let text, !AgentToolSummary.trimmedDetail(text).isEmpty, !isAllThere(text) else { return nil }
        return AgentToolSummary.legible(text)
    }

    /// Whether the row's three lines are certain to hold `text`: one line, whatever line feeds stand
    /// around it, of at most 56 printable ASCII characters, no two spaces in a row. The island's
    /// narrowest row fits 28 of the 11 pt monospaced ones on a line (192 pt, 6.80 pt a character),
    /// and a text that needs a fourth line is longer than twice that, wherever its words break. Any
    /// other character can be drawn wider, a CR is written out, a tab is a space in the excerpt,
    /// and so is a run of spaces, which inside quotes is part of a word.
    private static func isAllThere(_ text: String) -> Bool {
        let lines = text.unicodeScalars.split(separator: "\n")
        guard lines.count == 1, let line = lines.first else { return false }
        let holdsARun = zip(line, line.dropFirst()).contains { $0 == " " && $1 == " " }
        return line.count <= 56 && !holdsARun && line.allSatisfy { (" "..."~").contains($0) }
    }

    /// What ended the turn, or what the session still waits for. It takes the activity's place, which
    /// is about the call before it (spec 2026-12-23 features 4.5 § F5).
    static func reasonPhrase(
        for session: AgentSession, now: Date = Date(), calendar: Calendar = .current, locale: Locale = .current
    ) -> String? {
        session.turnEnd.map {
            TurnEndCopy.row(
                $0.reason, error: $0.error, agents: $0.agents, resetsAt: $0.resetsAt,
                now: now, calendar: calendar, locale: locale
            )
        }
    }

    /// Whether that phrase changes while nothing happens to the session: a limit's hour passes.
    static func reasonMovesWithTheClock(_ session: AgentSession) -> Bool {
        session.turnEnd?.resetsAt != nil
    }

    /// What the chevron opens: the held request's text, else the session's last tool's; nothing
    /// under a reason.
    static func fullText(for session: AgentSession, look: AgentHeldLook?) -> String? {
        if let look { return look.fullText }
        guard session.turnEnd == nil else { return nil }
        return detailIsExpandable(session.activityDetail) ? session.activityDetail : nil
    }

    /// What clicking the row does. A question or a plan can only be answered where it
    /// was asked, so the row says so instead of implying Omelette can take the answer.
    /// With a request held *and* a question open — Codex asks permission to ask —
    /// Allow only lets the agent put the question up; the answer is still typed in
    /// the terminal, and the row has to say which of the two the buttons do.
    static func jumpHelp(for session: AgentSession) -> String {
        if session.attention != nil, session.pendingPermissionID != nil {
            return naming(session, before: "Allow lets the agent ask; then answer in the terminal")
        }
        if opensTheFolder(session) {
            return naming(session, before: "Opens the project folder: its terminal isn't known")
        }
        guard session.attention == nil else {
            return naming(session, before: "Click to go to the terminal and answer")
        }
        return "Jump to \(liveLabel(session))"
    }

    /// A tooltip that says neither the project nor the name gets both in front once the session has
    /// a name: a row can have no room for it, and two rows of one project look alike without it.
    private static func naming(_ session: AgentSession, before sentence: String) -> String {
        session.name == nil ? sentence : "\(liveLabel(session)). \(sentence)"
    }

    private static func liveLabel(_ session: AgentSession) -> String {
        SessionCopy.liveLabel(project: AgentToolSummary.shownProject(session.projectName), name: session.name)
    }

    /// One sentence carrying everything the row shows visually: project, the session's name,
    /// provider, state, activity, how long it has been that way, and the session's CPU and
    /// memory when the row shows them.
    static func accessibilityLabel(
        for session: AgentSession, now: Date = Date(), resources: String? = nil, look: AgentHeldLook? = nil,
        calendar: Calendar = .current, locale: Locale = .current
    ) -> String {
        let project = AgentToolSummary.shownProject(session.projectName)
        var parts = [project, session.name, sourceName(session.source), statePhrase(session.state)].compactMap { $0 }
        let activity = session.shownActivity?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if let look {
            parts.append(look.spokenSummary)
        } else if let end = session.turnEnd {
            parts.append(TurnEndCopy.spoken(
                end.reason, error: end.error, agents: end.agents, resetsAt: end.resetsAt,
                now: now, calendar: calendar, locale: locale
            ))
        } else if !activity.isEmpty {
            parts.append(session.isApproximate ? "approximately \(activity)" : activity)
        }
        parts.append(spokenElapsed(since: session.stateSince, now: now, state: session.state))
        if let resources, !resources.isEmpty {
            parts.append(resources)
        }
        return parts.joined(separator: ", ")
    }

    /// The state's accent word: only Needs you, the one state that asks for the user.
    /// Every other state is the dot's colour. `Main.dc.html` puts it on the title
    /// ("test · Needs you"); the dashboard's row keeps that, while the popover departs
    /// from the mockup since 2026-11-02 by the owner's decision (narrow column) and
    /// opens the second line with it (`titleBadge(_:metrics:)`, `subtitleBadge`).
    static func titleBadge(_ state: AgentState) -> String? {
        state == .needsYou ? NeedsYouCopy.state : nil
    }

    /// What the title says and in which order. How much of it there is room for is `titleWidths`'.
    static func title(for session: AgentSession, metrics: OMAgentRowMetrics) -> AgentRowTitle {
        AgentRowTitle(
            project: AgentToolSummary.shownProject(session.projectName), name: session.name,
            badge: titleBadge(session.state, metrics: metrics)
        )
    }

    /// The parts' widths in `room`, from the widths they have whole; `name` counts its " · ". The
    /// name gives way first: whole when everything fits, else cut to what the project and Needs you
    /// leave, else left out.
    static func titleWidths(
        project: CGFloat, name: CGFloat?, badge: CGFloat, room: CGFloat
    ) -> AgentTitleWidths {
        let text = max(0, room - badge)
        let alone = AgentTitleWidths(project: min(project, text), name: nil)
        guard let name else { return alone }
        if project + name <= text { return AgentTitleWidths(project: project, name: name) }
        guard project + min(name, minimumNameWidth) <= text else { return alone }
        return AgentTitleWidths(project: project, name: text - project)
    }

    /// The least of a name worth drawing: " · auth…" at either title size. With less room the row
    /// says the project alone, and the name is in the tooltip.
    static let minimumNameWidth: CGFloat = 50

    /// The accent word on the title after the project: Needs you in the dashboard's
    /// row only.
    static func titleBadge(_ state: AgentState, metrics: OMAgentRowMetrics) -> String? {
        needsYouOnTitle(metrics) ? titleBadge(state) : nil
    }

    /// Whether Needs you rides on the title. Only the dashboard's wide row has room for
    /// both; in the island's half column (220 pt in the 640 pt island) the badge left
    /// the project "Us…ker", so there it opens the second line instead (owner,
    /// 2026-11-02).
    static func needsYouOnTitle(_ metrics: OMAgentRowMetrics) -> Bool {
        metrics == .dashboard
    }

    /// Where a session's CPU and memory go (spec 2026-11-19 agent resources § Where it shows):
    /// in a column beside the elapsed time in the dashboard's wide row; at the end of the second
    /// line in the island's half column, where the activity gives way to them and the title
    /// keeps the project.
    static func resourcesInTrailingColumn(_ metrics: OMAgentRowMetrics) -> Bool {
        metrics == .dashboard
    }

    /// Whether the row carries an action for the user, from the row's own two predicates: it
    /// needs them (`state == .needsYou`, what `titleBadge` and `AgentsSection.flat` key on: a
    /// permission request, a question, a plan) or it holds Allow / Deny
    /// (`permissionButtonsVisible`). Such a row shows no resource suffix in the island, so its
    /// badge and question keep the width (spec 2026-11-19 agent resources § Where it shows).
    static func carriesAction(_ session: AgentSession) -> Bool {
        session.state == .needsYou
            || permissionButtonsVisible(pendingPermissionID: session.pendingPermissionID, source: session.source)
    }

    /// The accent word that opens the second line where the title has no room for it.
    static func subtitleBadge(_ state: AgentState, metrics: OMAgentRowMetrics) -> String? {
        needsYouOnTitle(metrics) ? nil : titleBadge(state)
    }

    /// The subtitle after the second line's badge: what the agent is doing, or nothing
    /// when it reported no activity — the state phrase would only repeat the badge
    /// (owner, 2026-11-02).
    static func badgedSubtitle(for session: AgentSession, look: AgentHeldLook? = nil, now: Date = Date()) -> String {
        if let look { return look.summary }
        if let reason = reasonPhrase(for: session, now: now) { return reason }
        let activity = session.shownActivity?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return activity.isEmpty ? "" : subtitle(for: session, showsState: false)
    }

    /// What follows the second line's badge: " · " and the subtitle, or nothing when
    /// there is no subtitle, so the badge stands alone.
    static func subtitleTail(_ subtitle: String) -> String {
        subtitle.isEmpty ? "" : " · \(subtitle)"
    }

    /// The row's second line. A provider tab has no logo to set the state against, so
    /// the line says it ("Done · Probe whether…") — except Needs you, which the badge
    /// already says. A waiting row with nothing to show names what it waits for instead of
    /// the state a second time.
    static func rowSubtitle(
        for session: AgentSession, providerTab: Bool, look: AgentHeldLook? = nil, now: Date = Date()
    ) -> String {
        if let look { return look.summary }
        if let reason = reasonPhrase(for: session, now: now) { return reason }
        let activity = session.shownActivity?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if session.state == .needsYou, activity.isEmpty { return needsYouReason(session.attention) }
        return subtitle(for: session, showsState: providerTab && titleBadge(session.state) == nil)
    }

    /// Why the session waits. With no question and no plan it is a permission: the store moves a
    /// row to `needsYou` for nothing else.
    static func needsYouReason(_ attention: AgentAttention?) -> String {
        switch attention {
        case .question: return "Waiting for your answer"
        case .plan: return "Waiting for you to read its plan"
        case nil: return "Waiting for your approval"
        }
    }

    /// The state dot: yolk when it needs you, blue while it works, green when the turn
    /// is done, muted when idle.
    static func dotToken(_ state: AgentState) -> OMColorToken {
        switch state {
        case .needsYou: .accent
        case .working: .working
        case .done: .ok
        case .idle: .muted
        }
    }

    /// The 3 pt halo a live dot wears: the accent at 28 % (the mockups'
    /// `color-mix(accent 28%)`) and the working blue at 25 %.
    static func haloToken(_ state: AgentState) -> OMColorToken? {
        switch state {
        case .needsYou: .accentHalo
        case .working: .workingHalo
        case .done, .idle: nil
        }
    }

    /// Filled while something runs or waits, a check when the turn is done, a ring when idle.
    static func dotShape(_ state: AgentState) -> AgentDotShape {
        switch state {
        case .needsYou, .working: .filled
        case .done: .check
        case .idle: .ring
        }
    }

    /// The idle ring's line, inside the dot's diameter.
    static let dotRingWidth: CGFloat = 2

    private static func isFinished(_ state: AgentState) -> Bool {
        state == .done || state == .idle
    }

    private static func plural(_ count: Int, _ unit: String) -> String {
        "\(count) \(unit)\(count == 1 ? "" : "s")"
    }
}

/// The two sizes the 3.0 mockups draw an agent row at (liquid-glass spec § Components,
/// "Agent row (dashboard)"). The popover's (`Main.dc.html`) is the default. The
/// dashboard's Live card (`Dashboard-Agents(-Light).dc.html`) opts into one a size up.
/// Paddings, spacing and the buttons are the same in both.
struct OMAgentRowMetrics: Equatable, Sendable {
    /// The provider logo's box, which the state badge sits on.
    let logoSide: CGFloat
    let badgeDiameter: CGFloat
    let titleSize: CGFloat
    /// The status line and the elapsed time.
    let subtitleSize: CGFloat

    /// The logo inside its box: 2 pt smaller, as the popover has always drawn it.
    var iconSize: CGFloat { logoSide - 2 }

    /// 20 pt logo, 8 pt badge, 13 / 11.5 pt text: the row as it was before metrics.
    static let popover = OMAgentRowMetrics(
        logoSide: 20,
        badgeDiameter: OMAgentRow.badgeDiameter,
        titleSize: OMAgentRow.titleSize,
        subtitleSize: OMAgentRow.subtitleSize
    )

    /// 28 pt logo, 10 pt badge, 13.5 / 12.5 pt text.
    static let dashboard = OMAgentRowMetrics(logoSide: 28, badgeDiameter: 10, titleSize: 13.5, subtitleSize: 12.5)
}

/// A title's parts on one line, as wide as `AgentRowText.titleWidths` says: the project, the name
/// when there is one, Needs you when there is one.
struct AgentTitleLayout: Layout {
    let hasName: Bool

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        CGSize(
            width: widths(in: proposal.width, subviews).reduce(0, +),
            height: subviews.map { $0.sizeThatFits(.unspecified).height }.max() ?? 0
        )
    }

    /// Shared out from the width the title was offered, as in `sizeThatFits`, and not from
    /// `bounds`: a cut text is narrower than its room, and there the name could lose its place.
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        for (part, width) in zip(subviews, widths(in: proposal.width, subviews)) {
            part.place(
                at: CGPoint(x: x, y: bounds.midY), anchor: .leading,
                proposal: ProposedViewSize(width: width, height: bounds.height)
            )
            x += width
        }
    }

    private func widths(in room: CGFloat?, _ parts: Subviews) -> [CGFloat] {
        var widths = parts.map { $0.sizeThatFits(.unspecified).width }
        guard let project = widths.first else { return [] }
        let drawn = AgentRowText.titleWidths(
            project: project, name: hasName ? widths[1] : nil,
            badge: widths.dropFirst(hasName ? 2 : 1).reduce(0, +),
            room: room ?? .infinity
        )
        widths[0] = parts[0].sizeThatFits(ProposedViewSize(width: drawn.project, height: nil)).width
        if hasName {
            // What a cut project does not use is the name's.
            let left = drawn.name.map { $0 + drawn.project - widths[0] } ?? 0
            widths[1] = parts[1].sizeThatFits(ProposedViewSize(width: left, height: nil)).width
        }
        return widths
    }
}

/// One agent session (`Main.dc.html`'s agents card). The leading mark is the provider
/// logo with a state dot at its bottom-right on the All tab and the dashboard, where
/// rows from every provider mix, and the state dot alone — haloed while live — on a
/// provider tab, where the provider is already the tab. Needs you is in the accent:
/// the dashboard's title says it, the popover's second line opens with it. The row's
/// summary line is a button: clicking it jumps to that session.
/// A session with a held permission request grows a second line carrying **Allow**,
/// the one filled accent control, and **Deny** on glass — which is why the button is
/// the line and not the whole row.
struct OMAgentRow: View {
    let session: AgentSession
    var showsProviderIcon: Bool = true
    /// The popover's size unless the host opts into the dashboard's (`OMAgentRowMetrics`).
    var metrics: OMAgentRowMetrics = OMAgentRow.defaultMetrics
    /// The session's CPU and memory as the host's rule wrote them (`AgentResourceCopy`); nil
    /// shows nothing. Where they go is `AgentRowText.resourcesInTrailingColumn(metrics)`.
    var resources: String? = nil
    /// The request held for this session (`PermissionBroker.pending(for:)`): what Allow allows.
    var held: PendingPermission? = nil
    /// What became of the session's last request (`AgentRowTraces.bySession`).
    var trace: AgentRowTrace? = nil
    /// Whether the buttons are drawn as answering (`AgentArming`). The press asks for itself.
    var isArmed: Bool = true
    /// This session's last jump brought cmux forward without its tab (`AgentRowTraces.missedTabs`).
    var missedTab: Bool = false
    /// Called by the row's **Allow** / **Deny**. Defaults do nothing so previews and
    /// any host that does not deal in permissions can ignore them. They precede
    /// `action`, which is why every call site passes `action:` by name: an unlabeled
    /// trailing closure would be matched against `onAllow` first.
    var onAllow: () -> Void = {}
    var onDeny: () -> Void = {}
    /// Told when the user opens (true) or closes the full text.
    var onDisclosure: (Bool) -> Void = { _ in }
    let action: () -> Void


    // MARK: - Metrics (`Main.dc.html`, `Popover-Claude.dc.html`)

    nonisolated static let horizontalPadding: CGFloat = 14
    nonisolated static let verticalPadding: CGFloat = 11
    /// Between the summary line, the detail block and the buttons.
    nonisolated static let lineSpacing: CGFloat = 10
    nonisolated static let leadingSpacing: CGFloat = 11
    nonisolated static let dotDiameter: CGFloat = 8
    nonisolated static let haloWidth: CGFloat = 3
    nonisolated static let badgeDiameter: CGFloat = 8
    /// The ring in the window colour that cuts a badge out of its logo.
    nonisolated static let badgeRing: CGFloat = 2
    nonisolated static let titleSize: CGFloat = 13
    nonisolated static let subtitleSize: CGFloat = 11.5
    /// Every host but the dashboard's Live card.
    nonisolated static let defaultMetrics: OMAgentRowMetrics = .popover
    /// How far past its text the row's focus ring stands: inside the row's padding, because the list
    /// clips, and a point off the text.
    nonisolated static let focusRingOutset: CGFloat = 4
    /// The chevron's box; its focus ring stands right round it.
    nonisolated static let chevronSide: CGFloat = 16

    private enum FocusedPart: Hashable { case summary, chevron }
    @FocusState private var focused: FocusedPart?

    /// The leading mark's width: the logo's box (20 pt in the popover), or the 8 pt dot.
    nonisolated static func leadingWidth(showsProviderIcon: Bool, metrics: OMAgentRowMetrics = .popover) -> CGFloat {
        showsProviderIcon ? metrics.logoSide : dotDiameter
    }

    /// Where the detail block and the buttons start: under the text, past the mark.
    nonisolated static func textInset(showsProviderIcon: Bool, metrics: OMAgentRowMetrics = .popover) -> CGFloat {
        leadingWidth(showsProviderIcon: showsProviderIcon, metrics: metrics) + leadingSpacing
    }

    /// Where the held block starts. In the island's half column (220 pt) the space under the text
    /// is too narrow for the buttons and their clock, so it starts at the row's edge.
    nonisolated static func heldInset(showsProviderIcon: Bool, metrics: OMAgentRowMetrics = .popover) -> CGFloat {
        metrics == .dashboard ? textInset(showsProviderIcon: showsProviderIcon, metrics: metrics) : 0
    }

    private var showsPermission: Bool {
        AgentRowText.permissionButtonsVisible(
            pendingPermissionID: session.pendingPermissionID,
            source: session.source
        )
    }
    private var foot: AgentRowFoot { AgentRowText.foot(showsButtons: showsPermission, trace: trace) }

    @State private var expanded = false
    @State private var detailHeight: CGFloat = 0

    /// Twelve lines of `OMFont.code`. Past that the block scrolls instead of pushing the rest of
    /// the popover off screen.
    nonisolated static let detailVisibleLines = 12
    /// A line of `OMFont.code`, a number written by hand: the two change together.
    nonisolated static let detailLineHeight: CGFloat = 13
    nonisolated static var detailMaxHeight: CGFloat { detailLineHeight * CGFloat(detailVisibleLines) }

    private var look: AgentHeldLook? { AgentRowText.heldLook(for: session, held: held, trace: trace) }

    private var textInset: CGFloat { Self.textInset(showsProviderIcon: showsProviderIcon, metrics: metrics) }
    private var heldInset: CGFloat { Self.heldInset(showsProviderIcon: showsProviderIcon, metrics: metrics) }

    var body: some View {
        let look = self.look
        let fullText = AgentRowText.fullText(for: session, look: look)
        VStack(alignment: .leading, spacing: Self.lineSpacing) {
            // The jump target is the row's text, not the whole row: the chevron and
            // the buttons must not be nested inside another button, or which one
            // takes the click stops being predictable.
            HStack(spacing: OMSpacing.xs) {
                Button(action: action) {
                    summaryLine
                }
                .buttonStyle(.plain)
                .focusEffectDisabled()
                .focused($focused, equals: .summary)
                .omFocusRing(
                    RoundedRectangle(cornerRadius: OMRadius.row, style: .continuous),
                    isFocused: focused == .summary, outset: Self.focusRingOutset
                )
                .help(AgentRowText.jumpHelp(for: session, missedTab: missedTab))
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(AgentRowText.accessibilityLabel(for: session, resources: resources, look: look))
                .accessibilityHint(AgentRowText.jumpHint(for: session, missedTab: missedTab))
                .accessibilityAddTraits(.isButton)

                if fullText != nil { disclosure }
            }

            if expanded, let fullText {
                detailBlock(fullText, inset: look == nil ? textInset : heldInset)
            } else if let excerpt = look?.excerpt {
                excerptBlock(excerpt)
            }
            if let marks = look?.marks { marksLine(marks) }

            if foot.showsButtons { permissionLine }
            if let line = foot.line { footLine(line) }
        }
        .padding(.horizontal, Self.horizontalPadding)
        .padding(.vertical, Self.verticalPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        // The row grows by a line when a request arrives and shrinks when it is
        // answered; without this the list jumps. Reduce Motion gets the jump.
        .omAnimation(.smooth(duration: 0.18), value: foot)
        .omAnimation(.smooth(duration: 0.18), value: expanded)
    }

    /// Collapsed by default and per row: an expanded block is a decision about *this*
    /// session, and nothing about it is worth persisting.
    private var disclosure: some View {
        Button {
            let open = !expanded
            expanded = open
            onDisclosure(open)
        } label: {
            Image(systemName: "chevron.down")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.om(.secondary))
                .rotationEffect(.degrees(expanded ? 0 : -90))
                .frame(width: Self.chevronSide, height: Self.chevronSide)
                .omHitOutset(OMHitTarget.outset(around: Self.chevronSide))
        }
        .buttonStyle(.omBareIcon)
        .focusEffectDisabled()
        .focused($focused, equals: .chevron)
        .omFocusRing(Circle(), isFocused: focused == .chevron, outset: OMFocusRing.width)
        .help(AgentRowText.disclosureLabel(expanded: expanded))
        .accessibilityLabel(AgentRowText.disclosureLabel(expanded: expanded))
    }

    /// The whole command, path or plan. Monospaced because most of it is code, and
    /// selectable because the point of showing it is being able to take it.
    private func detailBlock(_ detail: String, inset: CGFloat) -> some View {
        ScrollView(.vertical) {
            Text(detail)
                .font(OMFont.code)
                .foregroundStyle(.om(.secondary))
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background {
                    // Self-sizing, like AgentsSection's list: measure the text, then
                    // take exactly that height up to twelve lines. `.task(id:)` keeps
                    // the write to @State on the main actor under Swift 6.
                    GeometryReader { proxy in
                        Color.clear.task(id: proxy.size.height) { detailHeight = proxy.size.height }
                    }
                }
        }
        .frame(height: min(detailHeight > 0 ? detailHeight : Self.detailMaxHeight, Self.detailMaxHeight))
        .scrollIndicators(detailHeight > Self.detailMaxHeight ? .automatic : .never)
        .scrollDisabled(detailHeight <= Self.detailMaxHeight)
        .padding(.leading, inset)
    }

    /// What Allow allows, without a click: up to three drawn lines, selectable, in the text
    /// colour because it is the part to read. The chevron swaps it for the whole text.
    private func excerptBlock(_ excerpt: String) -> some View {
        Text(excerpt)
            .font(OMFont.code)
            .foregroundStyle(.om(.text))
            .lineLimit(AgentToolSummary.excerptLines)
            .truncationMode(.tail)
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.leading, heldInset)
    }

    /// How the call runs when it is not the usual way: over the buttons, in the text colour.
    private func marksLine(_ marks: String) -> some View {
        Text(marks)
            .font(.system(size: metrics.subtitleSize, weight: .semibold))
            .foregroundStyle(.om(.text))
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.leading, heldInset)
    }

    private var summaryLine: some View {
        HStack(spacing: Self.leadingSpacing) {
            leading
            VStack(alignment: .leading, spacing: 1) {
                titleLine
                secondLine
            }
            Spacer(minLength: OMSpacing.xs)
            // The dashboard's figures: a column of their own beside the elapsed time.
            if let resources, AgentRowText.resourcesInTrailingColumn(metrics) {
                Text(resources)
                    .font(.system(size: metrics.subtitleSize))
                    .monospacedDigit()
                    .foregroundStyle(.om(.secondary))
                    .fixedSize()
            }
            // The elapsed time is on a clock of its own, so nothing else re-renders with it.
            TimelineView(.periodic(from: .now, by: 30)) { context in
                Text(AgentRowText.elapsed(since: session.stateSince, now: context.date, state: session.state))
                    .font(.system(size: metrics.subtitleSize))
                    .monospacedDigit()
                    .foregroundStyle(.om(.secondary))
            }
            .fixedSize()
        }
        .contentShape(Rectangle())
    }

    /// The second line. In the island a busy session's figures end it: the activity truncates
    /// before them, never the figures before the activity.
    private var secondLine: some View {
        HStack(spacing: 0) {
            subtitle
                .lineLimit(1)
                .truncationMode(.tail)
            if let resources, !AgentRowText.resourcesInTrailingColumn(metrics) {
                Text(AgentRowText.subtitleTail(resources))
                    .monospacedDigit()
                    .foregroundStyle(.om(.secondary))
                    .lineLimit(1)
                    .fixedSize()
            }
        }
        .font(.system(size: metrics.subtitleSize))
    }

    /// "back 14:00" becomes "back since 14:00" while nothing happens to the session, so that line
    /// alone is on the clock.
    @ViewBuilder
    private var subtitle: some View {
        if AgentRowText.reasonMovesWithTheClock(session) {
            TimelineView(.periodic(from: .now, by: 30)) { context in
                subtitleText(now: context.date)
            }
        } else {
            subtitleText(now: Date())
        }
    }

    /// The second line: "Needs you · Which option…" with the badge in the accent where
    /// the title has no room for it, otherwise the subtitle alone.
    private func subtitleText(now: Date) -> Text {
        guard let badge = AgentRowText.subtitleBadge(session.state, metrics: metrics) else {
            return Text(AgentRowText.rowSubtitle(for: session, providerTab: !showsProviderIcon, look: look, now: now))
                .foregroundStyle(.om(.secondary))
        }
        let badgeText = Text(badge).foregroundStyle(.om(.accentText)).fontWeight(.semibold)
        let tail = AgentRowText.subtitleTail(AgentRowText.badgedSubtitle(for: session, look: look, now: now))
        let tailText = Text(tail).foregroundStyle(.om(.secondary))
        return Text("\(badgeText)\(tailText)")
    }

    /// "test · auth refactor · Needs you": the project, the session's name, and in the dashboard's
    /// row the badge in the accent.
    private var titleLine: some View {
        let title = AgentRowText.title(for: session, metrics: metrics)
        return AgentTitleLayout(hasName: title.name != nil) {
            Text(title.project)
                .foregroundStyle(.om(.text))
                .lineLimit(1)
                .truncationMode(.middle)
            if let name = title.name {
                Text(verbatim: " · \(name)")
                    .fontWeight(.regular)
                    .foregroundStyle(.om(.secondary))
                    .lineLimit(1)
                    .truncationMode(.tail)
                    // Left out, it takes no width and draws nothing.
                    .frame(minWidth: 0, alignment: .leading)
                    .clipped()
            }
            if let badge = title.badge {
                Text(" · \(badge)")
                    .foregroundStyle(.om(.accentText))
                    .lineLimit(1)
                    .fixedSize()
            }
        }
        .font(.system(size: metrics.titleSize, weight: .semibold))
    }

    /// The held request, answerable here, under the lines that say what it is.
    private var permissionLine: some View {
        HStack(spacing: OMSpacing.s) {
            Button(AgentRowText.allowTitle, action: onAllow)
                .buttonStyle(.omAccent(.small))
                .fixedSize()
                .opacity(AgentArmingRules.opacity(isArmed: isArmed))
                .accessibilityValue(AgentArmingRules.spokenState(isArmed: isArmed))
                .accessibilityLabel(AgentRowText.answerLabel(AgentRowText.allowTitle, held: held, project: session.projectName))
                .help(AgentRowText.allowHelp(session.source))
            Button(AgentRowText.denyTitle, action: onDeny)
                .buttonStyle(.omCapsule(.small))
                .fixedSize()
                .opacity(AgentArmingRules.opacity(isArmed: isArmed))
                .accessibilityValue(AgentArmingRules.spokenState(isArmed: isArmed))
                .accessibilityLabel(AgentRowText.answerLabel(AgentRowText.denyTitle, held: held, project: session.projectName))
                .help(AgentRowText.denyHelp(session.source))
            if let held { timeLeft(until: held.expiresAt) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.leading, heldInset)
    }

    /// As tall as the buttons it replaces, so the row under it stays where it is.
    private func footLine(_ line: String) -> some View {
        Text(line)
            .font(.system(size: metrics.subtitleSize, weight: .medium))
            .foregroundStyle(.om(.text))
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, minHeight: OMButtonRules.height(.small), alignment: .leading)
            .padding(.leading, heldInset)
    }

    /// Only this text is on the one-second clock, and only while a request is held.
    private func timeLeft(until expiry: Date) -> some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            ViewThatFits(in: .horizontal) {
                Text(AgentRowText.timeLeftLabel(until: expiry, now: context.date))
                Text(AgentRowText.timeLeft(until: expiry, now: context.date))
            }
            .font(.system(size: metrics.subtitleSize))
            .monospacedDigit()
            .lineLimit(1)
            .foregroundStyle(.om(.secondary))
            .accessibilityLabel(AgentRowText.spokenTimeLeft(until: expiry, now: context.date))
        }
    }

    @ViewBuilder
    private var leading: some View {
        if showsProviderIcon {
            let side = Self.leadingWidth(showsProviderIcon: true, metrics: metrics)
            ProviderIconView(serviceID: session.source.rawValue, sfFallback: Self.sfFallback(session.source), size: metrics.iconSize)
                .foregroundStyle(.om(.secondary))
                .frame(width: side, height: side)
                .overlay(alignment: .bottomTrailing) {
                    // A badge, not a beacon: no halo on a logo; a ring in the window
                    // colour cuts it out of the logo instead.
                    AgentStateDot(state: session.state, diameter: metrics.badgeDiameter, isBadge: true)
                        .offset(x: 3, y: 3)
                }
        } else {
            AgentStateDot(state: session.state, diameter: Self.dotDiameter, isBadge: false)
                .frame(width: Self.leadingWidth(showsProviderIcon: false))
        }
    }

    /// Both sources ship a bundled logo; these only matter to a stripped catalog.
    nonisolated private static func sfFallback(_ source: AgentSource) -> String {
        switch source {
        case .claude: return "sparkles"
        case .codex: return "terminal"
        }
    }
}

/// The state as a colour (`AgentRowText.dotToken`) and a shape (`dotShape`). Standing alone it wears the 3 pt
/// halo a live state has (`haloToken`); as a badge on a logo it wears a ring in the
/// window colour instead. No pulse: the mockups' halo is still, and a halo is not motion.
private struct AgentStateDot: View {
    let state: AgentState
    var diameter: CGFloat = OMAgentRow.dotDiameter
    var isBadge: Bool = false

    var body: some View {
        mark
            .frame(width: diameter, height: diameter)
            .background {
                if isBadge {
                    Circle()
                        .fill(.om(.windowBase))
                        .padding(-OMAgentRow.badgeRing)
                } else if let halo = AgentRowText.haloToken(state) {
                    Circle()
                        .fill(.om(halo))
                        .padding(-OMAgentRow.haloWidth)
                }
            }
    }

    @ViewBuilder
    private var mark: some View {
        let colour = AgentRowText.dotToken(state)
        switch AgentRowText.dotShape(state) {
        case .filled:
            Circle().fill(.om(colour))
        case .ring:
            Circle().strokeBorder(.om(colour), lineWidth: AgentRowText.dotRingWidth)
        case .check:
            Image(systemName: "checkmark")
                .resizable()
                .scaledToFit()
                .fontWeight(.heavy)
                .foregroundStyle(.om(colour))
        }
    }
}

#if DEBUG
/// Fixture sessions for the previews in this file and in `AgentsSection`.
/// DEBUG-only so nothing fake ships in the app binary.
enum AgentPreviewData {
    static func session(
        _ project: String,
        _ state: AgentState,
        activity: String? = nil,
        activityDetail: String? = nil,
        attention: AgentAttention? = nil,
        minutes: Double = 3,
        source: AgentSource = .claude,
        approximate: Bool = false
    ) -> AgentSession {
        let now = Date()
        // `id` is computed by AgentSession from source + sessionID, so the project
        // name doubles as the session id here to keep preview rows distinct.
        return AgentSession(
            sessionID: project,
            source: source,
            projectName: project,
            cwd: "/Users/me/Desktop/\(project)",
            state: state,
            activity: activity,
            activityDetail: activityDetail,
            attention: attention,
            stateSince: now.addingTimeInterval(-minutes * 60),
            lastEventAt: now.addingTimeInterval(-minutes * 60),
            startedAt: now.addingTimeInterval(-3600),
            host: AgentHostInfo(pid: nil, bundleID: nil, tty: nil),
            isApproximate: approximate,
            turns: 3,
            needsYouCount: state == .needsYou ? 1 : 0
        )
    }

    /// The mockup's cast: one waiting, two working, one finished.
    static var mixed: [AgentSession] {
        [
            session("Usage tracker", .needsYou, activity: "Regenerate the project", activityDetail: "xcodegen generate", minutes: 1),
            session("Orion Gate / mobile", .working, activity: "Edit WalletView.swift", activityDetail: "/Users/me/Orion/WalletView.swift", minutes: 14),
            session("orion-gemini", .working, activity: "swift test", minutes: 3, source: .codex),
            session("Jaravis", .done, activity: nil, minutes: 5),
        ]
    }
}

/// `View` initialisers are main-actor isolated, so this builder is too — a
/// nonisolated helper would warn on every row it constructs.
@MainActor
private func agentRowPreviewStack(showsProviderIcon: Bool) -> some View {
    VStack(spacing: 5) {
        OMAgentRow(session: AgentPreviewData.session("Usage tracker", .needsYou, activity: "Regenerate the project", activityDetail: "xcodegen generate", minutes: 1), showsProviderIcon: showsProviderIcon, action: {})
        OMAgentRow(session: AgentPreviewData.session("Orion Gate / mobile", .working, activity: "Edit WalletView.swift", activityDetail: "/Users/me/Orion/WalletView.swift", minutes: 14), showsProviderIcon: showsProviderIcon, action: {})
        OMAgentRow(session: AgentPreviewData.session("Jaravis", .done, minutes: 5), showsProviderIcon: showsProviderIcon, action: {})
        OMAgentRow(session: AgentPreviewData.session("orion-gemini", .idle, minutes: 42, source: .codex), showsProviderIcon: showsProviderIcon, action: {})
        OMAgentRow(session: AgentPreviewData.session("Movie app", .working, activity: "Grep usageStatusColor", minutes: 2, approximate: true), showsProviderIcon: showsProviderIcon, action: {})
    }
    .padding()
    .frame(width: 328)
}

/// A session with a request in flight, next to one without. `pendingPermissionID`
/// is set after the fact because `AgentSession`'s initializer does not take it —
/// the broker sets it through the store.
@MainActor
private func pendingPermissionPreviewStack(showsProviderIcon: Bool) -> some View {
    var waiting = AgentPreviewData.session(
        "Usage tracker", .needsYou, activity: "Clear the derived data", activityDetail: "rm -rf build/DerivedData", minutes: 1
    )
    waiting.pendingPermissionID = "0f1e2d3c4b5a69788796a5b4c3d2e1f0"
    return VStack(spacing: 5) {
        OMAgentRow(session: waiting, showsProviderIcon: showsProviderIcon, onAllow: {}, onDeny: {}, action: {})
        OMAgentRow(
            session: AgentPreviewData.session("Orion Gate / mobile", .working, activity: "Edit WalletView.swift", activityDetail: "/Users/me/Orion/WalletView.swift", minutes: 14),
            showsProviderIcon: showsProviderIcon,
            action: {}
        )
    }
    .padding()
    .frame(width: 328)
}

/// A session waiting on a question: needs-you colours, the question and its options
/// one click away, and no Allow / Deny — the answer is typed in the terminal.
@MainActor
private func attentionPreviewStack() -> some View {
    VStack(spacing: 5) {
        OMAgentRow(
            session: AgentPreviewData.session(
                "Usage tracker", .needsYou,
                activity: "Question: Which provider should the tab default to?",
                activityDetail: "Which provider should the tab default to?\n• Claude Code\n• Codex\n• Grok",
                attention: .question(count: 1, multiSelect: false), minutes: 1
            ),
            action: {}
        )
        OMAgentRow(
            session: AgentPreviewData.session(
                "Orion Gate / mobile", .needsYou,
                activity: "Plan ready for review: Rework the wallet ring",
                activityDetail: "# Rework the wallet ring\n\nStep one.\nStep two.",
                attention: .plan, minutes: 4
            ),
            action: {}
        )
    }
    .padding()
    .frame(width: 328)
}

#Preview("Agent rows — icons, light") { agentRowPreviewStack(showsProviderIcon: true) }
#Preview("Agent rows — icons, dark") { agentRowPreviewStack(showsProviderIcon: true).preferredColorScheme(.dark) }
#Preview("Agent rows — dots, light") { agentRowPreviewStack(showsProviderIcon: false) }
#Preview("Agent rows — dots, dark") { agentRowPreviewStack(showsProviderIcon: false).preferredColorScheme(.dark) }
#Preview("Agent rows — permission pending, light") { pendingPermissionPreviewStack(showsProviderIcon: true) }
#Preview("Agent rows — permission pending, dark") { pendingPermissionPreviewStack(showsProviderIcon: true).preferredColorScheme(.dark) }
#Preview("Agent rows — permission pending, dots") { pendingPermissionPreviewStack(showsProviderIcon: false) }
#Preview("Agent rows — question and plan") { attentionPreviewStack() }
#Preview("Agent rows — question and plan, dark") { attentionPreviewStack().preferredColorScheme(.dark) }
#endif
