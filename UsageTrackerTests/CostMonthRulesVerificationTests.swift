import XCTest
@testable import Omelette

/// The months on the Overview's cost card (spec 2026-12-23 features 4.5 § F2), for two inputs
/// the rules' own tests do not reach: a month that is on record and costs nothing so far
/// (amendment A3, "both spans cost something"), and a calendar that is not the Gregorian one.
final class CostMonthRulesVerificationTests: XCTestCase {
    private func calendar(_ identifier: Calendar.Identifier, zone: String) -> Calendar {
        var c = Calendar(identifier: identifier)
        c.timeZone = TimeZone(identifier: zone)!
        c.locale = Locale(identifier: "en_GB")
        return c
    }

    private var utc: Calendar { calendar(.gregorian, zone: "UTC") }

    private func row(_ day: Date, _ cost: Double) -> CLIDailySummary {
        CLIDailySummary(day: day, totalCost: cost, totalTokens: 100,
                        tokens: TokenBreakdown(input: 100), turns: 1, byFamily: [:])
    }

    private func date(_ year: Int, _ month: Int, _ day: Int, hour: Int = 0, in calendar: Calendar) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour))!
    }

    /// A row for every day from `first` through `last`, at `calendar`'s midnights.
    private func everyDay(
        from first: Date, through last: Date, cost: Double, in calendar: Calendar
    ) -> [CLIDailySummary] {
        var rows: [CLIDailySummary] = []
        var day = first
        while day <= last {
            rows.append(row(day, cost))
            day = calendar.date(byAdding: .day, value: 1, to: day)!
        }
        return rows
    }

    /// A model without a price (new on the 1st, say) leaves this month its days and no dollars.
    /// The month before has both, so only the dollars can say there is nothing to compare:
    /// "↓ 100%" beside the $40 that today's priced model cost would be false on its face.
    func testAMonthSoFarUnpricedBeforeTodayShowsNoChangeRatherThanADropOfAHundredPercent() {
        let rows = everyDay(
            from: date(2026, 10, 1, in: utc), through: date(2026, 11, 30, in: utc), cost: 24, in: utc
        ) + everyDay(
            from: date(2026, 12, 1, in: utc), through: date(2026, 12, 22, in: utc), cost: 0, in: utc
        ) + [row(date(2026, 12, 23, in: utc), 40)]
        let now = date(2026, 12, 23, hour: 11, in: utc)

        XCTAssertEqual(CostMonthRules.monthToDate(daily: rows, now: now, calendar: utc).cost, 40)
        XCTAssertNil(OverviewCopy.monthChange(
            CostMonthRules.wholeDayComparison(daily: rows, now: now, calendar: utc), calendar: utc
        ))
    }

    /// The card's months are the calendar's, and so are their names. 23 December 2026 is 2 Dey
    /// 1405 in the Persian calendar, whose months start around the 22nd of a Gregorian one.
    func testAPersianCalendarsCardIsCutAndNamedByItsOwnMonths() {
        let persian = calendar(.persian, zone: "Asia/Tehran")
        let gregorian = calendar(.gregorian, zone: "Asia/Tehran")
        let us = Locale(identifier: "en_US")
        let now = date(2026, 12, 23, hour: 11, in: gregorian)
        // A dollar a day from 13 Mehr (5 October).
        let rows = everyDay(
            from: date(2026, 10, 5, in: gregorian), through: date(2026, 12, 23, in: gregorian),
            cost: 1, in: gregorian
        )

        let month = CostMonthRules.monthToDate(daily: rows, now: now, calendar: persian)
        XCTAssertEqual(month.cost, 2)
        XCTAssertEqual(OverviewCopy.monthSoFar(month, calendar: persian), "Dey so far")

        let lines = OverviewCopy.monthLines(
            sameDays: CostMonthRules.sameDaysOfPreviousMonth(daily: rows, now: now, calendar: persian),
            past: CostMonthRules.pastMonths(daily: rows, now: now, calendar: persian),
            now: now, calendar: persian, locale: us
        )
        XCTAssertEqual(lines, [
            OverviewMonthLine(label: "Same days of Azar", note: nil, value: "$2.00"),
            OverviewMonthLine(label: "Azar", note: nil, value: "$30.00"),
            OverviewMonthLine(label: "Aban", note: nil, value: "$30.00"),
            OverviewMonthLine(label: "Mehr", note: "from 13 Mehr", value: "$18.00"),
        ])
    }
}
