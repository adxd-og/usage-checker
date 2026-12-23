import Foundation

/// What a limit alert says (spec 2026-12-23 features 4.5 § F6): the provider and the window by its
/// label in the title, the figures in the body, counted the way the app counts.
enum LimitAlertCopy {
    static func banner(
        _ alert: LimitAlert, mode: PercentDisplay.Mode, now: Date,
        calendar: Calendar = .current, locale: Locale = .current
    ) -> (title: String, body: String) {
        switch alert.kind {
        case .crossed(let level, _):
            return (
                UsageNotifier.thresholdTitle(
                    service: alert.service, window: alert.window.label, level: level, mode: mode
                ),
                UsageNotifier.thresholdBody(
                    percent: alert.window.clampedPercent, resetsAt: alert.window.resetsAt, mode: mode, now: now
                )
            )
        case .isBack:
            return isBack(alert, mode: mode, now: now, calendar: calendar, locale: locale)
        case .runsOutEarly(let secondsToLimit):
            let runsOut = now.addingTimeInterval(secondsToLimit)
            let time = ResetCopy.absolute(resetsAt: runsOut, now: now, calendar: calendar, locale: locale) ?? ""
            let when = calendar.isDate(runsOut, inSameDayAs: now) ? "at \(time)" : time
            let ahead = DurationCopy.compact(alert.window.resetsAt.timeIntervalSince(runsOut))
            return (
                "\(name(alert)) is running out before it resets",
                "At this pace it runs out \(when), \(ahead) before it resets."
            )
        case .mostlyUnused:
            let reset = alert.window.resetsAt
            let day = calendar.isDate(reset, inSameDayAs: now) ? "today" : "tomorrow"
            // Seen from the reset itself, the rule gives the hour without its day.
            let time = ResetCopy.absolute(resetsAt: reset, now: reset, calendar: calendar, locale: locale) ?? ""
            return (
                "\(name(alert)) resets \(day), mostly unused",
                "Resets \(day) at \(time) with \(PercentDisplay.worded(alert.window.clampedPercent, mode: mode))."
            )
        }
    }

    private static func name(_ alert: LimitAlert) -> String {
        UsageNotifier.limitName(service: alert.service, window: alert.window.label)
    }

    /// One window by its name; two by their names; more are counted in the title and named below it.
    private static func isBack(
        _ alert: LimitAlert, mode: PercentDisplay.Mode, now: Date, calendar: Calendar, locale: Locale
    ) -> (title: String, body: String) {
        let out = stillOut(alert.standing, now: now, calendar: calendar, locale: locale)
        guard !alert.others.isEmpty else {
            // Right after a reset the reading can still carry the one that has passed.
            let reset = alert.window.resetsAt > now ? alert.window.resetsAt : .distantFuture
            let figure = UsageNotifier.thresholdBody(
                percent: alert.window.clampedPercent, resetsAt: reset, mode: mode, now: now
            )
            return ("\(name(alert)) is back", figure + out)
        }
        let windows = [alert.window] + alert.others
        let names = windows.count == 2 ? windows.map(\.label).joined(separator: " and ") : "\(windows.count) limits"
        let figures = windows.map { "\($0.label) \(PercentDisplay.worded($0.clampedPercent, mode: mode))" }
        return (
            "\(UsageNotifier.limitName(service: alert.service, window: names)) are back",
            "Currently \(figures.joined(separator: ", ")).\(out)"
        )
    }

    /// " Fable only is still at its limit until Sat 14:05, Opus only until Thu 11:00."; "" for none.
    private static func stillOut(
        _ standing: [LimitAlert.Standing], now: Date, calendar: Calendar, locale: Locale
    ) -> String {
        let out = standing.compactMap { one in
            ResetCopy.absolute(resetsAt: one.back, now: now, calendar: calendar, locale: locale)
                .map { (label: one.label, until: $0) }
        }
        guard let first = out.first else { return "" }
        let rest = out.dropFirst().map { ", \($0.label) until \($0.until)" }.joined()
        return " \(first.label) is still at its limit until \(first.until)\(rest)."
    }
}
