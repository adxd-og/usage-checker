import SwiftUI

/// The Overview's own words (liquid-glass spec § Screens, "Overview";
/// `Dashboard-Overview(-Light).dc.html`). Each card's lines arrive with the card.
enum OverviewCopy {
    /// The rings card's legend.
    static let legendTitle = "Usage windows"

    /// "Burn rate: idle": `OverviewView.burnValue`'s answer, lower case after the colon.
    static func burnLine(burn: BurnRatePrediction?, retained: Bool, now: Date = Date()) -> String {
        let value = OverviewView.burnValue(burn, retained: retained, now: now)
        return "Burn rate: \(value.prefix(1).lowercased())\(value.dropFirst())"
    }

    /// The legend's last line for one provider. The window the burn rate is about decides whether the
    /// line is paused (`DashboardState.burnBucket`), and the provider where it has none.
    static func footer(for service: ServiceSnapshot, burn: BurnRatePrediction?, now: Date = Date()) -> OverviewLine {
        let window = DashboardState.burnBucket(of: service)
        return footer(
            verdict: BurnVerdict.make(burn: burn, for: service, now: now),
            burn: burn,
            retained: window.map { service.isLastKnown($0, now: now) } ?? service.isRetained,
            now: now
        )
    }

    /// The legend's last line: the burn verdict in its colour when there is one (amber
    /// when the limit will be hit), else the burn line in secondary.
    static func footer(
        verdict: BurnVerdict?, burn: BurnRatePrediction?, retained: Bool, now: Date = Date()
    ) -> OverviewLine {
        if let verdict {
            return OverviewLine(text: verdict.text, token: OMHero.verdictToken(verdict))
        }
        return OverviewLine(text: burnLine(burn: burn, retained: retained, now: now), token: .secondary)
    }
}

// MARK: - Header

extension OverviewCopy {
    /// The line under the provider's name: its plan and how fresh its numbers are,
    /// "Max 20x · updated 7s ago" (`UpdatedCopy`'s words, lower case after the plan). A live
    /// provider's age is the poll's, the sidebar footnote's source (the two may lag by one
    /// 5 s tick); last-known numbers are as old as their own reading. nil when the provider
    /// is not in the snapshot.
    static func subtitle(service: ServiceSnapshot?, snapshotFetchedAt: Date, now: Date) -> String? {
        guard let service else { return nil }
        let fetchedAt = service.isRetained ? service.fetchedAt : snapshotFetchedAt
        let updated = UpdatedCopy.text(fetchedAt: fetchedAt, now: now)
        guard let plan = PopoverCopy.planLine(plan: service.plan, displayName: service.displayName) else {
            return updated
        }
        return "\(plan) · \(updated.prefix(1).lowercased())\(updated.dropFirst())"
    }
}

// MARK: - CLI card

extension OverviewCopy {
    static let lastSevenDays = "Last 7 days"
    /// History's own words for a log with nothing in it yet.
    static let noCLIUsage = "No CLI usage recorded yet"

    /// "Claude Code CLI · today": the log's name (`CostSource.shortName`) and the day.
    static func cliTitle(shortName: String?) -> String {
        "\(shortName ?? "CLI") · today"
    }

    /// "4,221 turns · 824.3M tokens": today's work under the headline.
    static func todayLine(turns: Int, tokens: Int) -> String {
        "\(HistoryCopy.turns(turns)) · \(TokenFormat.formatTokens(tokens)) tokens"
    }
}

// MARK: - CLI card's months (spec 2026-12-23 features 4.5 § F2)

/// One row under the card's figures: "Same days of November · from 12 Nov · $2,199.10".
struct OverviewMonthLine: Equatable, Identifiable {
    let label: String
    /// "from 12 Aug", when the log begins inside the month; nil for a whole one.
    let note: String?
    let value: String

    var id: String { label }
}

