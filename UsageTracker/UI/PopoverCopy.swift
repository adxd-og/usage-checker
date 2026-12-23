import Foundation

/// The popover's own words, which no other surface shares: the header's meta line and
/// a tile's plan line (spec § Screens, "Popover · All" and "Popover · provider";
/// `Main.dc.html`, `Popover-Claude.dc.html`).
enum PopoverCopy {
    /// The plan as the tile prints it under the name: "Max 20x" for Claude, "Plus" for
    /// "Codex Plus". nil when there is none, or when it is only the provider's name
    /// again ("Antigravity").
    static func planLine(plan: String?, displayName: String) -> String? {
        guard let plan = plan?.trimmingCharacters(in: .whitespaces), !plan.isEmpty, plan != displayName
        else { return nil }
        let prefix = displayName + " "
        guard plan.hasPrefix(prefix) else { return plan }
        let rest = String(plan.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces)
        return rest.isEmpty ? nil : rest
    }

    /// The provider and its plan: "Claude Max 20x", "Mistral Pro", and the name alone when the plan
    /// says nothing more. Heads a page's meta line, a block of the menu bar's tooltip and the floating
    /// window.
    static func nameLine(for service: ServiceSnapshot) -> String {
        [service.displayName, planLine(plan: service.plan, displayName: service.displayName)]
            .compactMap { $0 }
            .joined(separator: " ")
    }

    /// A weekly row's label on a provider tab: "Fable only" → "Fable"; "All models"
    /// stays whole (a row has room a 160 pt tile does not).
    static func limitRowLabel(_ label: String) -> String {
        label.hasSuffix(" only") ? String(label.dropLast(" only".count)) : label
    }

    /// The header over a provider tab's limit rows, by how long the rows run (spec 2026-11-10
    /// Mistral provider § Windows: a window runs the calendar month before its reset). "Monthly
    /// limits" when every row is longer than a week (`LimitsRules.longestWeek`): Mistral's
    /// allowances, Codex's monthly window on the free plan. "Weekly limits" when none is; a row
    /// of no known length counts as a week, as it always did. "Limits" over a mix. No rows:
    /// "Weekly limits", and the header is not drawn.
    nonisolated static func limitsHeader(for rows: [UsageBucket]) -> String {
        let longer = rows.filter { ($0.windowDuration ?? 0) > LimitsRules.longestWeek }.count
        if longer == 0 { return "Weekly limits" }
        return longer == rows.count ? "Monthly limits" : "Limits"
    }

    /// The header's second line. A provider tab names the provider and its plan first
    /// ("Claude Max 20x · Updated 7s ago"); All says only when it updated. The age is
    /// `UpdatedCopy`'s, so it reads as the dashboard sidebar's footnote does. A provider
    /// whose windows Claude Code's status line fed says so, and is as old as that reading
    /// — not the poll, not a retained OAuth reading hours back: "… Updated 2m ago from
    /// Claude Code" (spec 2026-11-02 Claude limits from the status line, § Source tag).
    static func metaLine(service: ServiceSnapshot?, fetchedAt: Date, now: Date) -> String {
        guard let service else { return UpdatedCopy.text(fetchedAt: fetchedAt, now: now) }
        let name = nameLine(for: service)
        let fed = service.buckets.filter { $0.source?.words != nil }
        guard let words = fed.first?.source?.words else {
            return "\(name) · \(UpdatedCopy.text(fetchedAt: fetchedAt, now: now))"
        }
        let readAt = fed.compactMap(\.asOf).max() ?? fetchedAt
        return "\(name) · \(UpdatedCopy.text(fetchedAt: readAt, now: now)) \(words)"
    }

    /// The fold under a provider page's weekly limits: how many untouched windows it hides,
    /// or, unfolded, how to hide them again.
    static func unusedWindowsToggle(count: Int, unfolded: Bool) -> String {
        unfolded ? "Hide unused windows" : "\(count) unused windows"
    }

    // MARK: - The island's own words (notch-island spec 2026-10-29 § 3.3)

    /// The strip's title, left of the camera.
    static let appName = "Brioche"
    /// The body before the first poll lands.
    static let loading = "Loading…"
    /// The cannot-refresh notice's tooltip when the failed refresh left no error message.
    static let staleNoticeFallback = "The last refresh attempt failed."

    /// "Can't refresh — showing data from 12:50", or "… from 4 Oct, 12:50" on another day: the
    /// numbers on screen are the last good ones, from then.
    static func staleNotice(
        fetchedAt: Date, now: Date = Date(), calendar: Calendar = .current, locale: Locale = .current
    ) -> String {
        "Can't refresh — showing data from \(RelativeStamp.asOf(fetchedAt, now: now, calendar: calendar, locale: locale))"
    }

    /// The words beside Retry under the notice: which provider failed and why. Nil when none said.
    static func staleReason(lastError: PollFailure?) -> String? {
        lastError?.line.map(RetainedCopy.cut)
    }

    /// The link under the notice, with or without a reason beside it: asks every provider again.
    static let retry = "Retry"

    /// The notice's tooltip: why the refresh failed, when the poll said something.
    static func staleNoticeHelp(lastError: PollFailure?) -> String {
        lastError?.line ?? staleNoticeFallback
    }
}
