import XCTest
@testable import Omelette

/// Spec docs/superpowers/specs/2026-12-23-features-4.5.md § F6 (limit alerts for the plans people
/// have now) and the session's rulings on its plan: what the package's own tests leave open.
final class LimitAlertVerificationTests: XCTestCase {
    /// 2026-12-23 14:05 UTC, a Wednesday. Every time below is counted in seconds from here.
    private let start = Date(timeIntervalSince1970: 1_798_034_700)
    private let hour: TimeInterval = 3_600
    private let day: TimeInterval = 86_400

    private static let utc: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }()

    private func time(_ offset: TimeInterval) -> Date { start.addingTimeInterval(offset) }

    private func session(_ percent: Double, resetsAt: TimeInterval? = nil) -> UsageBucket {
        Fixture.bucket(
            id: "five_hour", label: "Current session", percent: percent,
            resetsAt: resetsAt.map { time($0) } ?? .distantFuture, kind: .session
        )
    }

    private func week(_ percent: Double, resetsAt: TimeInterval? = nil) -> UsageBucket {
        Fixture.bucket(
            id: "seven_day", label: "All models", percent: percent,
            resetsAt: resetsAt.map { time($0) } ?? .distantFuture, kind: .weekly
        )
    }

    private func fable(_ percent: Double, resetsAt: TimeInterval) -> UsageBucket {
        Fixture.bucket(
            id: "seven_day_fable", label: "Fable only", percent: percent, resetsAt: time(resetsAt),
            kind: .modelSpecific
        )
    }

    private func credits(_ percent: Double) -> ExtraUsage {
        ExtraUsage(isEnabled: true, monthlyLimit: 5_000, usedCredits: 50 * percent, utilization: percent)
    }

    private func claude(
        _ windows: [UsageBucket], at: TimeInterval, extraUsage: ExtraUsage? = nil, state: ServiceState = .ok
    ) -> ServiceSnapshot {
        Fixture.snapshot(
            id: "claude", displayName: "Claude", buckets: windows, extraUsage: extraUsage, state: state,
            at: time(at)
        )
    }

    /// One poll; the marks are kept in `fired` and the "is back" alerts come out.
    private func isBack(
        _ fired: inout FiredAlerts, _ service: ServiceSnapshot, at: TimeInterval, inQuiet: Bool = false,
        canDeliver: Bool = true
    ) -> [LimitAlert] {
        let taken = LimitAlertRules.take(
            [service], fired: fired, now: time(at), isOnline: true, inQuiet: inQuiet, canDeliver: canDeliver,
            settings: LimitAlertSettings(limits: true, reset: true)
        )
        fired = taken.fired
        return taken.alerts.filter { $0.kind == .isBack }
    }

    private func words(_ alert: LimitAlert, now: Date) -> (title: String, body: String) {
        LimitAlertCopy.banner(
            alert, mode: .used, now: now, calendar: Self.utc, locale: Locale(identifier: "en_GB")
        )
    }

    // MARK: - What still stands

    /// Ruling: the windows a banner names as still out are the ones a row's "back 14:00" asks, a
    /// last-known one included; one whose reset has passed is not named.
    func testALastKnownWindowStillAtItsLimitIsNamedAndOneWhoseResetHasPassedIsNot() {
        // Claude's own answer fails. The status line feeds the session; the week and a model's week
        // are the last answer's, the week resetting ahead and the model's already past.
        func failing(session percent: Double, resetsAt: TimeInterval, readAt: TimeInterval) -> ServiceSnapshot {
            claude(
                [
                    Fixture.bucket(
                        id: "five_hour", label: "Current session", percent: percent, resetsAt: time(resetsAt),
                        kind: .session, source: .statusLine, asOf: time(readAt)
                    ),
                    week(100, resetsAt: 2 * day),
                    fable(100, resetsAt: -60),
                ],
                at: -3 * hour, state: .error
            )
        }
        var fired = FiredAlerts()
        XCTAssertEqual(isBack(&fired, failing(session: 100, resetsAt: hour, readAt: 0), at: 0), [])
        let alerts = isBack(&fired, failing(session: 0, resetsAt: 6 * hour, readAt: hour + 30), at: hour + 60)
        XCTAssertEqual(alerts.map(\.window.label), ["Current session"])
        XCTAssertEqual(alerts.first?.standing.map(\.label), ["All models"])
    }

    func testSeveralWindowsBackTogetherStillSayWhatStands() throws {
        var fired = FiredAlerts()
        let model = fable(100, resetsAt: 3 * day)
        _ = isBack(&fired, claude([session(100, resetsAt: 2 * hour), week(100, resetsAt: 2 * hour), model], at: 0), at: 0)
        let at = 2 * hour + 60
        let alerts = isBack(&fired, claude([session(0), week(0), model], at: at), at: at)
        XCTAssertEqual(alerts.count, 1)
        let banner = words(try XCTUnwrap(alerts.first), now: time(at))
        XCTAssertEqual(banner.title, "Claude — Current session and All models are back")
        XCTAssertEqual(
            banner.body,
            "Currently Current session 0% used, All models 0% used. Fable only is still at its limit until Sat 14:05."
        )
    }

    /// The session and the week stop every model, so the later of the two comes first, as a row's
    /// "back" takes it.
    func testTwoStandingLimitsOfOneRankAreNamedTheLaterFirst() {
        func reading(_ percent: Double, at: TimeInterval) -> ServiceSnapshot {
            claude(
                [session(100, resetsAt: 4 * hour), week(100, resetsAt: 3 * day)], at: at,
                extraUsage: credits(percent)
            )
        }
        var fired = FiredAlerts()
        _ = isBack(&fired, reading(100, at: 0), at: 0)
        _ = isBack(&fired, reading(10, at: 60), at: 60)
        let alerts = isBack(&fired, reading(10, at: 360), at: 360)
        XCTAssertEqual(alerts.map(\.window.label), ["Extra usage credits"])
        XCTAssertEqual(alerts.first?.standing.map(\.label), ["All models", "Current session"])
    }

    // MARK: - A fresh reading

    /// One reading of the session, taken at `readAt` and looked at at `at`: an answer that is kept
    /// between polls is looked at later than it was taken.
    private func kept(_ percent: Double, resetsAt: TimeInterval?, readAt: TimeInterval) -> ServiceSnapshot {
        claude([session(percent, resetsAt: resetsAt)], at: readAt)
    }

    /// Ruling: "once the stored reset has passed, one fresh reading below 97% is enough". A reading
    /// taken before the reset is not one, however late it is looked at.
    func testAReadingTakenBeforeTheResetIsNotReadAsOneTakenAfterIt() {
        var fired = FiredAlerts()
        _ = isBack(&fired, kept(100, resetsAt: hour, readAt: 0), at: 0)
        XCTAssertEqual(isBack(&fired, kept(0, resetsAt: hour, readAt: hour - 120), at: hour + 60), [])
        XCTAssertEqual(
            isBack(&fired, kept(0, resetsAt: nil, readAt: hour + 90), at: hour + 90).map(\.window.label),
            ["Current session"]
        )
    }

    /// Ruling: a fall ahead of the reset counts when a reading five minutes newer than the first
    /// that showed it agrees. A reading older than the full one shows no fall.
    func testAReadingOlderThanTheFullOneDoesNotStartTheFiveMinutes() {
        var fired = FiredAlerts()
        _ = isBack(&fired, kept(100, resetsAt: 2 * day, readAt: 0), at: 0)
        XCTAssertEqual(isBack(&fired, kept(0, resetsAt: 2 * day, readAt: -600), at: 10), [])
        XCTAssertEqual(isBack(&fired, kept(0, resetsAt: 2 * day, readAt: 60), at: 60), [], "the first fall")
    }

    // MARK: - The marks

    /// Ruling: marks are taken whatever quiet hours and macOS say.
    func testAWindowSeenFullOnlyWhileNothingCouldBeShownIsStillToldWhenItIsBack() {
        for (inQuiet, canDeliver) in [(true, true), (false, false)] {
            var fired = FiredAlerts()
            _ = isBack(
                &fired, claude([session(100, resetsAt: hour)], at: 0), at: 0,
                inQuiet: inQuiet, canDeliver: canDeliver
            )
            let at = hour + 60
            XCTAssertEqual(
                isBack(&fired, claude([session(0)], at: at), at: at).map(\.window.label), ["Current session"],
                "quiet \(inQuiet), deliverable \(canDeliver)"
            )
        }
    }

    /// Ruling: dropped eight days after it was seen full when no reset is named.
    func testAMarkWithNoResetNamedIsDroppedEightDaysAfterItsWindowWasSeenFull() {
        var fired = FiredAlerts()
        _ = isBack(&fired, claude([week(100)], at: 0), at: 0)
        _ = isBack(&fired, claude([], at: 8 * day), at: 8 * day)
        XCTAssertEqual(Set(fired.usedUp.keys), ["claude:seven_day"])
        _ = isBack(&fired, claude([], at: 8 * day + 1), at: 8 * day + 1)
        XCTAssertEqual(fired.usedUp, [:])
    }

    /// Ruling: on load a mark with a date more than forty days ahead is dropped, whichever date it
    /// is, and so is one with a field that is no number.
    func testAStoredMarkIsLeftOutForAnyDateTooFarAheadOrAFieldThatIsNoNumber() {
        let seconds = start.timeIntervalSince1970
        let tooFar = seconds + 40 * day + 1
        let farthest = seconds + 40 * day
        let read: [String: Any] = [
            "claude:below": ["seenAt": seconds, "belowAt": tooFar],
            "claude:next": ["seenAt": seconds, "waitsWith": 3.0, "nextResetsAt": tooFar],
            "claude:word": ["seenAt": seconds, "resetsAt": "tomorrow"] as [String: Any],
            "claude:kept": ["seenAt": seconds, "belowAt": farthest, "nextResetsAt": farthest],
        ]
        XCTAssertEqual(Array(FiredAlerts.usedUp(stored: read, now: start).keys), ["claude:kept"])
    }

    // MARK: - A week

    /// The average pace is counted since the week began: its stated length before its reset.
    func testAWeeksPaceIsCountedFromTheLengthTheProviderStates() {
        // Eight days long with five to go: three days old and half used, so three more to the limit.
        let window = Fixture.bucket(
            id: "codex_weekly", percent: 50, resetsAt: time(5 * day), kind: .weekly, windowLength: 8 * day
        )
        XCTAssertEqual(LimitAlertRules.runsOutEarly(window, serviceID: "codex", now: start), 3 * day)
    }

    /// Ruling: "today" or "tomorrow" by the calendar day of the reset.
    func testAMostlyUnusedWeekIsNamedByTheCalendarDayOfItsReset() {
        let lateEvening = time(9 * hour + 25 * 60)  // 23:30
        func banner(resetsIn: TimeInterval) -> (title: String, body: String) {
            let window = Fixture.bucket(
                id: "seven_day", label: "All models", percent: 38,
                resetsAt: lateEvening.addingTimeInterval(resetsIn), kind: .weekly
            )
            return words(LimitAlert(kind: .mostlyUnused, service: "Claude", window: window), now: lateEvening)
        }
        XCTAssertEqual(banner(resetsIn: 20 * 60).title, "Claude — All models resets today, mostly unused")
        XCTAssertEqual(banner(resetsIn: hour).title, "Claude — All models resets tomorrow, mostly unused")
        XCTAssertTrue(banner(resetsIn: hour).body.hasPrefix("Resets tomorrow at "), banner(resetsIn: hour).body)
    }

    // MARK: - The warnings, now decided in the step

    func testAWarningIsSentOnceAndAgainOnlyAfterItsWindowHasFallen() {
        var fired = FiredAlerts()
        func warned(_ percent: Double) -> [LimitAlert.Kind] {
            let taken = LimitAlertRules.take(
                [claude([session(percent)], at: 0)], fired: fired, now: start, isOnline: true, inQuiet: false,
                canDeliver: true, settings: LimitAlertSettings(limits: true)
            )
            fired = taken.fired
            return taken.alerts.map(\.kind)
        }
        XCTAssertEqual(warned(82), [.crossed(level: 80, isFinal: false)])
        XCTAssertEqual(warned(83), [])
        XCTAssertEqual(warned(99), [.crossed(level: 95, isFinal: true)])
        XCTAssertEqual(warned(99), [])
        XCTAssertEqual(warned(3), [])
        XCTAssertEqual(warned(96), [.crossed(level: 95, isFinal: true)])
    }
}
