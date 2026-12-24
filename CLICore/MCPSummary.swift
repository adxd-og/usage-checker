import Foundation

/// What the two MCP tools say in words.
///
/// A model gets the structured data as well, but the paragraph is what it will act on,
/// so it has to carry the whole decision: how full each window is, when it comes back,
/// what the dollars mean, and whether now is the moment to start something long. All
/// of it in `ResetCopy`'s spelling, so the terminal, the popover and the agent agree.
enum MCPSummary {
    // MARK: - get_usage

    static func usage(
        snapshot: StatusSnapshot, now: Date,
        calendar: Calendar = .current, locale: Locale = .current
    ) -> String {
        var sentences = snapshot.services.map {
            serviceSentence($0, now: now, calendar: calendar, locale: locale)
        }
        if sentences.isEmpty { sentences.append(StatusText.emptyLine) }
        sentences.append(advice(for: snapshot, now: now, calendar: calendar, locale: locale))
        sentences.append(stamp(snapshot, now: now, calendar: calendar, locale: locale))
        return sentences.joined(separator: " ")
    }

    /// One provider, as one sentence: `Claude (Max 5x): session 42%, resets in 1h 40m
    /// (13:00); weekly 18%, …; $4.20 today, $31.70 this week (API-equivalent, not a
    /// subscription bill).`
    static func serviceSentence(
        _ service: StatusSnapshot.Service, now: Date,
        calendar: Calendar = .current, locale: Locale = .current
    ) -> String {
        var head = service.name
        if let plan = service.plan, !plan.isEmpty { head += " (\(plan))" }

        var clauses = service.windows.map { window -> String in
            // A credit pool is money, not a window: its dollars and expiry, as
            // `brioche status` prints them ("$231 used of $250, expires …").
            if let figures = CreditCopy.terminalFigures(window, now: now, calendar: calendar, locale: locale) {
                return "\(window.label.lowercased()) \(figures)"
            }
            let percent = "\(window.label.lowercased()) \(PercentDisplay.wholePercent(window.percent))"
                + (sourceWords(window, now: now, calendar: calendar, locale: locale).map { " \($0)" } ?? "")
            guard let at = window.resetsAt,
                  let reset = ResetCopy.both(resetsAt: at, now: now, isRetained: false, calendar: calendar, locale: locale)
            else { return percent }
            return "\(percent), \(reset)"
        }

        var costs: [String] = []
        if let today = service.todayCost, today > 0 { costs.append("\(MoneyCopy.cents(today)) today") }
        if let week = service.weekCost, week > 0 { costs.append("\(MoneyCopy.cents(week)) this week") }
        if !costs.isEmpty {
            var cost = costs.joined(separator: ", ")
            // The distinction a subscription user has to hear: these dollars are what
            // the same tokens would cost at list price, not what anyone will be billed.
            if service.apiEquivalent == true { cost += " (API-equivalent, not a subscription bill)" }
            clauses.append(cost)
        }

        if let lastKnown = lastKnownClause(service, now: now, calendar: calendar, locale: locale) {
            clauses.append(lastKnown)
        }
        if clauses.isEmpty { clauses.append(StatusText.stateText(service.state).lowercased()) }
        return "\(head): \(clauses.joined(separator: "; "))."
    }

    /// `last known at 12:50; the provider is not reporting now`, for a retained provider. Beside a
    /// window Claude Code's status line keeps current it names the windows it speaks of, `weekly last
    /// known at 12:50; …`; a fed window has said its own time (`sourceWords`).
    private static func lastKnownClause(
        _ service: StatusSnapshot.Service, now: Date, calendar: Calendar, locale: Locale
    ) -> String? {
        guard service.retained, let at = service.retainedAt,
              let stampText = ResetCopy.absolute(resetsAt: at, now: now, calendar: calendar, locale: locale)
        else { return nil }
        let silent = "the provider is not reporting now"
        let dated = "last known at \(stampText); \(silent)"
        guard service.hasCurrentWindow(now: now) else { return dated }
        let names = service.windows.filter { $0.asOf == nil }.map { $0.label.lowercased() }
        return names.isEmpty ? silent : "\(names.joined(separator: " and ")) \(dated)"
    }

