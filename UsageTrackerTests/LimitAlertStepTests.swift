import XCTest
@testable import Omelette

/// Spec 2026-12-23 features 4.5 § F6: which switch governs which limit alert, and when none is sent.
/// One poll in which every kind is due, each from a provider of its own, so that a name that is
/// missing says what was held back.
final class LimitAlertStepTests: XCTestCase {
    /// 2026-12-23 14:05 UTC.
    private let now = Date(timeIntervalSince1970: 1_798_034_700)
    private let day: TimeInterval = 86_400
    private let all = LimitAlertSettings(limits: true, reset: true, pace: true, unusedWeek: true)

    private func provider(_ id: String, _ window: UsageBucket) -> ServiceSnapshot {
        Fixture.snapshot(id: id, buckets: [window], at: now)
    }

    /// Grok's month is past the final warning; Claude's session ran out and starts over.
    private var due: [ServiceSnapshot] {
        [
            provider("grok", Fixture.bucket(
                id: "grok_credits", percent: 96, resetsAt: now.addingTimeInterval(9 * day), kind: .weekly,
                windowLength: 30 * day
            )),
            provider("claude", Fixture.bucket(id: "five_hour", percent: 0, kind: .session)),
            // Three days old and 60% used: out two days before it resets.
            provider("codex", Fixture.bucket(
                id: "codex_weekly", percent: 60, resetsAt: now.addingTimeInterval(4 * day), kind: .weekly,
                windowLength: 7 * day
            )),
            provider("antigravity", Fixture.bucket(
                id: "antigravity_gemini", percent: 10, resetsAt: now.addingTimeInterval(0.4 * day), kind: .weekly,
                windowLength: 7 * day
            )),
        ]
    }

    private let ranOut = FiredAlerts(usedUp: [
        "claude:five_hour": UsedUpMark(resetsAt: 1_798_034_640, seenAt: 1_798_030_000)
    ])

    private func poll(
        _ settings: LimitAlertSettings, fired: FiredAlerts? = nil, isOnline: Bool = true, inQuiet: Bool = false,
        canDeliver: Bool = true
    ) -> (alerts: [LimitAlert], fired: FiredAlerts) {
        LimitAlertRules.take(
            due, fired: fired ?? ranOut, now: now, isOnline: isOnline, inQuiet: inQuiet, canDeliver: canDeliver,
            settings: settings
        )
    }

    func testEachSwitchGovernsItsOwnAlertAndNoOther() {
        let everyone = due.map(\.displayName)
        XCTAssertEqual(poll(all).alerts.map(\.service), everyone)
        let switches: [(field: WritableKeyPath<LimitAlertSettings, Bool>, governs: String)] = [
            (\.reset, "Claude"),
            (\.pace, "Codex"),
            (\.unusedWeek, "Antigravity"),
        ]
        for one in switches {
            var settings = all
            settings[keyPath: one.field] = false
            XCTAssertEqual(poll(settings).alerts.map(\.service), everyone.filter { $0 != one.governs })
        }
        var settings = all
        settings.limits = false
        XCTAssertEqual(poll(settings).alerts, [], "no timing alert without the limit warnings")
    }

    /// Quiet hours, or a macOS that would not show a banner: what is due waits.
    func testNothingIsSentOrForgottenWhileItCannotBeShown() {
        for (inQuiet, canDeliver) in [(true, true), (false, false), (true, false)] {
            let held = poll(all, inQuiet: inQuiet, canDeliver: canDeliver)
            XCTAssertEqual(held.alerts, [])
            XCTAssertEqual(poll(all, fired: held.fired).alerts, poll(all).alerts)
        }
        XCTAssertEqual(poll(all, isOnline: false).alerts.map(\.service), ["Grok"], "a warning needs no network, as before")
    }

    /// The alerts ask the window: current for an hour after its own reading, and until its reset.
    func testALimitTheStatusLineKeepsCurrentWarnsWhileClaudeFails() {
        func said(_ claude: ServiceSnapshot) -> [LimitAlert.Kind] {
            LimitAlertRules.take(
                [claude], fired: FiredAlerts(), now: now, isOnline: true, inQuiet: false, canDeliver: true, settings: all
            ).alerts.map(\.kind)
        }
        XCTAssertEqual(
            said(Fixture.claudeFedByTheStatusLine(minutesAgo: 2, now: now, session: 95)), [.crossed(level: 95, isFinal: true)]
        )
        XCTAssertEqual(said(Fixture.claudeFedByTheStatusLine(minutesAgo: 2, now: now, sessionResetsIn: -1)), [], "past its reset")
        XCTAssertEqual(said(Fixture.claudeFedByTheStatusLine(minutesAgo: 61, now: now)), [], "read 61 minutes ago")
    }

    /// `defaults write` stores what no stepper can; the step reads it into its range itself.
    func testWarningsStoredOutsideTheirRangeAreReadIntoIt() {
        for (first, final, percent, expected) in [
            (-5, 1, 80, .crossed(level: 80, isFinal: true)),
            (100_000, 100_000, 99, .crossed(level: 99, isFinal: true)),
            (100_000, 100_000, 90, .crossed(level: 90, isFinal: false)),
        ] as [(Int, Int, Double, LimitAlert.Kind)] {
            let claude = provider("claude", Fixture.bucket(id: "five_hour", percent: percent, kind: .session))
            let taken = LimitAlertRules.take(
                [claude], fired: FiredAlerts(), now: now, isOnline: true, inQuiet: false, canDeliver: true,
                settings: LimitAlertSettings(limits: true, firstWarning: first, finalWarning: final)
            )
            XCTAssertEqual(taken.alerts.map(\.kind), [expected])
        }
    }

    /// The others are about hours and days, and do not break through Focus.
    func testOnlyTheFinalWarningIsCritical() {
        XCTAssertEqual(poll(all).alerts.filter(\.isCritical).map(\.service), ["Grok"])
        let first = LimitAlert(kind: .crossed(level: 80, isFinal: false), service: "Claude", window: Fixture.bucket(id: "five_hour"))
        XCTAssertFalse(first.isCritical)
    }
}
