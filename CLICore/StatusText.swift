import Foundation

/// `omelette status` — the whole output, as one string, from the snapshot alone.
///
/// One line per service: a fixed-width name column so several providers line up, then
/// the windows, the dollars and — for numbers that are no longer live — the stamp,
/// joined by " · ". A final `Agents:` line when anything is running. Every reset is
/// `ResetCopy`'s words, so the terminal and the popover cannot disagree about when a
/// window comes back.
enum StatusText {
    /// Two spaces after the name column. One reads as a typo at a narrow name, three
    /// pushes a five-provider machine off an 80-column terminal.
    static let columnGap = "  "

    static let emptyLine = "No provider is reporting yet."

    static func render(
        snapshot: StatusSnapshot, now: Date,
        calendar: Calendar = .current, locale: Locale = .current
    ) -> String {
        let width = nameWidth(snapshot.services)
        var lines = snapshot.services.map {
            serviceLine($0, width: width, mode: snapshot.percentMode, now: now, calendar: calendar, locale: locale)
        }
        if let agents = agentsLine(snapshot.agents) { lines.append(agents) }
        guard !lines.isEmpty else { return emptyLine + "\n" }
        return lines.joined(separator: "\n") + "\n"
    }

    static func nameWidth(_ services: [StatusSnapshot.Service]) -> Int {
        services.map(\.name.count).max() ?? 0
    }

    static func serviceLine(
        _ service: StatusSnapshot.Service, width: Int, mode: PercentDisplay.Mode = .used, now: Date,
        calendar: Calendar = .current, locale: Locale = .current
    ) -> String {
        // Windows read at different times: each says when, and the line needs no date of its own.
        let datesEach = service.retained && service.windows.contains { $0.asOf != nil }
        var parts = service.windows.map { window in
            let text = windowText(window, mode: mode, now: now, calendar: calendar, locale: locale)
            let age = datesEach ? ageText(window, of: service, now: now, calendar: calendar, locale: locale) : nil
            return [text, age].compactMap { $0 }.joined(separator: ", ")
        }
        parts.append(contentsOf: costParts(service))
        // Neither windows nor dollars: the state is the answer to "why is this here?".
        if parts.isEmpty { parts.append(stateText(service.state)) }
        if service.retained, !datesEach,
           let at = service.retainedAt,
           let stamp = ResetCopy.absolute(resetsAt: at, now: now, calendar: calendar, locale: locale) {
            parts.append("(last known \(stamp))")
        }
        // In characters, as `nameWidth` counts them. Foundation's `padding(toLength:)`
        // counts UTF-16 units and cuts a name whose characters take more than one.
        let name = service.name + String(repeating: " ", count: max(0, width - service.name.count))
        return name + columnGap + parts.joined(separator: " · ")
    }

    /// `last known 12:50` after a retained provider's window, `as of 14:04` after one that
    /// Claude Code's status line fed and that is still current.
    private static func ageText(
        _ window: StatusSnapshot.Window, of service: StatusSnapshot.Service, now: Date,
        calendar: Calendar, locale: Locale
    ) -> String? {
        guard let at = service.readAt(window),
              let stamp = ResetCopy.absolute(resetsAt: at, now: now, calendar: calendar, locale: locale)
        else { return nil }
        return service.isLastKnown(window, now: now) ? "last known \(stamp)" : "as of \(stamp)"
    }

    /// `Session 42%, resets in 1h 40m (13:00)`, or `Session 58% left, …` when the app
    /// is counting down. The comma keeps a reset attached to its own window: with
    /// " · " between the two halves, a second window's percent would look like it
    /// belonged to the first window's reset. A credit pool is money, not a limit, and
    /// prints its dollars and expiry: `Cloud session credits $231 used of $250,
    /// expires 5 Nov, 7:59`.
    static func windowText(
        _ window: StatusSnapshot.Window, mode: PercentDisplay.Mode = .used, now: Date,
        calendar: Calendar = .current, locale: Locale = .current
    ) -> String {
        if let figures = CreditCopy.terminalFigures(window, now: now, calendar: calendar, locale: locale) {
            return "\(window.label) \(figures)"
        }
        let head = "\(window.label) \(PercentDisplay.percentPhrase(window.percent, mode: mode))"
        guard let at = window.resetsAt,
              let reset = ResetCopy.both(resetsAt: at, now: now, isRetained: false, calendar: calendar, locale: locale)
        else { return head }
        return "\(head), \(reset)"
    }

    /// Zero is not printed: a provider that has a log and spent nothing today is
    /// quieter without "$0.00 today" in the middle of the line. On a subscription
    /// (`apiEquivalent == true`) the dollars are what the same tokens would cost
    /// through the API, not the bill, so the last figure carries
    /// `CLIText.apiEquivalentSuffix` — once per line. A pay-as-you-go account, and a
    /// file that says nothing either way, get no suffix.
    static func costParts(_ service: StatusSnapshot.Service) -> [String] {
        var out: [String] = []
        if let today = service.todayCost, today > 0 { out.append("\(MoneyCopy.cents(today)) today") }
        if let week = service.weekCost, week > 0 { out.append("\(MoneyCopy.cents(week)) this week") }
        if service.apiEquivalent == true, let last = out.popLast() {
            out.append("\(last) \(CLIText.apiEquivalentSuffix)")
        }
        return out
    }

    /// The words Settings already uses for the same states.
    static func stateText(_ state: String) -> String {
        switch state {
        case "notSignedIn": return "Sign in needed"
        case "notRunning": return "Not running"
        case "unavailable": return "Needs agy"
        case "error": return "Error"
        default: return "No data"
        }
    }

    /// Only what is happening. Idle and finished sessions are in `--json`; a line that
    /// said "0 needs you, 0 working" would be noise on every quiet machine.
    static func agentsLine(_ agents: StatusSnapshot.Agents) -> String? {
        var parts: [String] = []
        if agents.needsYou > 0 { parts.append(NeedsYouCopy.count(agents.needsYou)) }
        if agents.working > 0 { parts.append("\(agents.working) working") }
        guard !parts.isEmpty else { return nil }
        return "Agents: " + parts.joined(separator: ", ")
    }
}
