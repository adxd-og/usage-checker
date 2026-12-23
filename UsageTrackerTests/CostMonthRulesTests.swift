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

    // MARK: - The same days of the month before

    func testTheSameDaysOfTheMonthBeforeStopAtTodaysDay() {
        let rows = [row(date(2026, 10, 31), 1), row(date(2026, 11, 1), 2), row(date(2026, 11, 23), 4),
                    row(date(2026, 11, 24), 8), row(date(2026, 12, 1), 16)]
        XCTAssertEqual(
            CostMonthRules.sameDaysOfPreviousMonth(daily: rows, now: now, calendar: utc),
            CostMonth(start: date(2026, 11, 1), cost: 6, recordedFrom: nil)
        )
    }

    /// 31 March has no 31 February to stop at: the whole of February is counted, leap day
    /// included, and nothing of March.
    func testTheEndOfALongMonthIsComparedWithTheWholeShorterOne() {
        let rows = [row(date(2026, 1, 31), 1), row(date(2026, 2, 1), 2), row(date(2026, 2, 28), 4), row(date(2026, 3, 1), 8)]
        func february(on day: Int) -> CostMonth? {
            CostMonthRules.sameDaysOfPreviousMonth(daily: rows, now: date(2026, 3, day, hour: 11), calendar: utc)
        }
        let whole = CostMonth(start: date(2026, 2, 1), cost: 6, recordedFrom: nil)
        XCTAssertEqual(february(on: 31), whole)
        XCTAssertEqual(february(on: 29), whole)
        XCTAssertEqual(february(on: 27)?.cost, 2)

        let leap = [row(date(2028, 1, 31), 1), row(date(2028, 2, 1), 2), row(date(2028, 2, 29), 4)]
        XCTAssertEqual(CostMonthRules.sameDaysOfPreviousMonth(daily: leap, now: date(2028, 3, 31), calendar: utc)?.cost, 6)
        XCTAssertEqual(CostMonthRules.sameDaysOfPreviousMonth(daily: leap, now: date(2028, 3, 28), calendar: utc)?.cost, 2)
    }

    func testJanuaryIsComparedWithTheDecemberBeforeIt() {
        let rows = [row(date(2026, 1, 15), 1), row(date(2026, 12, 1), 2), row(date(2026, 12, 15), 4),
                    row(date(2026, 12, 16), 8), row(date(2027, 1, 1), 16)]
        XCTAssertEqual(
            CostMonthRules.sameDaysOfPreviousMonth(daily: rows, now: date(2027, 1, 15, hour: 11), calendar: utc),
            CostMonth(start: date(2026, 12, 1), cost: 6, recordedFrom: nil)
        )
    }

    func testOnTheFirstTheComparisonIsOneDay() {
        let rows = [row(date(2026, 10, 31), 1), row(date(2026, 11, 1), 2), row(date(2026, 11, 2), 4)]
        XCTAssertEqual(
            CostMonthRules.sameDaysOfPreviousMonth(daily: rows, now: date(2026, 12, 1, hour: 9), calendar: utc),
            CostMonth(start: date(2026, 11, 1), cost: 2, recordedFrom: nil)
        )
    }

    /// $0.00 would read as "nothing spent", and the app cannot tell that from "not recorded".
    func testSameDaysWithNothingRecordedAreNoFigure() {
        func sameDays(_ rows: [CLIDailySummary]) -> CostMonth? {
            CostMonthRules.sameDaysOfPreviousMonth(daily: rows, now: now, calendar: utc)
        }
        XCTAssertNil(sameDays([]))
        XCTAssertNil(sameDays([row(date(2026, 11, 24), 1), row(date(2026, 12, 1), 2)]), "the log begins after them")
        XCTAssertNil(sameDays([row(date(2026, 10, 5), 1), row(date(2026, 12, 1), 2)]), "a month without a row")
    }

    func testSameDaysTheLogBeginsAmongAreDatedFromItsFirstDay() {
        let rows = [row(date(2026, 11, 12), 2), row(date(2026, 11, 23), 4), row(date(2026, 11, 24), 8)]
        let sameDays = CostMonthRules.sameDaysOfPreviousMonth(daily: rows, now: now, calendar: utc)
        XCTAssertEqual(sameDays, CostMonth(start: date(2026, 11, 1), cost: 6, recordedFrom: date(2026, 11, 12)))
        XCTAssertEqual(sameDays?.isPartial, true)
    }

    /// Asked on the 23-hour day in March and on the day after the 25-hour one in October.
    func testAClockChangeMovesNoDayOutOfTheComparison() {
        let spring = [row(date(2026, 1, 31, in: berlin), 1), row(date(2026, 2, 1, in: berlin), 2),
                      row(date(2026, 2, 28, in: berlin), 4), row(date(2026, 3, 1, in: berlin), 8)]
        XCTAssertEqual(
            CostMonthRules.sameDaysOfPreviousMonth(
                daily: spring, now: date(2026, 3, 29, hour: 12, in: berlin), calendar: berlin
            ),
            CostMonth(start: date(2026, 2, 1, in: berlin), cost: 6, recordedFrom: nil)
        )
        let autumn = [row(date(2026, 8, 31, in: berlin), 1), row(date(2026, 9, 26, in: berlin), 2),
                      row(date(2026, 9, 27, in: berlin), 4)]
        XCTAssertEqual(
            CostMonthRules.sameDaysOfPreviousMonth(
                daily: autumn, now: date(2026, 10, 26, hour: 12, in: berlin), calendar: berlin
            ),
            CostMonth(start: date(2026, 9, 1, in: berlin), cost: 2, recordedFrom: nil)
        )
    }

    /// A model without a price leaves days and no dollars. "$0.00" would read as free days.
    func testSameDaysThatCostNothingAreNoFigureEither() {
        let unpriced = [row(date(2026, 11, 10), 0), row(date(2026, 11, 20), 0)]
        XCTAssertNil(CostMonthRules.sameDaysOfPreviousMonth(daily: unpriced, now: now, calendar: utc))
        let priced = unpriced + [row(date(2026, 11, 21), 3)]
        XCTAssertEqual(CostMonthRules.sameDaysOfPreviousMonth(daily: priced, now: now, calendar: utc)?.cost, 3)
    }

    // MARK: - The change, over whole days

    /// A row for every day from `first` through `last`, each of the same cost.
    private func everyDay(
        from first: Date, through last: Date, cost: Double = 1, in calendar: Calendar? = nil
    ) -> [CLIDailySummary] {
        var rows: [CLIDailySummary] = []
        var day = first
        while day <= last {
            rows.append(row(day, cost))
            day = (calendar ?? utc).date(byAdding: .day, value: 1, to: day)!
        }
        return rows
    }

    /// The dollars the card's change compares, this month's first; nil where it shows none.
    private func costs(_ rows: [CLIDailySummary], at now: Date, in calendar: Calendar? = nil) -> [Double]? {
        CostMonthRules.wholeDayComparison(daily: rows, now: now, calendar: calendar ?? utc)
            .map { [$0.thisMonth.cost, $0.lastMonth.cost] }
    }

    func testTheChangeComparesTheDaysThroughYesterday() {
        let rows = [row(date(2026, 11, 1), 1), row(date(2026, 11, 22), 2), row(date(2026, 11, 23), 4),
                    row(date(2026, 12, 1), 8), row(date(2026, 12, 22), 16), row(date(2026, 12, 23), 32)]
        XCTAssertEqual(
            CostMonthRules.wholeDayComparison(daily: rows, now: now, calendar: utc),
            CostMonthComparison(
                thisMonth: CostMonth(start: date(2026, 12, 1), cost: 24, recordedFrom: nil),
                lastMonth: CostMonth(start: date(2026, 11, 1), cost: 3, recordedFrom: nil)
            )
        )
    }

    /// $24 a day, read at ten in the morning with $10 of it spent so far.
    func testASteadySpenderSeesNoFalseDropInTheFirstDaysOfAMonth() {
        func costsOn(_ day: Int) -> [Double]? {
            let whole = Array(everyDay(from: date(2026, 10, 1), through: date(2026, 12, day), cost: 24).dropLast())
            return costs(whole + [row(date(2026, 12, day), 10)], at: date(2026, 12, day, hour: 10))
        }
        XCTAssertNil(costsOn(1), "no day of December is over")
        XCTAssertEqual(costsOn(2), [24, 24])
        XCTAssertEqual(costsOn(3), [48, 48])
        XCTAssertEqual(costsOn(4), [72, 72])
    }

    /// February has no 29th or 30th to set against March's. November has a 30th for the last
    /// day of December.
    func testThereIsNoChangeAgainstAMonthTooShortForIt() {
        let year = everyDay(from: date(2026, 1, 1), through: date(2026, 12, 31))
        XCTAssertEqual(costs(year, at: date(2026, 3, 29, hour: 11)), [28, 28])
        XCTAssertNil(costs(year, at: date(2026, 3, 30, hour: 11)))
        XCTAssertNil(costs(year, at: date(2026, 3, 31, hour: 11)))
        XCTAssertEqual(costs(year, at: date(2026, 12, 31, hour: 11)), [30, 30])

        let leap = everyDay(from: date(2028, 1, 1), through: date(2028, 3, 31))
        XCTAssertEqual(costs(leap, at: date(2028, 3, 30, hour: 11)), [29, 29])
        XCTAssertNil(costs(leap, at: date(2028, 3, 31, hour: 11)))
    }

    /// One old chat begins this log in May, and its days are only really there from 10 August.
    /// Neither July nor August is the month it begins in, so nothing else says they are short.
    func testThereIsNoChangeAgainstAMonthThatIsOnlyPartlyOnRecord() {
        let september = date(2026, 9, 23, hour: 11)
        let august = date(2026, 8, 20, hour: 11)
        let holes = [row(date(2026, 5, 29), 1), row(date(2026, 7, 9), 1)]
            + everyDay(from: date(2026, 8, 10), through: date(2026, 9, 23))
        XCTAssertNil(costs(holes, at: september), "13 of the 22 days of August are there")
        XCTAssertNil(costs(holes, at: august), "1 of the 19 days of July is there")
        XCTAssertEqual(
            CostMonthRules.sameDaysOfPreviousMonth(daily: holes, now: september, calendar: utc),
            CostMonth(start: date(2026, 8, 1), cost: 14, recordedFrom: nil),
            "what is on record is still a row"
        )

        let steady = everyDay(from: date(2026, 5, 29), through: date(2026, 9, 23))
        XCTAssertEqual(costs(steady, at: september), [22, 22])
        XCTAssertEqual(costs(steady, at: august), [19, 19])
    }

    /// A day that cost nothing is a day on record. Two rows of one day, keyed in two zones,
    /// are one day.
    func testTheChangeNeedsFourRecordedDaysOfLastMonthForEveryFiveOfThisOne() {
        let december = everyDay(from: date(2026, 12, 1), through: date(2026, 12, 22))
        func november(_ days: Int) -> [CLIDailySummary] {
            [row(date(2026, 10, 31), 1)] + everyDay(from: date(2026, 11, 1), through: date(2026, 11, days))
        }
        XCTAssertEqual(costs(november(18) + december, at: now), [22, 18])
        XCTAssertNil(costs(november(17) + december, at: now))
        XCTAssertEqual(costs(november(17) + [row(date(2026, 11, 18), 0)] + december, at: now), [22, 17])
        XCTAssertNil(costs(november(17) + [row(date(2026, 11, 17, hour: 1), 1)] + december, at: now))

        let sixth = date(2026, 12, 6, hour: 11)
        XCTAssertEqual(costs(november(4) + december, at: sixth), [5, 4])
        XCTAssertNil(costs(november(3) + december, at: sixth))
    }

    func testThereIsNoChangeAgainstAMonthTheLogBeginsIn() {
        func costsOfALogBegun(on day: Int) -> [Double]? {
            costs(everyDay(from: date(2026, 11, day), through: date(2026, 12, 23)), at: now)
        }
        XCTAssertNil(costsOfALogBegun(on: 3), "20 of 22 days would be enough, but the first two are not in the log")
        XCTAssertEqual(costsOfALogBegun(on: 1), [22, 22])
    }

    func testThereIsNoChangeAgainstDaysThatCostNothing() {
        let unpriced = everyDay(from: date(2026, 10, 1), through: date(2026, 11, 30), cost: 0)
        let december = everyDay(from: date(2026, 12, 1), through: date(2026, 12, 23))
        XCTAssertNil(costs(unpriced + december, at: now))
        XCTAssertNil(costs(december, at: now))
        XCTAssertNil(costs([], at: now))
    }

    /// Back from five days away with $40 spent today: "↓ 100%" beside "$40.00" would be false
    /// on its face, and a day without a row may be one the log does not hold.
    func testAMonthWithNothingOnRecordBeforeTodayHasNoChange() {
        let november = everyDay(from: date(2026, 11, 1), through: date(2026, 11, 30))
        XCTAssertNil(costs(november + [row(date(2026, 12, 6), 40)], at: date(2026, 12, 6, hour: 11)))
    }

    /// A day is over at New York's midnight, five hours after UTC's.
    func testYesterdayAndTheSameDaysTurnAtTheCalendarsOwnMidnight() {
        let rows = everyDay(
            from: date(2026, 10, 1, in: newYork), through: date(2026, 12, 23, in: newYork), in: newYork
        )
        let twentyThird = date(2026, 12, 23, in: newYork)
        XCTAssertEqual(costs(rows, at: twentyThird - 1, in: newYork), [21, 21])
        XCTAssertEqual(costs(rows, at: twentyThird + 1, in: newYork), [22, 22])

        func sameDays(_ now: Date) -> CostMonth? {
            CostMonthRules.sameDaysOfPreviousMonth(daily: rows, now: now, calendar: newYork)
        }
        let first = date(2026, 12, 1, in: newYork)
        XCTAssertEqual(sameDays(first - 1), CostMonth(start: date(2026, 10, 1, in: newYork), cost: 30, recordedFrom: nil))
        XCTAssertEqual(sameDays(first + 1), CostMonth(start: date(2026, 11, 1, in: newYork), cost: 1, recordedFrom: nil))
        XCTAssertEqual(costs(rows, at: first - 1, in: newYork), [29, 29])
        XCTAssertNil(costs(rows, at: first + 1, in: newYork))
    }

    // MARK: - The months before

    func testThePastMonthsAreTheLastThreeWholeOnesNewestFirst() {
        let rows = [row(date(2026, 8, 31), 1), row(date(2026, 9, 1), 2), row(date(2026, 9, 30), 4),
                    row(date(2026, 10, 15), 8), row(date(2026, 11, 1), 16), row(date(2026, 11, 30), 32),
                    row(date(2026, 12, 1), 64)]
        XCTAssertEqual(CostMonthRules.pastMonthCount, 3)
        XCTAssertEqual(CostMonthRules.pastMonths(daily: rows, now: now, calendar: utc), [
            CostMonth(start: date(2026, 11, 1), cost: 48, recordedFrom: nil),
            CostMonth(start: date(2026, 10, 1), cost: 8, recordedFrom: nil),
            CostMonth(start: date(2026, 9, 1), cost: 6, recordedFrom: nil),
        ])
    }

    func testAMonthWithNothingRecordedIsLeftOutAndNoOlderOneTakesItsPlace() {
        let rows = [row(date(2026, 8, 31), 1), row(date(2026, 9, 10), 2), row(date(2026, 11, 10), 4)]
        XCTAssertEqual(CostMonthRules.pastMonths(daily: rows, now: now, calendar: utc), [
            CostMonth(start: date(2026, 11, 1), cost: 4, recordedFrom: nil),
            CostMonth(start: date(2026, 9, 1), cost: 2, recordedFrom: nil),
        ])
    }

    func testThePastMonthTheLogBeginsInIsDatedFromItsFirstDay() {
        let rows = [row(date(2026, 10, 12), 2), row(date(2026, 11, 1), 4)]
        XCTAssertEqual(CostMonthRules.pastMonths(daily: rows, now: now, calendar: utc), [
            CostMonth(start: date(2026, 11, 1), cost: 4, recordedFrom: nil),
            CostMonth(start: date(2026, 10, 1), cost: 2, recordedFrom: date(2026, 10, 12)),
        ])
    }

    func testALogThatBeginsThisMonthHasNoPastMonths() {
        XCTAssertEqual(CostMonthRules.pastMonths(daily: [row(date(2026, 12, 12), 2)], now: now, calendar: utc), [])
        XCTAssertEqual(CostMonthRules.pastMonths(daily: [], now: now, calendar: utc), [])
    }

    func testJanuaryListsTheMonthsOfTheYearBefore() {
        let rows = [row(date(2026, 9, 30), 1), row(date(2026, 10, 1), 2), row(date(2026, 11, 1), 4),
                    row(date(2026, 12, 31), 8), row(date(2027, 1, 2), 16)]
        XCTAssertEqual(CostMonthRules.pastMonths(daily: rows, now: date(2027, 1, 15, hour: 11), calendar: utc), [
            CostMonth(start: date(2026, 12, 1), cost: 8, recordedFrom: nil),
            CostMonth(start: date(2026, 11, 1), cost: 4, recordedFrom: nil),
            CostMonth(start: date(2026, 10, 1), cost: 2, recordedFrom: nil),
        ])
    }

    func testOnTheFirstTheMonthThatEndedYesterdayLeadsThePastOnes() {
        let rows = [row(date(2026, 8, 31), 1), row(date(2026, 11, 30), 2), row(date(2026, 12, 1), 4)]
        XCTAssertEqual(
            CostMonthRules.pastMonths(daily: rows, now: date(2026, 12, 1, hour: 9), calendar: utc),
            [CostMonth(start: date(2026, 11, 1), cost: 2, recordedFrom: nil)]
        )
    }

    /// The aggregators keep a day for 366 × 24 hours, so on 23 December 2026 a log in daily
    /// use begins on 22 December 2025. A dollar a day: each whole month costs its length.
    func testAYearOfTheLogIsElevenWholeMonthsAndOneFromTheFirstDayItStillHolds() {
        let first = date(2025, 12, 22)
        let rows = (0 ... 366).map { row(utc.date(byAdding: .day, value: $0, to: first)!, 1) }
        XCTAssertEqual(rows.last?.day, date(2026, 12, 23))

        let year = CostMonthRules.pastMonths(count: 12, daily: rows, now: now, calendar: utc)
        XCTAssertEqual(year.map(\.cost), [30, 31, 30, 31, 31, 30, 31, 30, 31, 28, 31, 10])
        XCTAssertTrue(year.prefix(11).allSatisfy { !$0.isPartial })
        XCTAssertEqual(year.last, CostMonth(start: date(2025, 12, 1), cost: 10, recordedFrom: first))

        XCTAssertEqual(CostMonthRules.pastMonths(count: 13, daily: rows, now: now, calendar: utc), year,
                       "the thirteenth month back is not in the log")
        XCTAssertEqual(CostMonthRules.pastMonths(daily: rows, now: now, calendar: utc), Array(year.prefix(3)))
    }

    func testACountOfNoMonthsListsNone() {
        let rows = [row(date(2026, 11, 1), 1)]
        XCTAssertEqual(CostMonthRules.pastMonths(count: 0, daily: rows, now: now, calendar: utc), [])
        XCTAssertEqual(CostMonthRules.pastMonths(count: -1, daily: rows, now: now, calendar: utc), [])
    }

    /// A model without a price leaves days and no dollars. "$0.00" would read as a free month.
    func testAPastMonthThatCostNothingIsLeftOut() {
        let rows = [row(date(2026, 10, 1), 2), row(date(2026, 11, 10), 0), row(date(2026, 11, 20), 0)]
        XCTAssertEqual(CostMonthRules.pastMonths(daily: rows, now: now, calendar: utc),
                       [CostMonth(start: date(2026, 10, 1), cost: 2, recordedFrom: nil)])
    }

    /// November is a past month once New York's midnight has gone by, not UTC's.
    func testThePastMonthsTurnAtTheCalendarsOwnMidnight() {
        let rows = [row(date(2026, 7, 31, in: newYork), 1), row(date(2026, 8, 15, in: newYork), 2),
                    row(date(2026, 9, 15, in: newYork), 4), row(date(2026, 10, 15, in: newYork), 8),
                    row(date(2026, 11, 15, in: newYork), 16)]
        func dollars(at now: Date) -> [Double] {
            CostMonthRules.pastMonths(daily: rows, now: now, calendar: newYork).map(\.cost)
        }
        let midnight = date(2026, 12, 1, in: newYork)
        XCTAssertEqual(dollars(at: midnight - 1), [8, 4, 2])
        XCTAssertEqual(dollars(at: midnight + 1), [16, 8, 4])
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
