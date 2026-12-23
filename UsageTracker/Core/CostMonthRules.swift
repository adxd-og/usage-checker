import Foundation

/// One calendar month of a provider's local log, or part of one: list-price dollars, as every
/// figure from a log is (`CostCopy`).
struct CostMonth: Equatable, Sendable, Identifiable {
    /// The month's first day.
    let start: Date
    let cost: Double
    /// The log's first day, when the log begins inside this month and after its first day:
    /// the dollars are the days' from here on, not the month's. nil for any other month, which
    /// may still have days the log does not hold: nothing marks those.
    let recordedFrom: Date?

    var id: Date { start }
    var isPartial: Bool { recordedFrom != nil }
}

/// The calendar months on the Overview's cost card (spec 2026-12-23 features 4.5 § F2), summed
/// from the log's daily rows. Pure: the clock and the calendar come in as arguments.
///
/// A row counts on the date it was keyed as (`DayRekey.midpoint`): a day older than a month
/// keeps the midnight of the zone it was read in until a relaunch, and after a flight west
/// that midnight falls on the evening before. A row dated after today (a clock set back, a
/// future-stamped log) counts nowhere. Nothing marks where a log begins, so its earliest row
/// stands for that.
enum CostMonthRules {
    /// This month, from its first day through today. With nothing recorded it is $0.00, as
    /// "Last 7 days" is.
    static func monthToDate(daily: [CLIDailySummary], now: Date, calendar: Calendar) -> CostMonth {
        let recorded = recordedDays(daily, now: now, calendar: calendar)
        let start = calendar.dateInterval(of: .month, for: now)?.start ?? calendar.startOfDay(for: now)
        return figure(recorded.filter { $0.day >= start }, month: start, log: recorded, calendar: calendar)
    }

    /// Whether the log begins inside the month `month` falls in, after its first day. A log
    /// that begins on the first covers the month whole.
    static func isPartial(month: Date, firstRecordedDay: Date?, calendar: Calendar) -> Bool {
        guard let firstRecordedDay, let span = calendar.dateInterval(of: .month, for: month) else { return false }
        let first = calendar.startOfDay(for: firstRecordedDay)
        return first > span.start && first < span.end
    }

    // MARK: - The log's days

    /// A day the log has a row for. One that cost nothing is a recorded day too.
    private struct RecordedDay {
        let day: Date
        let cost: Double
    }

    private static func recordedDays(_ daily: [CLIDailySummary], now: Date, calendar: Calendar) -> [RecordedDay] {
        let today = calendar.startOfDay(for: now)
        return daily
            .map { RecordedDay(day: DayRekey.midpoint($0.day, calendar: calendar), cost: $0.totalCost) }
            .filter { $0.day <= today }
    }

    /// The counted days as one month's figure, dated when the log begins inside it.
    private static func figure(
        _ counted: [RecordedDay], month start: Date, log: [RecordedDay], calendar: Calendar
    ) -> CostMonth {
        let first = log.map(\.day).min()
        return CostMonth(
            start: start,
            cost: counted.reduce(0) { $0 + $1.cost },
            recordedFrom: isPartial(month: start, firstRecordedDay: first, calendar: calendar) ? first : nil
        )
    }
}
