import XCTest
@testable import Omelette

/// The calendar months on the Overview's cost card (spec 2026-12-23 features 4.5 § F2),
/// summed from a log's daily rows, and which of them the log covers only in part. Each row
/// costs a power of two, so a sum says which rows are in it.
final class CostMonthRulesTests: XCTestCase {
    private var utc: Calendar { calendar("UTC") }
    private var berlin: Calendar { calendar("Europe/Berlin") }
    private var newYork: Calendar { calendar("America/New_York") }
    /// Wednesday 2026-12-23 11:00 UTC.
    private var now: Date { date(2026, 12, 23, hour: 11) }

    private func calendar(_ zone: String) -> Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: zone)!
        c.locale = Locale(identifier: "en_GB")
        return c
    }

    private func date(_ year: Int, _ month: Int, _ day: Int, hour: Int = 0, in calendar: Calendar? = nil) -> Date {
        (calendar ?? utc).date(from: DateComponents(year: year, month: month, day: day, hour: hour))!
    }

    private func row(_ day: Date, _ cost: Double) -> CLIDailySummary {
        CLIDailySummary(day: day, totalCost: cost, totalTokens: 100,
                        tokens: TokenBreakdown(input: 100), turns: 1, byFamily: [:])
    }

    // MARK: - The month so far

    func testTheMonthSoFarRunsFromTheFirstThroughToday() {
        let rows = [row(date(2026, 11, 30), 1), row(date(2026, 12, 1), 2), row(date(2026, 12, 23), 4)]
        XCTAssertEqual(
            CostMonthRules.monthToDate(daily: rows, now: now, calendar: utc),
            CostMonth(start: date(2026, 12, 1), cost: 6, recordedFrom: nil)
        )
    }

    func testOnTheFirstTheMonthSoFarIsToday() {
        let rows = [row(date(2026, 11, 30), 1), row(date(2026, 12, 1), 2)]
        XCTAssertEqual(
            CostMonthRules.monthToDate(daily: rows, now: date(2026, 12, 1, hour: 9), calendar: utc),
            CostMonth(start: date(2026, 12, 1), cost: 2, recordedFrom: nil)
        )
    }

    func testAnEmptyLogHasAMonthSoFarOfNothing() {
        XCTAssertEqual(
            CostMonthRules.monthToDate(daily: [], now: now, calendar: utc),
            CostMonth(start: date(2026, 12, 1), cost: 0, recordedFrom: nil)
        )
    }

    /// A clock set back, or a future-stamped log: the row is not spend yet, and the log does
    /// not begin with it.
    func testARowDatedAfterTodayCountsNowhere() {
        let ahead = [row(date(2026, 12, 24), 8), row(date(2027, 1, 1), 16)]
        XCTAssertEqual(
            CostMonthRules.monthToDate(daily: [row(date(2026, 12, 1), 2)] + ahead, now: now, calendar: utc),
            CostMonth(start: date(2026, 12, 1), cost: 2, recordedFrom: nil)
        )
        XCTAssertEqual(
            CostMonthRules.monthToDate(daily: ahead, now: now, calendar: utc),
            CostMonth(start: date(2026, 12, 1), cost: 0, recordedFrom: nil)
        )
    }

    /// A day older than a month keeps the midnight it was keyed at until a relaunch. Berlin's
    /// is the evening before in New York: read as a moment, 1 December would leave its month.
    func testDaysKeyedInBerlinKeepTheirDatesAfterAFlightWest() {
        let rows = [row(date(2026, 11, 30, in: berlin), 1), row(date(2026, 12, 1, in: berlin), 2),
                    row(date(2026, 12, 22, in: berlin), 4)]
        XCTAssertEqual(
            CostMonthRules.monthToDate(daily: rows, now: now, calendar: newYork),
            CostMonth(start: date(2026, 12, 1, in: newYork), cost: 6, recordedFrom: nil)
        )
        let begun = [row(date(2026, 12, 12, in: berlin), 8)]
        XCTAssertEqual(
            CostMonthRules.monthToDate(daily: begun, now: now, calendar: newYork).recordedFrom,
            date(2026, 12, 12, in: newYork)
        )
    }

    func testDaysKeyedInNewYorkKeepTheirDatesAfterAFlightEast() {
        let rows = [row(date(2026, 11, 30, in: newYork), 1), row(date(2026, 12, 1, in: newYork), 2),
                    row(date(2026, 12, 22, in: newYork), 4)]
        XCTAssertEqual(
            CostMonthRules.monthToDate(daily: rows, now: now, calendar: berlin),
            CostMonth(start: date(2026, 12, 1, in: berlin), cost: 6, recordedFrom: nil)
        )
        let begun = [row(date(2026, 12, 12, in: newYork), 8)]
        XCTAssertEqual(
            CostMonthRules.monthToDate(daily: begun, now: now, calendar: berlin).recordedFrom,
            date(2026, 12, 12, in: berlin)
        )
    }

    /// New York's December begins five hours after UTC's.
    func testTheMonthTurnsAtTheCalendarsOwnMidnight() {
        let rows = [row(date(2026, 10, 31, in: newYork), 1), row(date(2026, 11, 30, in: newYork), 2),
                    row(date(2026, 12, 1, in: newYork), 4)]
        let midnight = date(2026, 12, 1, in: newYork)
        XCTAssertEqual(
            CostMonthRules.monthToDate(daily: rows, now: midnight - 1, calendar: newYork),
            CostMonth(start: date(2026, 11, 1, in: newYork), cost: 2, recordedFrom: nil)
        )
        XCTAssertEqual(
            CostMonthRules.monthToDate(daily: rows, now: midnight + 1, calendar: newYork),
            CostMonth(start: midnight, cost: 4, recordedFrom: nil)
        )
    }

    /// 29 March 2026 has 23 hours in Berlin and 25 October has 25: each is one day, and
    /// today when it is.
    func testTheDayTheClocksChangeIsOneDayOfItsMonth() {
        let march = [row(date(2026, 3, 1, in: berlin), 1), row(date(2026, 3, 28, in: berlin), 2),
                     row(date(2026, 3, 29, in: berlin), 4), row(date(2026, 3, 30, in: berlin), 8)]
        XCTAssertEqual(
            CostMonthRules.monthToDate(daily: march, now: date(2026, 3, 29, hour: 12, in: berlin), calendar: berlin),
            CostMonth(start: date(2026, 3, 1, in: berlin), cost: 7, recordedFrom: nil)
        )
        let october = [row(date(2026, 10, 1, in: berlin), 1), row(date(2026, 10, 24, in: berlin), 2),
                       row(date(2026, 10, 25, in: berlin), 4), row(date(2026, 10, 26, in: berlin), 8)]
        XCTAssertEqual(
            CostMonthRules.monthToDate(daily: october, now: date(2026, 10, 25, hour: 23, in: berlin), calendar: berlin),
            CostMonth(start: date(2026, 10, 1, in: berlin), cost: 7, recordedFrom: nil)
        )
    }

    // MARK: - A month the log covers in part

    /// The log's first day is its earliest row, in whatever order the rows come and whatever
    /// that day cost: a model without a price is still a day on record.
    func testTheMonthTheLogBeginsInIsDatedFromItsFirstDay() {
        let rows = [row(date(2026, 12, 20), 2), row(date(2026, 12, 12), 0)]
        let month = CostMonthRules.monthToDate(daily: rows, now: now, calendar: utc)
        XCTAssertEqual(month, CostMonth(start: date(2026, 12, 1), cost: 2, recordedFrom: date(2026, 12, 12)))
        XCTAssertTrue(month.isPartial)
    }

    func testALogThatBeginsOnTheFirstCoversTheWholeMonth() {
        let month = CostMonthRules.monthToDate(daily: [row(date(2026, 12, 1), 2)], now: now, calendar: utc)
        XCTAssertNil(month.recordedFrom)
        XCTAssertFalse(month.isPartial)
    }

    func testOnlyTheMonthTheLogBeginsInIsPartial() {
        func isPartial(_ firstRecordedDay: Date?) -> Bool {
            // Any moment of the month names it.
            CostMonthRules.isPartial(month: date(2026, 11, 17, hour: 5), firstRecordedDay: firstRecordedDay, calendar: utc)
        }
        XCTAssertTrue(isPartial(date(2026, 11, 2)))
        XCTAssertTrue(isPartial(date(2026, 11, 30)))
        XCTAssertFalse(isPartial(date(2026, 11, 1)), "begun on the first, the month is whole")
        XCTAssertFalse(isPartial(date(2026, 10, 31)), "begun before it, the month is whole")
        XCTAssertFalse(isPartial(date(2026, 12, 1)), "begun after it, the month is not in the log at all")
        XCTAssertFalse(isPartial(nil))
    }
}