    /// What the paragraph says after a window's percent about where it came from: "from
    /// Claude Code at 11:19" when Claude Code's status line fed it (spec 2026-11-02
    /// § Source tag), its time in `ResetCopy`'s spelling; "from Claude Code" when the file
    /// gave no time; nothing for the provider's own fetch, an absent key, or a source this
    /// build does not know.
    static func sourceWords(
        _ window: StatusSnapshot.Window, now: Date,
        calendar: Calendar = .current, locale: Locale = .current
    ) -> String? {
        guard let words = window.source.flatMap(ReadingSource.init(rawValue:))?.words else { return nil }
        guard let asOf = window.asOf,
              let at = ResetCopy.absolute(resetsAt: asOf, now: now, calendar: calendar, locale: locale)
        else { return words }
        return "\(words) at \(at)"
    }

    /// The one sentence that answers "should I start this now?". Driven by the fullest
    /// window of the providers that have a current one (`worstWindow`), because that is
    /// the one that will stop the work. A last-known window is dated and gets no verdict:
    /// "wait for the reset" on a number that stopped moving an hour ago is advice about
    /// nothing.
    static func advice(
        for snapshot: StatusSnapshot, now: Date,
        calendar: Calendar = .current, locale: Locale = .current
    ) -> String {
        guard let worst = worstWindow(snapshot, now: now) else {
            return "No rate-limit window is reporting, so there is nothing to pace against."
        }
        let percent = PercentDisplay.wholePercent(worst.window.percent)
        // What the verdict compares: the same whole number, without a conversion that can trap.
        let level = worst.window.percent.rounded()
        let reading = "\(worst.service.name)'s \(worst.window.label.lowercased()) window"
        if worst.service.isLastKnown(worst.window, now: now) {
            // A window Claude Code's status line fed is as old as its reading, not as the
            // provider's last good fetch.
            let seen = worst.service.readAt(worst.window)
                .flatMap { ResetCopy.absolute(resetsAt: $0, now: now, calendar: calendar, locale: locale) }
                .map { " at \($0)" } ?? ""
            let was = "\(reading) was \(percent) used when last seen\(seen)"
            // Beside a current window of the same provider, something is reporting.
            guard !worst.service.hasCurrentWindow(now: now) else {
                return "\(was), so pace against that until it reports again."
            }
            return "Nothing is reporting live: \(was), so there is no current number to pace against."
        }
        var clause = "\(reading) is \(percent) used"
        if let at = worst.window.resetsAt,
           let reset = ResetCopy.both(resetsAt: at, now: now, isRetained: false, calendar: calendar, locale: locale) {
            clause += " and \(reset)"
        }
        if level >= 90 { return clause + " — heavy work should wait for the reset or move to a cheaper model." }
        if level >= 75 { return clause + " — plan the next stretch of work around it." }
        return clause + ", so there is room to work."
    }

    /// The window that will stop the work: the fullest one that is neither a bonus pool
    /// (promo or prepaid credit) nor model-scoped — running a bonus pool dry costs
    /// nothing or hands over to the plan's windows, and an "Opus only" cap is not what
    /// stops the work; those lead only when they are all there is.
    ///
    /// Providers with a current window first (`Service.hasCurrentWindow`), each with all its
    /// windows: beside a session Claude Code's status line feeds, the week last read may be what
    /// stops the work. A provider whose windows are all last known counts only when no other has a
    /// current one — its numbers are last readings, not limits being approached. A last-known
    /// window whose reset has passed never counts: it has started over.
    /// `now` defaults to the clock only for callers that rank live windows alone.
    static func worstWindow(
        _ snapshot: StatusSnapshot, now: Date = Date()
    ) -> (service: StatusSnapshot.Service, window: StatusSnapshot.Window)? {
        fullestWindow(of: snapshot.services.filter { $0.hasCurrentWindow(now: now) }, now: now)
            ?? fullestWindow(of: snapshot.services.filter { !$0.hasCurrentWindow(now: now) }, now: now)
    }

    /// One tier of `worstWindow`. Written out with loops, like `sessionRows`: a chained
    /// pipeline over a labelled tuple is more than the type checker solves quickly.
    private static func fullestWindow(
        of services: [StatusSnapshot.Service], now: Date
    ) -> (service: StatusSnapshot.Service, window: StatusSnapshot.Window)? {
        typealias Pair = (service: StatusSnapshot.Service, window: StatusSnapshot.Window)
        var all: [Pair] = []
        for service in services {
            for window in service.windows {
                if service.isLastKnown(window, now: now), let at = window.resetsAt, at <= now { continue }
                all.append(Pair(service: service, window: window))
            }
        }
        let core = all.filter { !$0.window.isBonusPool && $0.window.kind != "modelSpecific" }
        let pool = core.isEmpty ? all.filter { !$0.window.isBonusPool } : core
        let candidates = pool.isEmpty ? all : pool
        // Of two as full, a current one leads.
        return candidates.max {
            guard $0.window.percent == $1.window.percent else { return $0.window.percent < $1.window.percent }
            return $0.service.isLastKnown($0.window, now: now) && !$1.service.isLastKnown($1.window, now: now)
        }
    }

