import Foundation

/// Where a window stands against its limit, in words (spec 2026-12-23 UX pass § U2, O5 and O31):
/// one rule for a provider's page, the Overview's legend, a tile's caption and an ear's label.
///
/// Decided on the used percent, whichever way the number counts. "Near the limit" is the user's
/// final warning (Settings › Notifications), so the words, the ears, the pet, the menu bar's pulse
/// and the notification start together.
enum LimitStatusCopy {
    static let reached = "Limit reached"

    /// At its limit or over it. The reading itself, never its rounding: 99.6% prints as "100%"
    /// and still answers.
    static func isUsedUp(_ percent: Double) -> Bool {
        percent >= 100
    }

    /// The same for a provider's window. A bonus pool (promotional quota, prepaid credits) is no
    /// window: when it is spent the plan's limits go on, and its date is when it expires.
    static func isUsedUp(_ bucket: UsageBucket) -> Bool {
        !bucket.isBonusPool && isUsedUp(bucket.clampedPercent)
    }

    /// Near the limit, for every surface that says so or shows it. The whole percent on the screen
    /// is what is compared: 94.5 prints "95%", so a warning set at 95 has come.
    static func isNearLimit(_ percent: Double, finalWarning: Double) -> Bool {
        Double(PercentDisplay.whole(percent) ?? 0) >= finalWarning
    }

    /// "Limit reached · back at 14:05", "Almost at the limit", "Running hot", "On track",
    /// "Plenty of headroom".
    static func phrase(
        _ percent: Double,
        finalWarning: Double,
        resetsAt: Date,
        now: Date,
        calendar: Calendar = .current,
        locale: Locale = .current
    ) -> String {
        guard isUsedUp(percent) else { return unspent(percent, finalWarning: finalWarning) }
        guard let back = backAt(resetsAt: resetsAt, now: now, calendar: calendar, locale: locale) else { return reached }
        return "\(reached) · \(back)"
    }

    /// The phrase for a provider's window; a bonus pool never says "Limit reached".
    static func phrase(
        for bucket: UsageBucket,
        finalWarning: Double,
        now: Date,
        calendar: Calendar = .current,
        locale: Locale = .current
    ) -> String {
        guard !bucket.isBonusPool else { return unspent(bucket.clampedPercent, finalWarning: finalWarning) }
        return phrase(
            bucket.clampedPercent, finalWarning: finalWarning, resetsAt: bucket.resetsAt, now: now,
            calendar: calendar, locale: locale
        )
    }

    private static func unspent(_ percent: Double, finalWarning: Double) -> String {
        if isNearLimit(percent, finalWarning: finalWarning) { return "Almost at the limit" }
        if percent >= 70 { return "Running hot" }
        if percent >= 50 { return "On track" }
        return "Plenty of headroom"
    }

    /// "back at 14:05", "back at Thu 14:15"; nil with no reset ahead: a provider that reports
    /// none, or one that has passed while the reading has not been renewed.
    static func backAt(
        resetsAt: Date, now: Date, calendar: Calendar = .current, locale: Locale = .current
    ) -> String? {
        guard resetsAt > now else { return nil }
        return ResetCopy.absolute(resetsAt: resetsAt, now: now, calendar: calendar, locale: locale).map { "back at \($0)" }
    }

    /// The same for VoiceOver, after a figure: "limit reached, back at 14:05"; nil while the
    /// window has something left.
    static func usedUpSpoken(
        _ percent: Double, resetsAt: Date, now: Date, calendar: Calendar = .current, locale: Locale = .current
    ) -> String? {
        guard isUsedUp(percent) else { return nil }
        let back = backAt(resetsAt: resetsAt, now: now, calendar: calendar, locale: locale)
        return ["limit reached", back].compactMap { $0 }.joined(separator: ", ")
    }

    /// The same for a provider's window; nil for a bonus pool.
    static func usedUpSpoken(
        for bucket: UsageBucket, now: Date, calendar: Calendar = .current, locale: Locale = .current
    ) -> String? {
        guard !bucket.isBonusPool else { return nil }
        return usedUpSpoken(
            bucket.clampedPercent, resetsAt: bucket.resetsAt, now: now, calendar: calendar, locale: locale
        )
    }
}
