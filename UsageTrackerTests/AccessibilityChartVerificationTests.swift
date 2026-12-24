import XCTest
@testable import Omelette

/// Spec 2026-12-23 UX pass § U6, S11: "each chart has a label and a descriptor built from its tooltip
/// rules". The descriptor's points and both its axes are in the chart's own unit: VoiceOver reads them
/// aloud and plays their heights as tones.
final class AccessibilityChartVerificationTests: XCTestCase {
    private let calendar = SessionFixture.calendar
    private let locale = SessionFixture.locale
    private let now = SessionFixture.now
    /// Wednesday 2 September 2026, 00:00 UTC.
    private let wednesday = Date(timeIntervalSince1970: 1_788_307_200)

    func testTheTokensChartIsPlottedAndNumberedInTokens() {
        let day = HistoryDay(
            day: wednesday, cost: 12, tokens: 1_500_000, turns: 3,
            breakdown: SessionFixture.tokens(input: 500_000, output: 1_000_000)
        )
        let speech = HistoryTooltipRules.chartSpeech(
            days: [day], mode: .tokens, range: .sevenDays, now: now, calendar: calendar, locale: locale
        )
        XCTAssertEqual(speech.series().first?.points.map(\.y), [1_500_000])
        XCTAssertEqual(speech.valueRange, 0...1_500_000)
        XCTAssertEqual(speech.valueTitle, "Tokens")
        XCTAssertEqual(speech.valueText(1_500_000), "1.5M")
    }

    func testAMomentOfADaysQuotaChartHasItsHourAndOneOfAWeeksDoesNot() {
        func moment(_ range: TimeRange) -> String {
            HistoryTooltipRules.quotaSpeech(
                series: [], domain: wednesday...now, range: range, provider: "Claude",
                calendar: calendar, locale: locale
            )
            .dateText(wednesday.addingTimeInterval(13 * 3_600))
        }
        XCTAssertTrue(moment(.oneDay).contains("13:00"), moment(.oneDay))
        XCTAssertFalse(moment(.sevenDays).contains("13:00"), moment(.sevenDays))
    }

    func testTheTimelinesAxesAreWrittenAsItsTooltipWritesThem() {
        let start = now.addingTimeInterval(-3_600)
        let speech = LimitsRules.timelineSpeech(
            LimitsTimeline(series: [], bars: [], axis: [0, 5]), window: LimitWindow(start: start, end: now),
            now: now, calendar: calendar, locale: locale
        )
        XCTAssertEqual(speech.valueRange, 0...5)
        XCTAssertEqual(speech.valueText(2), "+2%")
        XCTAssertEqual(speech.dateText(start), "Today 10:20")
    }
}