    /// When these numbers were true, and — past the freshness window — that they may be
    /// the last thing Brioche saw before it was closed.
    static func stamp(
        _ snapshot: StatusSnapshot, now: Date,
        calendar: Calendar = .current, locale: Locale = .current
    ) -> String {
        let at = ResetCopy.absolute(resetsAt: snapshot.updatedAt, now: now, calendar: calendar, locale: locale)
            ?? "an unknown time"
        guard snapshot.isFresh(now: now) else {
            return "Numbers are from \(at) and Brioche may not be running, so treat them as the last thing it saw."
        }
        return "Numbers as of \(at)."
    }

    // MARK: - get_agents

    static func agents(
        snapshot: StatusSnapshot, now: Date,
        calendar: Calendar = .current, locale: Locale = .current
    ) -> String {
        let agents = snapshot.agents
        let stampText = stamp(snapshot, now: now, calendar: calendar, locale: locale)
        guard !agents.sessions.isEmpty || agents.needsYou > 0 || agents.working > 0 else {
            return "No agent session is running. \(stampText)"
        }
        var sentences = [countPhrase(needsYou: agents.needsYou, working: agents.working)]
        let resetsAt = limitBack(snapshot, now: now)
        for session in agents.sessions {
            // What ended the turn says more than the tool call before it. A reason this build does
            // not know says nothing.
            let reason = session.reason.flatMap { TurnEndReason(rawValue: $0) }.map {
                TurnEndCopy.mcp(
                    $0, error: session.error, resetsAt: resetsAt, now: now, calendar: calendar, locale: locale
                )
            }
            let what = (reason ?? session.activity).map { ": \($0)" } ?? ""
            let who = SessionCopy.liveLabel(project: session.project, name: session.title)
            sentences.append("\(who) — \(stateWord(session.state))\(what).")
        }
        sentences.append(stampText)
        return sentences.joined(separator: " ")
    }

    /// When Claude's used-up limit is back, from the file's own windows: the rows' rule.
    static func limitBack(_ snapshot: StatusSnapshot, now: Date) -> Date? {
        LimitBackRules.back(
            (snapshot.service(id: "claude")?.windows ?? []).map {
                LimitBackRules.Window(
                    percent: $0.percent, resetsAt: $0.resetsAt, kind: $0.kind, isBonusPool: $0.isBonusPool
                )
            },
            now: now
        )
    }

    static func countPhrase(needsYou: Int, working: Int) -> String {
        let waiting = needsYou == 1
            ? "1 session needs a decision from you"
            : "\(needsYou) sessions need a decision from you"
        let busy = working == 1 ? "1 is working" : "\(working) are working"
        return "\(waiting) and \(busy)."
    }

    static func stateWord(_ state: String) -> String {
        switch state {
        case "needsYou": return "needs you"
        case "working": return "working"
        case "done": return "done"
        default: return "idle"
        }
    }

    // MARK: - get_sessions

    /// What the tool answers with when the caller asks for no particular number.
    static let defaultSessionLimit = 10
    /// And the most it can ever answer with: `status.json` holds fifteen chats per
    /// provider, so a bigger number is a promise the file cannot keep.
    static let maxSessionLimit = 15

    /// The last line of `sessions` when a chat on the list has dollars at API list
    /// prices: what those figures are, said once for the whole list.
    static let sessionsCostQualifier = "Chat costs are API-equivalent: what the same tokens would cost at API list prices, not a subscription bill."