/// The change beside the month so far, and what it compares.
struct OverviewMonthChange: Equatable {
    /// "↑ 24%".
    let text: String
    /// The tooltip: the dollars beside it count today, and it does not.
    let help: String
    let accessibilityLabel: String
}

extension OverviewCopy {
    /// "December so far": the month's dollars through today.
    static func monthSoFar(_ month: CostMonth, calendar: Calendar = .current) -> String {
        "\(monthName(month, calendar: calendar)) so far"
    }

    /// "November". No year: the card reaches back three months.
    static func monthName(_ month: CostMonth, calendar: Calendar = .current) -> String {
        english(month.start, "LLLL", calendar: calendar)
    }

    /// "from 12 Aug", beside the dollars of the month the log begins in; nil for a whole one.
    static func recordedFrom(_ month: CostMonth, calendar: Calendar = .current) -> String? {
        month.recordedFrom.map { "from \(english($0, "d MMM", calendar: calendar))" }
    }

    /// "Same days of November": days 1 to today's number in the month before. On the first
    /// that is one day.
    static func sameDaysLabel(_ month: CostMonth, now: Date, calendar: Calendar = .current) -> String {
        let days = calendar.component(.day, from: now) == 1 ? "day" : "days"
        return "Same \(days) of \(monthName(month, calendar: calendar))"
    }

    /// "↑ 24%": this month against the last one over whole days, through the function behind
    /// Insights' "This week vs last", so the two read alike. The card's dollars count today,
    /// so the tooltip and VoiceOver say where the change stops.
    static func monthChange(
        _ comparison: CostMonthComparison?, calendar: Calendar = .current
    ) -> OverviewMonthChange? {
        guard let comparison,
              let change = InsightsCopy.weekDelta(WeekOverWeek(
                  thisWeek: comparison.thisMonth.cost, lastWeek: comparison.lastMonth.cost
              ))
        else { return nil }
        let help = "\(monthName(comparison.thisMonth, calendar: calendar)) through yesterday, "
            + "against \(monthName(comparison.lastMonth, calendar: calendar)) through the same day"
        return OverviewMonthChange(text: change, help: help, accessibilityLabel: "\(change), \(help)")
    }

    /// The rows under the figures: the same days of the last month, which the month so far is
    /// compared with, then the months before this one as they are handed over.
    static func monthLines(
        sameDays: CostMonth?, past: [CostMonth] = [], now: Date, calendar: Calendar = .current
    ) -> [OverviewMonthLine] {
        var lines = past.map {
            monthLine(monthName($0, calendar: calendar), $0, calendar: calendar)
        }
        if let sameDays {
            let label = sameDaysLabel(sameDays, now: now, calendar: calendar)
            lines.insert(monthLine(label, sameDays, calendar: calendar), at: 0)
        }
        return lines
    }

    private static func monthLine(
        _ label: String, _ month: CostMonth, calendar: Calendar
    ) -> OverviewMonthLine {
        OverviewMonthLine(
            label: label,
            note: recordedFrom(month, calendar: calendar),
            value: MoneyCopy.cents(month.cost)
        )
    }

    /// English on every Mac, as `InsightsCopy.day` is: the words around the date are. In the
    /// calendar's own zone, so it names the day the dollars were counted on.
    private static func english(_ date: Date, _ format: String, calendar: Calendar) -> String {
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = format
        return formatter.string(from: date)
    }
}

// MARK: - CLI card's bars

extension OverviewCopy {
    /// The strip's two ends.
    static let axisStart = "30 days ago"
    static let axisEnd = "Today"
}

// MARK: - CLI card's models

extension OverviewCopy {
    /// Over today's per-model rows.
    static let byModelTitle = "By model"

    /// "Opus 4.5 · 1.2M tokens · $41.20": the model, its tokens today and its dollars.
    static func modelLine(_ row: OverviewCLIRules.ModelRow) -> String {
        "\(row.model) · \(TokenFormat.formatTokens(row.tokens)) tokens · \(MoneyCopy.cents(row.cost))"
    }
}
