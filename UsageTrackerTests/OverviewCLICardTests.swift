import XCTest
@testable import Omelette

/// Liquid-glass spec § Screens, "Overview", and Principle 4 (`Dashboard-Overview.dc.html`):
/// the CLI card's title, today's line, and its day spans as calendar days ending today: the
/// days its bars draw, and the thirty `ActivityCardRule` counts, so History's calendar gives
/// the same figure. Then the words of its months (spec 2026-12-23 features 4.5 § F2); their
/// dollars are `CostMonthRulesTests`.
final class OverviewCLICardTests: XCTestCase {
    private var calendar: Calendar { SessionFixture.calendar }
    /// Sunday 2026-09-06 11:20 UTC.
    private var now: Date { SessionFixture.now }

    private func day(_ offset: Int) -> Date {
        calendar.date(byAdding: .day, value: offset, to: calendar.startOfDay(for: now))!
    }

    private func daily(_ offset: Int, cost: Double) -> CLIDailySummary {
        CLIDailySummary(day: day(offset), totalCost: cost, totalTokens: 100,
                        tokens: TokenBreakdown(input: 100), turns: 1, byFamily: [:])
    }

    func testTheTitleNamesTheLogAndToday() {
        XCTAssertEqual(OverviewCopy.cliTitle(shortName: "Claude Code CLI"), "Claude Code CLI · today")
        XCTAssertEqual(OverviewCopy.cliTitle(shortName: nil), "CLI · today")
    }

    func testTodaysLineCountsTurnsAndTokens() {
        XCTAssertEqual(OverviewCopy.todayLine(turns: 4_221, tokens: 824_300_000), "4,221 turns · 824.3M tokens")
        XCTAssertEqual(OverviewCopy.todayLine(turns: 1, tokens: 950), "1 turn · 950 tokens")
        XCTAssertEqual(OverviewCopy.todayLine(turns: 0, tokens: 0), "0 turns · 0 tokens")
    }

    /// Spec 2026-12-23 UX pass § U5, S33: the rows write their dollars with `MoneyCopy`.
    func testTheCardsDollarsAreWrittenAsEveryOther() {
        let big = month(2026, 8, cost: 12_345.67)
        XCTAssertEqual(
            OverviewCopy.monthLines(sameDays: nil, past: [big], now: now, calendar: calendar).map(\.value), ["$12,346"]
        )
        XCTAssertEqual(
            OverviewCopy.modelLine(OverviewCLIRules.ModelRow(model: "Opus 4.5", tokens: 950, cost: 1_234.5)),
            "Opus 4.5 · 950 tokens · $1,234.50"
        )
    }

    func testTheFiguresAreLabelledAsTheMockupLabelsThem() {
        XCTAssertEqual(OverviewCopy.lastSevenDays, "Last 7 days")
        XCTAssertEqual(OverviewCopy.noCLIUsage, "No CLI usage recorded yet")
    }

    // MARK: - Months

    /// A month as `CostMonthRules` hands it over; `day` is where the log begins in it.
    private func month(_ year: Int, _ number: Int, cost: Double = 0, recordedFrom day: Int? = nil) -> CostMonth {
        func date(_ day: Int) -> Date {
            calendar.date(from: DateComponents(year: year, month: number, day: day))!
        }
        return CostMonth(start: date(1), cost: cost, recordedFrom: day.map(date))
    }

    /// The words around the name are English, so the name is.
    func testTheMonthSoFarIsNamedInEnglishOnAnyMac() {
        XCTAssertEqual(OverviewCopy.monthSoFar(month(2026, 12), calendar: calendar), "December so far")
        var german = calendar
        german.locale = Locale(identifier: "de_DE")
        XCTAssertEqual(OverviewCopy.monthSoFar(month(2027, 1), calendar: german), "January so far")
    }

    func testAMonthTheLogBeginsInSaysFromWhichDay() {
        XCTAssertEqual(OverviewCopy.recordedFrom(month(2026, 8, recordedFrom: 12), calendar: calendar), "from 12 Aug")
        XCTAssertNil(OverviewCopy.recordedFrom(month(2026, 8), calendar: calendar))
    }

    /// A month starts at its own calendar's midnight, which can be the day before where the
    /// Mac is.
    func testTheWordsNameTheCalendarsDayWhateverZoneTheMacIsIn() {
        for zone in ["America/Los_Angeles", "Pacific/Kiritimati"] {
            var there = calendar
            there.timeZone = TimeZone(identifier: zone)!
            let first = there.date(from: DateComponents(year: 2026, month: 12, day: 1))!
            let twelfth = there.date(from: DateComponents(year: 2026, month: 12, day: 12))!
            let december = CostMonth(start: first, cost: 0, recordedFrom: twelfth)
            XCTAssertEqual(OverviewCopy.monthSoFar(december, calendar: there), "December so far", zone)
            XCTAssertEqual(OverviewCopy.recordedFrom(december, calendar: there), "from 12 Dec", zone)
        }
    }

