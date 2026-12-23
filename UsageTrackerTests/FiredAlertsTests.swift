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

    /// Spec 2026-12-23 features 4.5 § F6: ran out, a relaunch, back. The preferences are a property list.
    func testTheMarksOfUsedUpWindowsSurviveARelaunch() throws {
        let seconds = now.timeIntervalSince1970
        var alerts = FiredAlerts()
        alerts.usedUp = [
            "claude:seven_day": UsedUpMark(resetsAt: seconds + 7_200, seenAt: seconds),
            "codex:codex_weekly": UsedUpMark(seenAt: seconds, belowAt: seconds + 60),
            "grok:grok_credits": UsedUpMark(
                resetsAt: seconds - 60, seenAt: seconds - 600, waitsWith: 3, nextResetsAt: seconds + 30 * 86_400
            ),
        ]
        let file = try PropertyListSerialization.data(fromPropertyList: alerts.storedUsedUp, format: .binary, options: 0)
        let read = try PropertyListSerialization.propertyList(from: file, format: nil) as? [String: Any]
        let relaunched = FiredAlerts(usedUp: FiredAlerts.usedUp(stored: read, now: now))
        XCTAssertEqual(relaunched, alerts)

        let later = now.addingTimeInterval(7_260)
        let week = Fixture.bucket(id: "seven_day", label: "All models", percent: 0, kind: .weekly)
        let taken = LimitAlertRules.take(
            [Fixture.snapshot(buckets: [week], at: later)], fired: relaunched, now: later,
            isOnline: true, inQuiet: false, canDeliver: true, settings: LimitAlertSettings(limits: true, reset: true)
        )
        XCTAssertEqual(taken.alerts, [LimitAlert(kind: .isBack, service: "Claude", window: week)])
    }

    func testADamagedMarkIsLeftOutAndTheOthersStay() {
        let read: [String: Any] = [
            "claude:seven_day": ["seenAt": 1_798_034_700.0],
            "claude:five_hour": ["resetsAt": 1_798_034_700.0],
            "codex:codex_weekly": "full",
            "grok:grok_credits": ["seenAt": Double.nan],
            "mistral:mistral_vibe": ["seenAt": 1_798_034_700.0, "waitsWith": Double.infinity],
        ]
        XCTAssertEqual(
            FiredAlerts.usedUp(stored: read, now: now), ["claude:seven_day": UsedUpMark(seenAt: 1_798_034_700)]
        )
        XCTAssertEqual(FiredAlerts.usedUp(stored: nil, now: now), [:])
    }

    /// No window resets more than forty days ahead, and no Mac watches more windows than are kept.
    func testAMarkFromTheFarFutureIsDroppedAndTheNewestAreKept() {
        let seconds = now.timeIntervalSince1970
        let month = ["seenAt": seconds, "resetsAt": seconds + 40 * 86_400]
        XCTAssertEqual(FiredAlerts.usedUp(stored: ["month": month], now: now).count, 1)

        var read: [String: Any] = [
            "reset too far": ["seenAt": seconds, "resetsAt": seconds + 40 * 86_400 + 1],
            "seen too far": ["seenAt": 1e300],
        ]
        for index in 0..<70 { read["codex:\(index)"] = ["seenAt": seconds - Double(index)] }
        XCTAssertEqual(
            Set(FiredAlerts.usedUp(stored: read, now: now).keys), Set((0..<64).map { "codex:\($0)" })
        )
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
