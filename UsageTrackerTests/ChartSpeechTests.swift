import XCTest
@testable import Omelette

/// Spec 2026-12-23 UX pass § U6, S11: "each chart has a label and a descriptor built from its tooltip
/// rules". A chart under a header does not say the header again.
final class ChartSpeechTests: XCTestCase {
    private let calendar = SessionFixture.calendar
    private let locale = SessionFixture.locale
    /// Sunday 6 September 2026, 11:20 UTC.
    private let now = SessionFixture.now
    /// Wednesday 2 September 2026, 00:00 UTC.
    private let wednesday = Date(timeIntervalSince1970: 1_788_307_200)

    private var days: [HistoryDay] {
        [
            HistoryDay(
                day: wednesday, cost: 1_352.28, tokens: 1_871_300_000, turns: 6_889,
                breakdown: SessionFixture.tokens(input: 216_000, output: 3_400_000, cacheRead: 1_867_684_000)
            ),
            HistoryDay(day: wednesday.addingTimeInterval(86_400), cost: 40, tokens: 2_000_000, turns: 1, breakdown: .zero),
        ]
    }

    func testTheCostChartSaysItsHighestDayAndEachDay() throws {
        let speech = HistoryTooltipRules.chartSpeech(
            days: days, mode: .cost, range: .sevenDays, now: now, calendar: calendar, locale: locale
        )
        XCTAssertEqual(speech.title, "Cost per day, last 7 days")
        XCTAssertEqual(speech.label, "Chart", "the card's heading has just said the title")
        XCTAssertEqual(speech.summary, "Highest on Wed, 2 Sep, $1,352.28", "the header has just said the total")
        XCTAssertEqual(speech.domain, HistoryRules.xDomain(range: .sevenDays, now: now, calendar: calendar))
        XCTAssertEqual(speech.valueRange, 0...1_352.28)
        XCTAssertFalse(speech.isLine)
        let series = speech.series()
        XCTAssertEqual(series.map(\.name), ["Cost"])
        XCTAssertEqual(series.first?.points.map(\.text), [
            "Wed, 2 Sep, Cost $1,352.28, Turns 6,889, Tokens 1.9B",
            "Thu, 3 Sep, Cost $40.00, Turns 1, Tokens 2.0M",
        ])
        XCTAssertEqual(series.first?.points.map(\.y), [1_352.28, 40])
        XCTAssertEqual(speech.dateText(wednesday), "Wed, 2 Sep")
        XCTAssertEqual(speech.valueText(40), "$40.00")
    }

    func testTheTokensChartNamesEachTypeOfADay() {
        let speech = HistoryTooltipRules.chartSpeech(
            days: days, mode: .tokens, range: .sevenDays, now: now, calendar: calendar, locale: locale
        )
        XCTAssertEqual(speech.title, "Tokens per day, last 7 days")
        XCTAssertEqual(speech.label, "Chart")
        XCTAssertEqual(speech.summary, "7 days, 1.9B tokens", "a total the card does not print")
        XCTAssertEqual(
            speech.series().first?.points.first?.text,
            "Wed, 2 Sep, 1.9B, Cache read 1.9B, Output 3.4M, Input 216.0k"
        )
    }

    /// One day's dollars are the header's total.
    func testTheHighestDayIsNamedOnceThereAreTwo() {
        func spoken(_ costs: [Double]) -> String {
            HistoryCopy.highestSpoken(costs.enumerated().map {
                HistoryDay(
                    day: wednesday.addingTimeInterval(Double($0.offset) * 86_400), cost: $0.element, tokens: 0, turns: 0,
                    breakdown: .zero
                )
            }, calendar: calendar, locale: locale)
        }
        XCTAssertEqual(spoken([]), "")
        XCTAssertEqual(spoken([12, 0]), "")
        XCTAssertEqual(spoken([12, 40, 40]), "Highest on Thu, 3 Sep, $40.00", "the first of two alike")
    }

    /// Its card has no header, so the chart says what it is.
    func testTheQuotaChartNamesItsWindowsAndWhereEachStands() {
        func window(_ id: String, _ label: String, _ percents: [Double]) -> HistoryQuotaSeries {
            HistoryQuotaSeries(
                bucket: QuotaBucketInfo(id: id, label: label, isCore: true, isLive: true),
                points: percents.enumerated().map {
                    QuotaPoint(time: wednesday.addingTimeInterval(Double($0.offset) * 3_600), percent: $0.element)
                }
            )
        }
        let series = [window("five_hour", "Current session", [12, 97, 42]), window("seven_day_opus", "Opus only", [5])]
        let speech = HistoryTooltipRules.quotaSpeech(
            series: series, domain: wednesday...now, range: .oneDay, provider: "Claude", calendar: calendar, locale: locale
        )
        XCTAssertEqual(speech.label, "Claude limits, last 24 hours")
        XCTAssertEqual(speech.title, speech.label)
        XCTAssertEqual(speech.summary, "Current session 42%, highest 97%; Opus only 5%, highest 5%")
        XCTAssertEqual(speech.valueTitle, "Used")
        XCTAssertEqual(HistoryCopy.timeAxis, "Time")
        XCTAssertEqual(speech.valueRange, 0...100)
        XCTAssertTrue(speech.isLine)
        XCTAssertEqual(speech.series().map(\.name), ["Current session", "Opus only"], "names, never ids")
        XCTAssertEqual(speech.series().first?.points.map(\.text), [
            "Wed, 2 Sep, 0:00, Current session 12%",
            "Wed, 2 Sep, 1:00, Current session 97%",
            "Wed, 2 Sep, 2:00, Current session 42%",
        ])
    }

    func testAChartWithNothingOnItStillHasARangeToDraw() {
        let speech = HistoryTooltipRules.chartSpeech(
            days: [], mode: .cost, range: .sevenDays, now: now, calendar: calendar, locale: locale
        )
        XCTAssertEqual(speech.valueRange, 0...1)
        XCTAssertEqual(speech.series().first?.points, [])
    }
}