    /// The `day`th of December 2026, when the card is read.
    private func december(_ day: Int) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: 11))!
    }

    func testTheComparisonIsNamedAfterTheMonthBefore() {
        XCTAssertEqual(
            OverviewCopy.sameDaysLabel(month(2026, 11), now: december(23), calendar: calendar), "Same days of November"
        )
        XCTAssertEqual(
            OverviewCopy.sameDaysLabel(month(2026, 11), now: december(1), calendar: calendar), "Same day of November"
        )
    }

    private func comparison(_ thisMonth: Double, _ lastMonth: Double) -> CostMonthComparison {
        CostMonthComparison(thisMonth: month(2026, 12, cost: thisMonth), lastMonth: month(2026, 11, cost: lastMonth))
    }

    func testTheMonthsChangeReadsAsInsightsThisWeekVsLast() {
        func change(_ thisMonth: Double, _ lastMonth: Double) -> String? {
            OverviewCopy.monthChange(comparison(thisMonth, lastMonth), calendar: calendar)?.text
        }
        XCTAssertEqual(change(2_727.56, 2_199.10), "↑ 24%")
        XCTAssertEqual(change(2_727.56, 2_199.10),
                       InsightsCopy.weekDelta(WeekOverWeek(thisWeek: 2_727.56, lastWeek: 2_199.10)))
        XCTAssertEqual(change(50, 100), "↓ 50%")
        XCTAssertEqual(change(100.2, 100), "0%")
        XCTAssertNil(OverviewCopy.monthChange(nil, calendar: calendar))
    }

    /// The figure beside it counts today, and the change does not.
    func testTheChangeSaysItRunsThroughYesterday() {
        XCTAssertEqual(
            OverviewCopy.monthChange(comparison(2_727.56, 2_199.10), calendar: calendar),
            OverviewMonthChange(
                text: "↑ 24%",
                help: "December through yesterday, against November through the same day",
                accessibilityLabel: "↑ 24%, December through yesterday, against November through the same day"
            )
        )
    }

    func testTheSameDaysAreARowOfTheirNameAndDollars() {
        func lines(_ sameDays: CostMonth?) -> [OverviewMonthLine] {
            OverviewCopy.monthLines(sameDays: sameDays, now: december(23), calendar: calendar)
        }
        XCTAssertEqual(lines(month(2026, 11, cost: 2_199.10)),
                       [OverviewMonthLine(label: "Same days of November", note: nil, value: "$2,199.10")])
        XCTAssertEqual(lines(month(2026, 11, cost: 2_199.10, recordedFrom: 12)),
                       [OverviewMonthLine(label: "Same days of November", note: "from 12 Nov", value: "$2,199.10")])
        XCTAssertEqual(lines(nil), [])
    }

    func testThePastMonthsFollowTheSameDaysNewestFirst() {
        let past = [month(2026, 11, cost: 2_840.12), month(2026, 10, cost: 1_120), month(2026, 9, cost: 310.44, recordedFrom: 12)]
        let rows = [
            OverviewMonthLine(label: "November", note: nil, value: "$2,840.12"),
            OverviewMonthLine(label: "October", note: nil, value: "$1,120.00"),
            OverviewMonthLine(label: "September", note: "from 12 Sep", value: "$310.44"),
        ]
        XCTAssertEqual(
            OverviewCopy.monthLines(
                sameDays: month(2026, 11, cost: 2_199.10), past: past, now: december(23), calendar: calendar
            ),
            [OverviewMonthLine(label: "Same days of November", note: nil, value: "$2,199.10")] + rows
        )
        XCTAssertEqual(
            OverviewCopy.monthLines(sameDays: nil, past: past, now: december(23), calendar: calendar), rows
        )
    }

    // MARK: - Days

    func testTheLastSevenAndThirtyDaysAreCalendarDaysEndingToday() {
        // Tomorrow's row (a clock set back, a future-stamped log) is in neither total.
        let rows = [daily(1, cost: 32), daily(0, cost: 1), daily(-6, cost: 2), daily(-7, cost: 4),
                    daily(-29, cost: 8), daily(-30, cost: 16)]
        XCTAssertEqual(OverviewCLIRules.cost(daily: rows, lastDays: 7, now: now, calendar: calendar), 3)
        XCTAssertEqual(OverviewCLIRules.cost(daily: rows, lastDays: 30, now: now, calendar: calendar), 15)
    }

    func testThirtyDaysStartWhereTheActivityCalendarsThirtyDaysStart() {
        XCTAssertEqual(OverviewCLIRules.cutoff(lastDays: 30, now: now, calendar: calendar),
                       ActivityCardRule.cutoffs(now: now, calendar: calendar).thirty)
        XCTAssertEqual(OverviewCLIRules.cutoff(lastDays: 7, now: now, calendar: calendar), day(-6))
    }
}