    /// The `limit` argument, from whatever JSON the client actually sent. A model that
    /// sends `"7"`, `"7.0"` or `7.0` gets seven; anything unreadable gets the default,
    /// because a protocol error over an optional argument helps nobody. The number is
    /// clamped while it is still a `Double`: `Int(1e100)` and `Int(.nan)` trap, and a
    /// trap here takes the whole MCP server down. Infinity and NaN are nobody's
    /// number, so they get the default as well.
    static func sessionLimit(_ raw: Any?) -> Int {
        let asked: Double
        if let number = raw as? Int { asked = Double(number) }
        else if let number = raw as? Double { asked = number }
        else if let text = raw as? String, let number = Double(text) { asked = number }
        else { return defaultSessionLimit }
        guard asked.isFinite else { return defaultSessionLimit }
        return Int(min(max(1, asked), Double(maxSessionLimit)))
    }

    /// One line per chat, newest first, then the stamp, then — when a chat on the list
    /// has dollars from a subscription — `sessionsCostQualifier`. Newline-separated
    /// rather than run together like `usage`: this is a list, and a model quoting one
    /// row back to the user should be able to find its edges.
    static func sessions(
        snapshot: StatusSnapshot, provider: String?, limit: Int, now: Date,
        calendar: Calendar = .current, locale: Locale = .current
    ) -> String {
        let rows = sessionRows(snapshot, provider: provider, limit: limit)
        let stampText = stamp(snapshot, now: now, calendar: calendar, locale: locale)
        guard !rows.isEmpty else { return "\(noSessions(provider: provider)) \(stampText)" }
        var lines = rows.map {
            sessionLine($0.service, $0.session, now: now, calendar: calendar, locale: locale)
        }
        lines.append(stampText)
        if let qualifier = sessionsQualifier(rows) { lines.append(qualifier) }
        return lines.joined(separator: "\n")
    }

    /// `sessionsCostQualifier` when a listed chat shows dollars and its provider's are
    /// an API-list-price equivalent (`apiEquivalent == true`). nil for a pay-as-you-go
    /// account, whose dollars are close to the bill, for a file that says nothing, and
    /// for a list with no dollar on it.
    static func sessionsQualifier(
        _ rows: [(service: StatusSnapshot.Service, session: StatusSnapshot.SessionEntry)]
    ) -> String? {
        for row in rows where row.service.apiEquivalent == true && row.session.cost != nil {
            return sessionsCostQualifier
        }
        return nil
    }

    /// The chats the file carries, merged across providers and cut to `limit`. No
    /// re-ranking: the app already picked the fifteen worth keeping, and a second
    /// ranking here would disagree with the dashboard.
    static func sessionRows(
        _ snapshot: StatusSnapshot, provider: String?, limit: Int
    ) -> [(service: StatusSnapshot.Service, session: StatusSnapshot.SessionEntry)] {
        // Written out rather than chained: the four-step pipeline over a labelled tuple
        // is more than the type checker will solve in reasonable time.
        typealias Row = (service: StatusSnapshot.Service, session: StatusSnapshot.SessionEntry)
        var rows: [Row] = []
        for service in snapshot.services where provider == nil || service.id == provider {
            for session in service.sessions ?? [] {
                rows.append(Row(service: service, session: session))
            }
        }
        rows.sort {
            $0.session.lastAt == $1.session.lastAt
                ? $0.session.id < $1.session.id
                : $0.session.lastAt > $1.session.lastAt
        }
        return Array(rows.prefix(max(0, limit)))
    }

    /// `Claude · Blume integration · Usage tracker · today 14:05 · 356 turns · 41.2M
    /// tokens · $58.10 · 3 sub-agents`. Every part of it is `SessionCopy`'s spelling, so
    /// the terminal and the dashboard describe the same chat the same way.
    static func sessionLine(
        _ service: StatusSnapshot.Service, _ session: StatusSnapshot.SessionEntry, now: Date,
        calendar: Calendar = .current, locale: Locale = .current
    ) -> String {
        var parts = [
            service.name,
            session.title,
            session.project,
            SessionCopy.lastActive(
                session.lastAt, now: now, style: .sentence, calendar: calendar, locale: locale
            ),
            SessionCopy.turns(session.turns),
            "\(TokenFormat.formatTokens(session.tokens)) tokens",
            SessionCopy.cost(session.cost),
        ]
        if let agents = SessionCopy.subAgents(session.agents) { parts.append(agents) }
        // A Codex chat another agent drove, rather than one the user typed — the same
        // distinction the dashboard shows as a chip.
        if let origin = SessionCopy.originChip(session.origin) { parts.append(origin) }
        return parts.joined(separator: " · ")
    }

    static func noSessions(provider: String?) -> String {
        guard let provider else { return "No chats in the last 7 days." }
        return "No \(provider) chats in the last 7 days."
    }
}
