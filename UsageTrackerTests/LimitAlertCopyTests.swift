import XCTest
@testable import Omelette

/// Spec 2026-12-23 features 4.5 § F6: a banner is read with no ring beside it, so it names the
/// provider and the window and counts the way the user set the app to.
final class LimitAlertCopyTests: XCTestCase {
    /// 2026-12-23 14:05 UTC.
    private let now = Date(timeIntervalSince1970: 1_798_034_700)

    private func alert(_ kind: LimitAlert.Kind, percent: Double, resetsIn: TimeInterval? = nil) -> LimitAlert {
        LimitAlert(
            kind: kind, service: "Claude",
            window: Fixture.bucket(
                id: "seven_day", label: "All models", percent: percent,
                resetsAt: resetsIn.map { now.addingTimeInterval($0) } ?? .distantFuture, kind: .weekly
            )
        )
    }

    func testALimitThatIsBackNamesTheProviderAndTheWindow() {
        let named = LimitAlertCopy.banner(alert(.isBack, percent: 3, resetsIn: 6 * 86_400 + 23 * 3_600), mode: .used, now: now)
        XCTAssertEqual(named.title, "Claude — All models is back")
        XCTAssertEqual(named.body, "Currently 3% used. Resets in 6d 23h.")
        let left = LimitAlertCopy.banner(alert(.isBack, percent: 3, resetsIn: 6 * 86_400 + 23 * 3_600), mode: .remaining, now: now)
        XCTAssertEqual(left.body, "Currently 97% left. Resets in 6d 23h.")
    }

    private static let utc: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }()

    private func words(_ alert: LimitAlert, mode: PercentDisplay.Mode = .used) -> (title: String, body: String) {
        LimitAlertCopy.banner(alert, mode: mode, now: now, calendar: Self.utc, locale: Locale(identifier: "en_GB"))
    }

    func testAWarningNamesTheLevelThatWasCrossedAndTheFigure() {
        let warning = alert(.crossed(level: 80, isFinal: false), percent: 82, resetsIn: 4_200)
        XCTAssertEqual(words(warning).title, "Claude — All models at 80% used")
        XCTAssertEqual(words(warning).body, "Currently 82% used. Resets in 1h 10m.")
        XCTAssertEqual(words(warning, mode: .remaining).title, "Claude — All models at 20% left")
    }

    func testWhatIsStillAtItsLimitFollowsTheFigure() {
        var back = alert(.isBack, percent: 0)
        back.standing = [LimitAlert.Standing(label: "Fable only", back: now.addingTimeInterval(3 * 86_400))]
        XCTAssertEqual(words(back).body, "Currently 0% used. Fable only is still at its limit until Sat 14:05.")
        back.standing.append(LimitAlert.Standing(label: "Opus only", back: now.addingTimeInterval(75_300)))
        XCTAssertEqual(
            words(back).body,
            "Currently 0% used. Fable only is still at its limit until Sat 14:05, Opus only until Thu 11:00."
        )
    }

    func testSeveralLimitsThatAreBackShareOneBanner() {
        var back = alert(.isBack, percent: 3)
        back.others = [Fixture.bucket(id: "five_hour", label: "Current session", percent: 0, kind: .session)]
        XCTAssertEqual(words(back).title, "Claude — All models and Current session are back")
        XCTAssertEqual(words(back).body, "Currently All models 3% used, Current session 0% used.")
        back.others.append(Fixture.bucket(id: "extra_usage", label: "Extra usage credits", percent: 10))
        XCTAssertEqual(words(back).title, "Claude — 3 limits are back")
        XCTAssertEqual(
            words(back, mode: .remaining).body,
            "Currently All models 97% left, Current session 100% left, Extra usage credits 90% left."
        )
    }

    /// The title may be cut at its end, so the first sentence says it whole.
    func testAWeekThatRunsOutEarlySaysWhen() {
        func early(in seconds: TimeInterval) -> (title: String, body: String) {
            words(alert(.runsOutEarly(secondsToLimit: seconds), percent: 60, resetsIn: seconds + 2 * 86_400))
        }
        XCTAssertEqual(early(in: 86_100).title, "Claude — All models is running out before it resets")
        XCTAssertEqual(early(in: 86_100).body, "At this pace it runs out Thu 14:00, 2d before it resets.")
        XCTAssertEqual(early(in: 10_500).body, "At this pace it runs out at 17:00, 2d before it resets.", "today")
    }

    func testAMostlyUnusedWeekSaysWhenItResetsAndWhatIsLeft() {
        let tomorrow = alert(.mostlyUnused, percent: 38, resetsIn: 24 * 3_600)
        XCTAssertEqual(words(tomorrow).title, "Claude — All models resets tomorrow, mostly unused")
        XCTAssertEqual(words(tomorrow).body, "Resets tomorrow at 14:05 with 38% used.")
        XCTAssertEqual(words(tomorrow, mode: .remaining).body, "Resets tomorrow at 14:05 with 62% left.")
        let today = alert(.mostlyUnused, percent: 38, resetsIn: 5 * 3_600)
        XCTAssertEqual(words(today).title, "Claude — All models resets today, mostly unused")
        XCTAssertEqual(words(today).body, "Resets today at 19:05 with 38% used.")
    }

    /// Right after a reset the reading names no time, or still the one that has passed.
    func testALimitThatIsBackPrintsNoResetThatIsNotAhead() {
        for resetsIn in [nil, -60, 0] as [TimeInterval?] {
            let banner = LimitAlertCopy.banner(alert(.isBack, percent: 0, resetsIn: resetsIn), mode: .used, now: now)
            XCTAssertEqual(banner.body, "Currently 0% used.")
        }
    }
}
