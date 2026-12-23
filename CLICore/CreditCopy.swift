import Foundation

/// The words for a prepaid credit pool's dollars (cloud session credits spec): used over
/// limit in whole dollars, `$231 / $250`. In `CLICore`, compiled into the app and the
/// `omelette` tool both, so the popover's row and the terminal print the same figures.
enum CreditCopy {
    /// `$231 / $250`. Used is rounded to the dollar: the pool is spent in fractions of a
    /// cent, and claude.ai itself shows it in whole dollars ("$19 of $250 left").
    static func value(usedDollars: Double, limitDollars: Double) -> String {
        "\(MoneyCopy.whole(usedDollars)) / \(MoneyCopy.whole(limitDollars))"
    }

    /// `$231 used of $250, expires 5 Nov, 7:59`: what `omelette status` and the MCP
    /// paragraph print after a credit pool's label, the popover row's figures and
    /// tooltip on one line. In words rather than the row's `/`: with no bar beside it,
    /// a reader — or a model reading `get_usage` — could take $231 for what is left,
    /// where claude.ai says "$19 of $250 left". nil for a window that is not a credit
    /// pool.
    static func terminalFigures(
        _ window: StatusSnapshot.Window, now: Date,
        calendar: Calendar = .current, locale: Locale = .current
    ) -> String? {
        guard let limit = window.limitDollars else { return nil }
        let figures = "\(MoneyCopy.whole(window.usedDollars ?? 0)) used of \(MoneyCopy.whole(limit))"
        guard let at = window.resetsAt,
              let expiry = ResetCopy.absolute(resetsAt: at, now: now, calendar: calendar, locale: locale)
        else { return figures }
        return "\(figures), expires \(expiry)"
    }
}
