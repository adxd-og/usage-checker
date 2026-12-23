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

/// This month and the one before it over the same whole days, each from its first day through
/// yesterday's number: what the card's change is worded from.
struct CostMonthComparison: Equatable, Sendable {
    let thisMonth: CostMonth
    let lastMonth: CostMonth
}

/// The calendar months on the Overview's cost card (spec 2026-12-23 features 4.5 § F2), summed
/// from the log's daily rows. Pure: the clock and the calendar come in as arguments.
///
/// A row counts on the date it was keyed as (`DayRekey.midpoint`): a day older than a month
/// keeps the midnight of the zone it was read in until a relaunch, and after a flight west
/// that midnight falls on the evening before; the midpoint holds for zones less than twelve
/// hours apart. A row dated after today (a clock set back, a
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

    /// The month before, from its first day through the day of the month today is. A shorter
    /// month ends first: on 31 March the whole of February is counted. nil when the log has
    /// none of those days, or only days that cost nothing.
    static func sameDaysOfPreviousMonth(daily: [CLIDailySummary], now: Date, calendar: Calendar) -> CostMonth? {
        monthSpan(
            back: 1,
            throughDay: calendar.component(.day, from: now),
            log: recordedDays(daily, now: now, calendar: calendar),
            now: now,
            calendar: calendar
        )?.month
    }

    /// This month against the one before it, over whole days: today is not over, and a change
    /// that counted it would read as a drop every morning, most of all early in a month.
    ///
    /// nil where the two are not alike: on the first, when no day is over; when the month
    /// before is too short for it (as on 31 March); when the log begins among that month's
    /// days; when either side cost nothing; and when the log holds fewer than four fifths as
    /// many of that month's days as of this one's. The last is for a log one old chat begins
    /// long before its days are all there: a day without a row may be a day without spend or
    /// one the log does not hold, and nothing tells the two apart.
    static func wholeDayComparison(
        daily: [CLIDailySummary], now: Date, calendar: Calendar
    ) -> CostMonthComparison? {
        let lastWholeDay = calendar.component(.day, from: now) - 1
        let log = recordedDays(daily, now: now, calendar: calendar)
        guard lastWholeDay > 0,
              let later = monthSpan(back: 0, throughDay: lastWholeDay, log: log, now: now, calendar: calendar),
              let earlier = monthSpan(back: 1, throughDay: lastWholeDay, log: log, now: now, calendar: calendar),
              calendar.range(of: .day, in: .month, for: earlier.month.start)?.contains(lastWholeDay) == true,
              !earlier.month.isPartial,
              earlier.recordedDays * 5 >= later.recordedDays * 4
        else { return nil }
        return CostMonthComparison(thisMonth: later.month, lastMonth: earlier.month)
    }

    /// How many months before this one the card lists.
    static let pastMonthCount = 3

    /// The last `count` months before this one, newest first. One the log has no row for, or
    /// only rows that cost nothing, is left out, and no older one takes its place.
    static func pastMonths(
        count: Int = pastMonthCount, daily: [CLIDailySummary], now: Date, calendar: Calendar
    ) -> [CostMonth] {
        let recorded = recordedDays(daily, now: now, calendar: calendar)
        return stride(from: 1, through: count, by: 1).compactMap { back in
            monthSpan(back: back, throughDay: .max, log: recorded, now: now, calendar: calendar)?.month
        }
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

    /// Some of one month's days, as the log holds them.
    private struct MonthSpan {
        let month: CostMonth
        /// How many of the days have a row. Two rows of one day, keyed in two zones, are one.
        let recordedDays: Int
    }

    /// The month `back` months before this one (0 for this one), through its day `lastDay`
    /// (`.max` for all of it). Counted back from this month's first day, which every month
    /// has. nil when the log has no row there, or only rows that cost nothing: "$0.00" would
    /// read as nothing spent.
    private static func monthSpan(
        back: Int, throughDay lastDay: Int, log: [RecordedDay], now: Date, calendar: Calendar
    ) -> MonthSpan? {
        guard let thisMonth = calendar.dateInterval(of: .month, for: now),
              let moment = calendar.date(byAdding: .month, value: -back, to: thisMonth.start),
              let span = calendar.dateInterval(of: .month, for: moment)
        else { return nil }
        let counted = log.filter {
            $0.day >= span.start && $0.day < span.end && calendar.component(.day, from: $0.day) <= lastDay
        }
        let month = figure(counted, month: span.start, log: log, calendar: calendar)
        guard month.cost > 0 else { return nil }
        return MonthSpan(month: month, recordedDays: Set(counted.map(\.day)).count)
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
