import Foundation

/// What a weekly-limits row says beside its figure: the tooltip and the VoiceOver line. (The grid
/// of small rings they were written for left the app with 3.0.)
///
/// Two different readers, two different needs: the tooltip answers "when exactly?" for someone
/// already looking at the bar, while VoiceOver keeps the full date because a screen reader cannot
/// glance at a calendar to place "Thu 14:15".
enum OMRingRow {
    /// "All models · resets Thu 14:15" — the absolute form, always.
    static func tooltip(
        for bucket: UsageBucket,
        now: Date = Date(),
        calendar: Calendar = .current,
        locale: Locale = .current
    ) -> String {
        let title = bucket.clampedPercent == 0 ? emptyHint(for: bucket) : bucket.label
        guard let absolute = ResetCopy.absolute(resetsAt: bucket.resetsAt, now: now, calendar: calendar, locale: locale)
        else { return title }
        return "\(title) · resets \(absolute)"
    }

    /// What VoiceOver reads: the abbreviated date and time.
    static func accessibilityText(for bucket: UsageBucket) -> String {
        let title = bucket.clampedPercent == 0 ? emptyHint(for: bucket) : bucket.label
        if bucket.resetsAt < .distantFuture {
            return "\(title) · resets \(bucket.resetsAt.formatted(date: .abbreviated, time: .shortened))"
        }
        return title
    }

    /// The whole spoken line for one row: the window (or the hint that explains an
    /// empty one), then the number. Which of the two titles it gets is decided on
    /// the used value, so a window nobody has touched never reads as a full tank.
    static func accessibilityLabel(for bucket: UsageBucket, mode: PercentDisplay.Mode) -> String {
        "\(accessibilityText(for: bucket)), \(PercentDisplay.spoken(bucket.clampedPercent, mode: mode))"
    }

    /// An untouched window can't say anything about pace, so its label explains the
    /// empty bar instead of repeating itself.
    static func emptyHint(for bucket: UsageBucket) -> String {
        if bucket.id == "seven_day_oauth_apps" { return "No OAuth apps yet" }
        guard bucket.kind == .modelSpecific else { return bucket.label }
        // "Opus only" → "You haven't used Opus yet"; works for any bucket label.
        var name = bucket.label
        if name.hasSuffix(" only") { name.removeLast(" only".count) }
        return "You haven't used \(name) yet"
    }
}
