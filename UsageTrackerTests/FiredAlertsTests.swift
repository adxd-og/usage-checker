import XCTest
@testable import Omelette

/// Spec 2026-12-23 UX pass § U2: which limit alerts have been sent. One that macOS would not show
/// (never asked, or blocked) is neither posted nor remembered, so it comes once notifications are
/// allowed, if it is still true.
final class FiredAlertsTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_798_034_700)
    private var window: Date { now.addingTimeInterval(10 * 60) }

    private func crossed(_ alerts: inout FiredAlerts, at percent: Double, canDeliver: Bool = true) -> Int? {
        alerts.threshold("claude:five_hour", percent: percent, mid: 80, high: 95, canDeliver: canDeliver)
    }

    private func nudged(_ alerts: inout FiredAlerts, window: Date, canDeliver: Bool = true) -> Bool {
        alerts.once("reset:claude:five_hour", window: window, now: now, canDeliver: canDeliver)
    }

    func testAWarningFiresOncePerLevel() {
        var alerts = FiredAlerts()
        XCTAssertNil(crossed(&alerts, at: 60))
        XCTAssertEqual(crossed(&alerts, at: 82), 80)
        XCTAssertNil(crossed(&alerts, at: 83))
        XCTAssertEqual(crossed(&alerts, at: 96), 95)
        XCTAssertNil(crossed(&alerts, at: 97))
        XCTAssertEqual(alerts.levels, ["claude:five_hour": 95])
    }

    func testAWarningMacOSWouldNotShowComesOnceNotificationsAreAllowed() {
        var alerts = FiredAlerts()
        XCTAssertNil(crossed(&alerts, at: 96, canDeliver: false))
        XCTAssertNil(crossed(&alerts, at: 97, canDeliver: false))
        XCTAssertEqual(alerts, FiredAlerts(), "nothing was sent, so nothing is remembered")
        XCTAssertEqual(crossed(&alerts, at: 97), 95)
        XCTAssertNil(crossed(&alerts, at: 97))
    }

    func testAWarningThatIsNoLongerTrueByThenIsNotSent() {
        var alerts = FiredAlerts()
        XCTAssertNil(crossed(&alerts, at: 96, canDeliver: false))
        XCTAssertNil(crossed(&alerts, at: 12))
        XCTAssertEqual(alerts, FiredAlerts())
    }

    /// A window that started over arms its warnings again, whatever macOS shows meanwhile.
    func testARetreatIsRememberedWhateverMacOSShows() {
        var alerts = FiredAlerts(levels: ["claude:five_hour": 95])
        XCTAssertNil(crossed(&alerts, at: 12, canDeliver: false))
        XCTAssertEqual(alerts.levels, ["claude:five_hour": 0])
        XCTAssertEqual(crossed(&alerts, at: 96), 95)
    }

    func testAWindowsNudgeMacOSWouldNotShowIsKeptForLater() {
        var alerts = FiredAlerts()
        XCTAssertFalse(nudged(&alerts, window: window, canDeliver: false))
        XCTAssertEqual(alerts, FiredAlerts())
        XCTAssertTrue(nudged(&alerts, window: window))
        XCTAssertFalse(nudged(&alerts, window: window.addingTimeInterval(0.4)), "the same window: the server's time wavers")
        XCTAssertTrue(nudged(&alerts, window: window.addingTimeInterval(5 * 3_600)), "the next window")
    }

    /// The banner and every surface on screen compare one figure with the setting.
    func testTheFinalWarningComesWhereTheAppSaysNearTheLimit() {
        for (percent, near) in [(94.4, false), (94.5, true), (94.6, true)] {
            var alerts = FiredAlerts(levels: ["claude:five_hour": 80])
            XCTAssertEqual(crossed(&alerts, at: percent) == 95, near, "\(percent)")
            XCTAssertEqual(LimitStatusCopy.isNearLimit(percent, finalWarning: 95), near, "\(percent)")
        }
    }
}
