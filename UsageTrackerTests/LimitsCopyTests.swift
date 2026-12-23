import XCTest
@testable import Omelette

/// How the Limits tab spells its figures: spec
/// `docs/superpowers/specs/2026-10-16-limit-analytics.md` § The tab ("≈ 4.2 %", "Shares
/// under 0.1 % read '< 0.1 %'", "1 % ≈ $62 · 130 M tokens"; Outside this Mac is whole
/// points on Claude).
final class LimitsCopyTests: XCTestCase {
    func testAShareReadsOneDecimalAfterAnApproximateSign() {
        XCTAssertEqual(LimitsCopy.share(21.9), "≈ 21.9 %")
        XCTAssertEqual(LimitsCopy.share(1.04), "≈ 1.0 %")
        XCTAssertEqual(LimitsCopy.share(0.1), "≈ 0.1 %")
    }

    func testAShareUnderATenthOfAPointReadsLessThanATenth() {
        XCTAssertEqual(LimitsCopy.share(0.099), "< 0.1 %")
        XCTAssertEqual(LimitsCopy.share(0), "< 0.1 %", "a chat whose half hours moved nothing still spent quota")
        XCTAssertEqual(LimitsCopy.share(0.1 - 1e-12), "≈ 0.1 %", "a sum of fractions a hair under a tenth is a tenth")
    }

    func testAWholeShareHasNoDecimal() {
        XCTAssertEqual(LimitsCopy.wholeShare(2), "≈ 2 %")
        XCTAssertEqual(LimitsCopy.wholeShare(3.000_000_000_4), "≈ 3 %")
    }

    func testDollarsDropTheirCentsFromTenDollars() {
        XCTAssertEqual(LimitsCopy.dollars(1_358.4), "$1,358")
        XCTAssertEqual(LimitsCopy.dollars(62.2), "$62")
        XCTAssertEqual(LimitsCopy.dollars(10), "$10")
        XCTAssertEqual(LimitsCopy.dollars(6.2), "$6.20", "a whole dollar would hide a small figure")
        XCTAssertEqual(LimitsCopy.dollars(0.42), "$0.42")
    }

    func testTokensCarryTheirUnit() {
        XCTAssertEqual(LimitsCopy.tokens(130_000_000), "130 M")
        XCTAssertEqual(LimitsCopy.tokens(9_500_000), "9.5 M")
        XCTAssertEqual(LimitsCopy.tokens(2_500_000_000), "2.5 B")
        XCTAssertEqual(LimitsCopy.tokens(84_000), "84 k")
        XCTAssertEqual(LimitsCopy.tokens(512), "512")
    }

    func testTheTabIsTitledLimitsUnderLimitAnalytics() {
        XCTAssertEqual(LimitsCopy.title, "Limits")
        XCTAssertEqual(LimitsCopy.title, DashboardTab.limits.rawValue, "the sidebar and the page name the tab alike")
        XCTAssertEqual(LimitsCopy.subtitle, "Limit analytics")
    }

    // MARK: - A figure no integer holds (spec 2026-12-23 § P3, A)

    /// A spend limit's percent is worked out from the server's dollars, so it can be any number,
    /// or none.
    func testAPercentOfALimitIsPrintedWhateverNumberItIs() {
        let limit = LimitMode.spendLimit(monthlyLimit: 1, usedCredits: 1e20)
        XCTAssertEqual(LimitsCopy.rankedTrailing(mode: limit, percent: 104), "104 % of limit")
        XCTAssertEqual(LimitsCopy.rankedTrailing(mode: limit, percent: 9_999), "9999 % of limit")
        XCTAssertEqual(LimitsCopy.rankedTrailing(mode: limit, percent: 1e22), "9999 %+ of limit")
        XCTAssertEqual(LimitsCopy.rankedTrailing(mode: limit, percent: .infinity), "– of limit")
        XCTAssertEqual(LimitsCopy.rankedTrailing(mode: .payAsYouGo(weeklyBudget: 500), percent: 1e22), "9999 %+ of budget")
        XCTAssertEqual(LimitsCopy.rankedTrailing(mode: .payAsYouGo(weeklyBudget: nil), percent: .nan), "% of spend in 7 days")
        XCTAssertEqual(LimitsCopy.rankedTrailing(mode: .subscription, percent: 1e22), "9999 %+ so far")

        let end = Date(timeIntervalSince1970: 1_788_696_000)
        let past = LimitsPeriod.past(LimitPastWindow(start: end.addingTimeInterval(-604_800), end: end, resets: end...end))
        XCTAssertEqual(LimitsCopy.rankedTrailing(mode: .subscription, percent: 1e22, period: past), "9999 %+ used")
    }

    func testAShareNobodyCanReadAsPointsSaysSo() {
        XCTAssertEqual(LimitsCopy.share(9_999), "≈ 9999.0 %")
        XCTAssertEqual(LimitsCopy.share(5e22), "≈ 9999 %+")
        XCTAssertEqual(LimitsCopy.share(.infinity), "–")
        XCTAssertEqual(LimitsCopy.wholeShare(5e22), "≈ 9999 %+")
        XCTAssertEqual(LimitsCopy.timelineAxisLabel(5e22), "9999 %+")
    }
}
