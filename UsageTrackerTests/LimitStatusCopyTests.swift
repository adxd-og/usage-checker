import XCTest
@testable import Omelette

/// Spec 2026-12-23 UX pass § U2, O5 and O31: a used-up window says so and says when it is back,
/// and "Almost at the limit" starts at the user's final warning.
final class LimitStatusCopyTests: XCTestCase {
    private var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        c.locale = locale
        return c
    }
    private let locale = Locale(identifier: "en_GB")
    /// Sunday 2026-09-06 11:20 UTC.
    private var now: Date {
        calendar.date(from: DateComponents(year: 2026, month: 9, day: 6, hour: 11, minute: 20))!
    }

    private func phrase(_ percent: Double, finalWarning: Double = 95, resetsAt: Date = .distantFuture) -> String {
        LimitStatusCopy.phrase(
            percent, finalWarning: finalWarning, resetsAt: resetsAt, now: now, calendar: calendar, locale: locale
        )
    }

    /// The whole percent on the screen decides: 94.5 prints "95%", and a warning set at 95 has come.
    func testAlmostAtTheLimitStartsWhenTheFigureShownReachesTheFinalWarning() {
        XCTAssertEqual(phrase(94.4), "Running hot")
        XCTAssertEqual(phrase(94.5), "Almost at the limit")
        XCTAssertEqual(phrase(94.6), "Almost at the limit")
        XCTAssertEqual(phrase(95), "Almost at the limit")
        XCTAssertEqual(phrase(79.4, finalWarning: 80), "Running hot")
        XCTAssertEqual(phrase(80, finalWarning: 80), "Almost at the limit")
        XCTAssertEqual(phrase(98.4, finalWarning: 99), "Running hot")
        XCTAssertFalse(LimitStatusCopy.isNearLimit(.nan, finalWarning: 95))
    }

    func testTheCalmerPhrasesStayWhereTheyWere() {
        XCTAssertEqual(phrase(0), "Plenty of headroom")
        XCTAssertEqual(phrase(49.9), "Plenty of headroom")
        XCTAssertEqual(phrase(50), "On track")
        XCTAssertEqual(phrase(69.9), "On track")
        XCTAssertEqual(phrase(70), "Running hot")
    }

    func testAUsedUpWindowSaysWhenItIsBack() {
        XCTAssertEqual(phrase(100, resetsAt: now.addingTimeInterval(100 * 60)), "Limit reached · back at 13:00")
        XCTAssertEqual(
            phrase(137, resetsAt: now.addingTimeInterval(4 * 86_400 + 175 * 60)), "Limit reached · back at Thu 14:15"
        )
    }

    /// No reset time, or one that has passed with the reading not yet renewed: there is no time
    /// to promise.
    func testAUsedUpWindowWithNoTimeAheadSaysOnlyThatItIsUsedUp() {
        XCTAssertEqual(phrase(100), "Limit reached")
        XCTAssertEqual(phrase(100, resetsAt: now.addingTimeInterval(-1)), "Limit reached")
    }

    /// The reading decides, not its rounding: a provider that still answers is not used up.
    func testAWindowJustUnderItsLimitIsNotUsedUp() {
        XCTAssertFalse(LimitStatusCopy.isUsedUp(99.6))
        XCTAssertEqual(phrase(99.6), "Almost at the limit")
        XCTAssertTrue(LimitStatusCopy.isUsedUp(100))
    }

    func testVoiceOverHearsTheTimeWithoutTheDot() {
        func spoken(_ percent: Double, _ resetsAt: Date) -> String? {
            LimitStatusCopy.usedUpSpoken(percent, resetsAt: resetsAt, now: now, calendar: calendar, locale: locale)
        }
        XCTAssertEqual(spoken(100, now.addingTimeInterval(100 * 60)), "limit reached, back at 13:00")
        XCTAssertEqual(spoken(100, .distantFuture), "limit reached")
        XCTAssertNil(spoken(99, now.addingTimeInterval(100 * 60)))
    }

    /// Prepaid credits and promotional pools are not windows: a spent one is not "back" at the
    /// date it expires, and the account goes on working without it.
    func testASpentPoolIsNotAReachedLimit() {
        let expires = now.addingTimeInterval(30 * 86_400)
        let credits = Fixture.bucket(
            id: "iguana_necktie", label: "Cloud session credits", percent: 100, resetsAt: expires,
            credit: CreditPool(usedDollars: 250, limitDollars: 250)
        )
        let promo = Fixture.bucket(
            id: "seven_day_promotional", label: "Promotional", percent: 100, resetsAt: expires, kind: .weekly
        )
        for pool in [credits, promo] {
            XCTAssertFalse(LimitStatusCopy.isUsedUp(pool), pool.id)
            XCTAssertEqual(
                LimitStatusCopy.phrase(
                    for: pool, back: expires, finalWarning: 95, now: now, calendar: calendar, locale: locale
                ),
                "Almost at the limit", pool.id
            )
            XCTAssertNil(LimitStatusCopy.usedUpSpoken(
                for: pool, back: expires, now: now, calendar: calendar, locale: locale
            ), pool.id)
        }
    }
}
