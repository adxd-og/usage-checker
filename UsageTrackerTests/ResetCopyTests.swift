import XCTest
@testable import Omelette

final class ResetCopyTests: XCTestCase {
    private let utc = TimeZone(identifier: "UTC")!
    private var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = utc
        c.locale = Locale(identifier: "en_GB")
        return c
    }
    private let locale = Locale(identifier: "en_GB")
    /// Sunday 2026-09-06 11:20 UTC, built from components so the epoch cannot be off.
    private var now: Date {
        calendar.date(from: DateComponents(year: 2026, month: 9, day: 6, hour: 11, minute: 20))!
    }

    func testRelativeCountsDownInTheAppsSpelling() {
        XCTAssertEqual(ResetCopy.relative(resetsAt: now.addingTimeInterval(70 * 60), now: now), "in 1h 10m")
        XCTAssertEqual(ResetCopy.relative(resetsAt: now.addingTimeInterval(45 * 60), now: now), "in 45m")
        XCTAssertEqual(ResetCopy.relative(resetsAt: now.addingTimeInterval(52 * 3600), now: now), "in 2d 4h")
        XCTAssertEqual(ResetCopy.relative(resetsAt: now.addingTimeInterval(-1), now: now), "now")
        XCTAssertNil(ResetCopy.relative(resetsAt: .distantFuture, now: now))
    }

    /// Spec 2026-12-23 UX pass § U5, S31: the countdown is `DurationCopy`'s.
    func testTheCountdownLeavesAnEmptyUnitOutAndCountsDaysFromTwentyFourHours() {
        XCTAssertEqual(ResetCopy.relative(resetsAt: now.addingTimeInterval(3_600), now: now), "in 1h")
        XCTAssertEqual(ResetCopy.relative(resetsAt: now.addingTimeInterval(86_400), now: now), "in 1d")
        XCTAssertEqual(ResetCopy.relative(resetsAt: now.addingTimeInterval(3 * 86_400), now: now), "in 3d")
        XCTAssertEqual(ResetCopy.relative(resetsAt: now.addingTimeInterval(30), now: now), "in 1m")
    }

    func testAbsoluteIsATimeTodayAWeekdayThisWeekAndADateBeyond() {
        XCTAssertEqual(ResetCopy.absolute(resetsAt: now.addingTimeInterval(100 * 60), now: now, calendar: calendar, locale: locale), "13:00")
        XCTAssertEqual(ResetCopy.absolute(resetsAt: now.addingTimeInterval(4 * 86_400 + 175 * 60), now: now, calendar: calendar, locale: locale), "Thu 14:15")
        XCTAssertEqual(ResetCopy.absolute(resetsAt: now.addingTimeInterval(8 * 86_400 + 175 * 60), now: now, calendar: calendar, locale: locale), "14 Sep, 14:15")
        XCTAssertNil(ResetCopy.absolute(resetsAt: .distantFuture, now: now, calendar: calendar, locale: locale))
    }

    /// Spec 2026-12-23 UX pass § U2, S8: "now" is a claim about this minute, and a provider that
    /// stopped reporting makes none. A reset still ahead stays true.
    func testALastKnownWindowThatHasResetSinceSaysNothing() {
        XCTAssertNil(ResetCopy.both(resetsAt: now.addingTimeInterval(-5), now: now, isRetained: true, calendar: calendar, locale: locale))
        XCTAssertEqual(
            ResetCopy.both(resetsAt: now.addingTimeInterval(100 * 60), now: now, isRetained: true, calendar: calendar, locale: locale),
            "resets in 1h 40m (13:00)"
        )
        let passed = Fixture.bucket(
            id: "five_hour", label: "Current session", percent: 53, resetsAt: now.addingTimeInterval(-5), kind: .session
        )
        XCTAssertEqual(
            WindowRanking.sessionRowValue(passed, isRetained: true, now: now, calendar: calendar, locale: locale), "53%"
        )
    }

    func testBothKeepsTheCountdownAloneWithinTheHour() {
        XCTAssertEqual(ResetCopy.both(resetsAt: now.addingTimeInterval(45 * 60), now: now, isRetained: false, calendar: calendar, locale: locale), "resets in 45m")
        XCTAssertEqual(ResetCopy.both(resetsAt: now.addingTimeInterval(100 * 60), now: now, isRetained: false, calendar: calendar, locale: locale), "resets in 1h 40m (13:00)")
        XCTAssertEqual(ResetCopy.both(resetsAt: now.addingTimeInterval(-5), now: now, isRetained: false, calendar: calendar, locale: locale), "resets now")
        XCTAssertNil(ResetCopy.both(resetsAt: .distantFuture, now: now, isRetained: false, calendar: calendar, locale: locale))
    }
}
