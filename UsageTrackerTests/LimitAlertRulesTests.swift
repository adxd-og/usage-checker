import XCTest
@testable import Omelette

/// Spec 2026-12-23 features 4.5 § F6: the limit alerts for the plans people have now, each decided
/// from the stored marks and one poll's readings.
final class LimitAlertRulesTests: XCTestCase {
    /// 2026-12-23 14:05 UTC. Every time below is counted in seconds from here.
    private let start = Date(timeIntervalSince1970: 1_798_034_700)
    private let hour: TimeInterval = 3_600
    private let day: TimeInterval = 86_400

    private func time(_ offset: TimeInterval) -> Date { start.addingTimeInterval(offset) }

    /// Claude's week. Without `resetsAt` it names no reset, as right after one.
    private func week(_ percent: Double, resetsAt: TimeInterval? = nil, asOf: TimeInterval? = nil) -> UsageBucket {
        Fixture.bucket(
            id: "seven_day", label: "All models", percent: percent,
            resetsAt: resetsAt.map { time($0) } ?? .distantFuture, kind: .weekly, asOf: asOf.map { time($0) }
        )
    }

    private func session(_ percent: Double, resetsAt: TimeInterval? = nil, asOf: TimeInterval? = nil) -> UsageBucket {
        Fixture.bucket(
            id: "five_hour", label: "Current session", percent: percent,
            resetsAt: resetsAt.map { time($0) } ?? .distantFuture, kind: .session, asOf: asOf.map { time($0) }
        )
    }

    /// A model's own week, which no alert watches.
    private func fable(_ percent: Double, resetsAt: TimeInterval) -> UsageBucket {
        Fixture.bucket(
            id: "seven_day_fable", label: "Fable only", percent: percent, resetsAt: time(resetsAt), kind: .modelSpecific
        )
    }

    /// One poll of Claude at `at`. Its reading is as new as the poll unless `readAt` says otherwise.
    private func poll(
        _ fired: inout FiredAlerts, _ windows: [UsageBucket], at: TimeInterval, readAt: TimeInterval? = nil,
        extraUsage: ExtraUsage? = nil, state: ServiceState = .ok, isOnline: Bool = true, inQuiet: Bool = false,
        wanted: LimitAlertSettings = .init(limits: true, reset: true)
    ) -> [String] {
        let claude = Fixture.snapshot(
            buckets: windows, extraUsage: extraUsage, state: state, at: time(readAt ?? at)
        )
        let taken = LimitAlertRules.take(
            [claude], fired: fired, now: time(at), isOnline: isOnline, inQuiet: inQuiet, canDeliver: true, settings: wanted
        )
        fired = taken.fired
        // The two warnings are `LimitAlertStepTests`' business.
        fired.levels = [:]
        return taken.alerts.filter { if case .crossed = $0.kind { return false } else { return true } }.map(said)
    }

    /// "Claude · A + B; C until 48h": every window it is about, and what it names as still out.
    private func said(_ alert: LimitAlert) -> String {
        let out = alert.standing.map { "; \($0.label) until \(Int($0.back.timeIntervalSince(start) / hour))h" }
        return "\(alert.service) · " + ([alert.window] + alert.others).map(\.label).joined(separator: " + ") + out.joined()
    }

    // MARK: - Is back

    /// Claude names no reset for a window that has just started over: the mark has the old one.
    func testAWindowThatRanOutIsToldOnceWhenItIsBack() {
        var fired = FiredAlerts()
        XCTAssertEqual(poll(&fired, [week(100, resetsAt: 2 * hour)], at: 0), [], "first seen at its limit")
        XCTAssertEqual(Set(fired.usedUp.keys), ["claude:seven_day"])
        XCTAssertEqual(poll(&fired, [week(100, resetsAt: 2 * hour)], at: hour), [])
        XCTAssertEqual(poll(&fired, [week(0)], at: 2 * hour + 60), ["Claude · All models"])
        XCTAssertEqual(poll(&fired, [week(1)], at: 2 * hour + 120), [])
        XCTAssertEqual(fired, FiredAlerts())
    }

    /// Claude Code's status line said 100% after the last answer of the usage endpoint did not.
    func testAReadingOlderThanTheFullOneBringsNothingBack() {
        var fired = FiredAlerts()
        _ = poll(&fired, [week(100, resetsAt: 2 * hour, asOf: 0)], at: 0, readAt: -600)
        XCTAssertEqual(poll(&fired, [week(95, resetsAt: 2 * hour)], at: 3 * hour, readAt: -600), [])
        XCTAssertEqual(poll(&fired, [week(2)], at: 3 * hour + 60), ["Claude · All models"])
    }

    func testASessionIsBackWhileTheWeekHasRoom() {
        var fired = FiredAlerts()
        _ = poll(&fired, [session(100, resetsAt: hour), week(60, resetsAt: 2 * day)], at: 0)
        XCTAssertEqual(
            poll(&fired, [session(0), week(61, resetsAt: 2 * day)], at: hour + 60), ["Claude · Current session"]
        )
    }

    /// Extra usage names no reset and can stay spent until the month ends.
    func testCreditsThatRanOutAreBackOnTheirOwn() {
        func credits(_ percent: Double) -> ExtraUsage {
            ExtraUsage(isEnabled: true, monthlyLimit: 5_000, usedCredits: 50 * percent, utilization: percent)
        }
        var fired = FiredAlerts()
        _ = poll(&fired, [week(100, resetsAt: 2 * hour)], at: 0, extraUsage: credits(100))
        XCTAssertEqual(
            poll(&fired, [week(0)], at: 2 * hour + 60, extraUsage: credits(100)), ["Claude · All models"]
        )
        XCTAssertEqual(Set(fired.usedUp.keys), ["claude:extra_usage"])
        XCTAssertEqual(poll(&fired, [week(1)], at: 3 * hour, extraUsage: credits(10)), [])
        XCTAssertEqual(
            poll(&fired, [week(1)], at: 3 * hour + 300, extraUsage: credits(10)), ["Claude · Extra usage credits"]
        )
    }

    func testAWindowThatRanOutAgainInQuietHoursIsNotTold() {
        var fired = FiredAlerts()
        _ = poll(&fired, [session(100, resetsAt: hour)], at: 0)
        XCTAssertEqual(poll(&fired, [session(0)], at: hour + 60, inQuiet: true), [])
        XCTAssertEqual(poll(&fired, [session(100, resetsAt: 6 * hour)], at: 5 * hour, inQuiet: true), [])
        XCTAssertEqual(poll(&fired, [session(100, resetsAt: 6 * hour)], at: 5.5 * hour), [])
        XCTAssertEqual(poll(&fired, [session(0)], at: 6 * hour + 60), ["Claude · Current session"])
    }

    /// Switching the alert on later must not announce an old return.
    func testAReturnSeenWhileTheSwitchIsOffIsForgotten() {
        var fired = FiredAlerts()
        _ = poll(&fired, [week(100, resetsAt: 2 * hour)], at: 0, wanted: .init())
        XCTAssertEqual(Set(fired.usedUp.keys), ["claude:seven_day"], "that it ran out is a fact, whatever the switch")
        XCTAssertEqual(poll(&fired, [week(0)], at: 2 * hour + 60, wanted: .init()), [])
        XCTAssertEqual(fired, FiredAlerts())
        XCTAssertEqual(poll(&fired, [week(1)], at: 2 * hour + 120), [])
    }

    func testAProviderThatIsNotReportingFiresNothingAndClearsNothing() {
        var fired = FiredAlerts()
        _ = poll(&fired, [week(100, resetsAt: 2 * hour)], at: 0)
        let marked = fired
        for state in [ServiceState.notSignedIn, .notRunning, .unavailable, .error] {
            XCTAssertEqual(poll(&fired, [week(0)], at: 3 * hour, state: state), [], state.rawValue)
            XCTAssertEqual(fired, marked, state.rawValue)
            var none = FiredAlerts()
            XCTAssertEqual(poll(&none, [week(100, resetsAt: day)], at: 3 * hour, state: state), [], state.rawValue)
            XCTAssertEqual(none, FiredAlerts(), state.rawValue)
        }
    }

    /// Antigravity answers from this Mac, so a provider can be reporting with no network.
    func testAPollWithoutANetworkFiresNothingAndClearsNothing() {
        var fired = FiredAlerts()
        _ = poll(&fired, [week(100, resetsAt: 2 * hour)], at: 0)
        let marked = fired
        XCTAssertEqual(poll(&fired, [week(0)], at: 3 * hour, isOnline: false), [])
        XCTAssertEqual(poll(&fired, [], at: 30 * day, isOnline: false), [])
        XCTAssertEqual(fired, marked)
    }

    func testFullIsTheReadingItselfAndBackIsThePercentShown() {
        var fired = FiredAlerts()
        _ = poll(&fired, [week(99.6, resetsAt: 2 * hour)], at: 0)
        XCTAssertEqual(fired, FiredAlerts(), "99.6 prints as 100% and still answers")
        _ = poll(&fired, [week(100, resetsAt: 2 * hour)], at: 60)
        XCTAssertEqual(poll(&fired, [week(96.5)], at: 3 * hour), [], "97% on the screen")
        XCTAssertEqual(poll(&fired, [week(96.4)], at: 3 * hour + 60), ["Claude · All models"])
    }

    /// The window left the reading, and nothing said that it was back.
    func testAMarkIsDroppedEightDaysAfterItsReset() {
        var fired = FiredAlerts()
        _ = poll(&fired, [week(100, resetsAt: 2 * hour)], at: 0)
        XCTAssertEqual(poll(&fired, [], at: 2 * hour + 8 * day), [])
        XCTAssertEqual(Set(fired.usedUp.keys), ["claude:seven_day"])
        XCTAssertEqual(poll(&fired, [week(0)], at: 2 * hour + 8 * day + 1), [])
        XCTAssertEqual(fired, FiredAlerts())
    }

    func testAWindowFullForLongerThanThatKeepsItsMark() {
        var fired = FiredAlerts()
        _ = poll(&fired, [week(100)], at: 0)
        XCTAssertEqual(poll(&fired, [week(100)], at: 9 * day), [])
        XCTAssertEqual(poll(&fired, [week(0)], at: 9 * day + 60), [])
        XCTAssertEqual(poll(&fired, [week(0)], at: 9 * day + 360), ["Claude · All models"])
    }

    /// The clock ran a day ahead when the window was seen at its limit.
    func testAClockPutRightStillBringsTheWindowBack() {
        var fired = FiredAlerts()
        _ = poll(&fired, [week(100, resetsAt: day + 2 * hour)], at: day)
        XCTAssertEqual(poll(&fired, [week(0)], at: 600), [])
        XCTAssertEqual(poll(&fired, [week(0)], at: 900), ["Claude · All models"])
    }

    /// A reset time that wavers, or is missing once, is no news; one that moved is kept.
    func testAMarkThatSaysTheSameIsNotWrittenAgain() {
        var fired = FiredAlerts()
        _ = poll(&fired, [week(100, resetsAt: 2 * hour)], at: 0)
        let marked = fired
        _ = poll(&fired, [week(100, resetsAt: 2 * hour + 0.4)], at: 60)
        _ = poll(&fired, [week(100)], at: 120)
        XCTAssertEqual(fired, marked)
        _ = poll(&fired, [week(100, resetsAt: 2 * day)], at: 180)
        XCTAssertEqual(fired.usedUp["claude:seven_day"]?.resetsAt, time(2 * day).timeIntervalSince1970)
    }

    /// Ahead of the stored reset, or without one, a fall has to stand for five minutes.
    func testAFallAheadOfTheResetHasToStandForFiveMinutes() {
        for reset in [2 * day, nil] {
            var fired = FiredAlerts()
            _ = poll(&fired, [week(100, resetsAt: reset)], at: 0)
            XCTAssertEqual(poll(&fired, [week(0, resetsAt: reset)], at: 60), [])
            XCTAssertEqual(poll(&fired, [week(0, resetsAt: reset)], at: 359), [])
            XCTAssertEqual(poll(&fired, [week(0, resetsAt: reset)], at: 420, readAt: 359), [], "the same reading again")
            XCTAssertEqual(poll(&fired, [week(0, resetsAt: reset)], at: 421, readAt: 360), ["Claude · All models"])
        }
    }

    /// Codex can answer 0% for a window that is still full.
    func testAFullReadingInBetweenForgetsTheFirstFall() {
        var fired = FiredAlerts()
        for (percent, at) in [(100, 0), (0, 60), (100, 120), (0, 400), (100, 460)] as [(Double, TimeInterval)] {
            XCTAssertEqual(poll(&fired, [week(percent, resetsAt: 2 * day)], at: at), [], "at \(at)")
        }
        XCTAssertEqual(Set(fired.usedUp.keys), ["claude:seven_day"])
    }

    /// No window holds another back. What is still out is named in the order a row's "back 14:00"
    /// asks: the session and the week, the later first, then a model's own week.
    func testWhatIsStillAtItsLimitIsNamedWithItsReturn() {
        var fired = FiredAlerts()
        let model = fable(100, resetsAt: 3 * day)
        _ = poll(&fired, [model, session(100, resetsAt: hour), week(100, resetsAt: 2 * day)], at: 0)
        XCTAssertEqual(
            poll(&fired, [model, session(0), week(100, resetsAt: 2 * day)], at: hour + 60),
            ["Claude · Current session; All models until 48h; Fable only until 72h"]
        )
        XCTAssertEqual(Set(fired.usedUp.keys), ["claude:seven_day"], "a model's own week is named, never marked")
        XCTAssertEqual(
            poll(&fired, [model, session(4, resetsAt: 2 * day + hour), week(0)], at: 2 * day + 60),
            ["Claude · All models; Fable only until 72h"]
        )
        XCTAssertEqual(fired, FiredAlerts())
    }

    func testEveryWindowThatCameBackIsNamedInOneBanner() {
        var fired = FiredAlerts()
        _ = poll(&fired, [session(100, resetsAt: 2 * hour), week(100, resetsAt: 2 * hour)], at: 0)
        XCTAssertEqual(poll(&fired, [session(0), week(0)], at: 2 * hour + 60), ["Claude · Current session + All models"])
        XCTAssertEqual(fired, FiredAlerts())
    }

    /// Back at one hour, in quiet hours that end at ten: news only to someone who has not used it since.
    func testAReturnThatWaitedIsToldOnlyIfNobodyUsedTheWindowSince() {
        for (percent, nextReset, isTold, why) in [
            (3, nil, true, "as it came back"),
            (3, 11 * hour, true, "its next reset is ahead"),
            (4, 11 * hour, false, "used since"),
            (0, 6 * hour, false, "the window after it is over too"),
        ] as [(Double, TimeInterval?, Bool, String)] {
            var fired = FiredAlerts()
            _ = poll(&fired, [session(100, resetsAt: hour)], at: 0)
            XCTAssertEqual(poll(&fired, [session(3)], at: hour + 60, inQuiet: true), [], why)
            XCTAssertEqual(poll(&fired, [session(3, resetsAt: nextReset)], at: 2 * hour, inQuiet: true), [], why)
            XCTAssertEqual(Set(fired.usedUp.keys), ["claude:five_hour"], why)
            XCTAssertEqual(
                poll(&fired, [session(percent, resetsAt: nextReset)], at: 10 * hour),
                isTold ? ["Claude · Current session"] : [], why
            )
            XCTAssertEqual(fired, FiredAlerts(), why)
        }
    }

    /// The pay-as-you-go budget is a sum the user set: nothing ran out, nothing comes back.
    func testTheUsersOwnBudgetIsNeverMarked() {
        var fired = FiredAlerts()
        let budget = Fixture.bucket(
            id: AppState.payAsYouGoBudgetBucketID, label: "Weekly budget", percent: 100, kind: .weekly
        )
        XCTAssertEqual(poll(&fired, [budget], at: 0), [])
        XCTAssertEqual(fired, FiredAlerts())
    }

    func testAWindowTheStatusLineKeepsCurrentIsBackWhileClaudeFails() {
        var fired = FiredAlerts()
        _ = poll(&fired, [session(100, resetsAt: hour, asOf: 0)], at: 0, readAt: -3 * hour, state: .error)
        XCTAssertEqual(Set(fired.usedUp.keys), ["claude:five_hour"])
        XCTAssertEqual(
            poll(
                &fired, [session(0, resetsAt: 6 * hour, asOf: hour + 30)], at: hour + 60, readAt: -3 * hour, state: .error
            ),
            ["Claude · Current session"]
        )
    }

    /// The page shows its Timing section by the same rule.
    func testNoTimingAlertIsOfferedWithoutTheLimitWarnings() {
        XCTAssertTrue(LimitAlertSettings(limits: true).offersTiming)
        XCTAssertFalse(LimitAlertSettings(reset: true).offersTiming)
        for wanted in [LimitAlertSettings(limits: true), LimitAlertSettings(reset: true)] {
            var fired = FiredAlerts()
            _ = poll(&fired, [week(100, resetsAt: 2 * hour)], at: 0, wanted: wanted)
            XCTAssertEqual(poll(&fired, [week(0)], at: 2 * hour + 60, wanted: wanted), [])
            XCTAssertEqual(fired, FiredAlerts())
        }
    }

    /// What the pacing says of Claude's session ten minutes before a reset.
    private func nudge(
        _ fired: FiredAlerts, percent: Double, resetsAt: TimeInterval, wanted: Bool = true
    ) -> PacingAdvice? {
        Analytics.pacingAdvice(
            percent: percent, untilReset: 600, prediction: nil, leadSeconds: 2_700, resetLeadSeconds: 900,
            highWaterMark: 80, wantsPace: true,
            wantsReset: LimitAlertRules.saysAboutToReset(
                "claude:five_hour", resetsAt: time(resetsAt), wanted: wanted, fired: fired
            )
        )
    }

    /// "Is back" follows a quarter of an hour later: one of the two is enough.
    func testAWindowThatRanOutDoesNotAlsoSayThatItResetsSoon() {
        var fired = FiredAlerts()
        XCTAssertEqual(nudge(fired, percent: 100, resetsAt: 600), .aboutToReset)
        XCTAssertNil(nudge(fired, percent: 100, resetsAt: 600, wanted: false))
        _ = poll(&fired, [session(100, resetsAt: 600)], at: 0)
        XCTAssertNil(nudge(fired, percent: 100, resetsAt: 600))
        XCTAssertNil(nudge(fired, percent: 98, resetsAt: 601), "the same window, a second later")
    }

    func testALaterWindowStillSaysThatItResetsSoonWhileAnOldMarkStands() {
        var fired = FiredAlerts()
        _ = poll(&fired, [session(100, resetsAt: 600)], at: 0)
        XCTAssertEqual(nudge(fired, percent: 85, resetsAt: 600 + 5 * hour), .aboutToReset)
    }

    // MARK: - A week

    /// The kind is not the test: Grok's and Mistral's `.weekly` are months, the budget has no reset.
    func testWhichWindowsAreAWeekLong() {
        func isWeek(_ service: String, _ id: String, length: TimeInterval?, kind: BucketKind = .weekly) -> Bool {
            LimitAlertRules.isWeekLong(
                Fixture.bucket(id: id, percent: 60, resetsAt: time(2 * day), kind: kind, windowLength: length),
                serviceID: service
            )
        }
        XCTAssertTrue(isWeek("claude", "seven_day", length: nil), "Claude states no length")
        XCTAssertTrue(isWeek("codex", "codex_weekly", length: 7 * day))
        XCTAssertTrue(isWeek("antigravity", "antigravity_gemini", length: 7 * day))
        XCTAssertTrue(isWeek("codex", "codex_weekly", length: 6 * day))
        XCTAssertTrue(isWeek("codex", "codex_weekly", length: 8 * day))

        XCTAssertFalse(isWeek("codex", "codex_weekly", length: 6 * day - 60))
        XCTAssertFalse(isWeek("codex", "codex_weekly", length: 8 * day + 60))
        XCTAssertFalse(isWeek("codex", "codex_weekly", length: 30 * day), "the free plan's month")
        XCTAssertFalse(isWeek("claude", "five_hour", length: nil, kind: .session))
        XCTAssertFalse(isWeek("grok", "grok_credits", length: 30 * day))
        XCTAssertFalse(isWeek("grok", "grok_credits", length: nil), "a billing period of unknown length")
        XCTAssertTrue(isWeek("grok", "grok_credits", length: 7 * day), "a period stated as seven days")
        XCTAssertFalse(isWeek("claude", "fourteen_day", length: nil), "a key that names another length")
        XCTAssertFalse(isWeek("mistral", "mistral_vibe", length: 31 * day))
        XCTAssertFalse(isWeek("claude", AppState.payAsYouGoBudgetBucketID, length: nil), "the user's own budget")
        XCTAssertFalse(isWeek("claude", "seven_day_promotional", length: nil))
    }

    private let early = LimitAlertSettings(limits: true, pace: true)

    /// Three days old and half used, a week ends in three more: a day before its reset.
    func testAWeekThatRunsOutBeforeItsResetIsToldOnce() {
        var fired = FiredAlerts()
        XCTAssertEqual(poll(&fired, [week(50, resetsAt: 4 * day)], at: 0, wanted: early), ["Claude · All models"])
        XCTAssertEqual(poll(&fired, [week(52, resetsAt: 4 * day + 1)], at: 60, wanted: early), [], "a second later")
        XCTAssertEqual(poll(&fired, [week(54, resetsAt: 4 * day - hour)], at: 2 * hour, wanted: early), [], "an hour earlier")
        XCTAssertEqual(
            poll(&fired, [week(60, resetsAt: 11 * day)], at: 7 * day, wanted: early), ["Claude · All models"], "the next week"
        )
    }

    /// A plan change can move a week's reset. By less than a day it is the same week.
    func testAResetMovedByMoreThanADayIsToldAgain() {
        var fired = FiredAlerts()
        XCTAssertEqual(poll(&fired, [week(60, resetsAt: 4 * day)], at: 0, wanted: early), ["Claude · All models"])
        XCTAssertEqual(poll(&fired, [week(60, resetsAt: 5 * day - 60)], at: 60, wanted: early), [])
        XCTAssertEqual(poll(&fired, [week(60, resetsAt: 5 * day + 60)], at: 120, wanted: early), ["Claude · All models"])
    }

    /// Seconds to the limit for a week of this age at its average pace, when that is news.
    private func toLimit(_ percent: Double, age: TimeInterval) -> TimeInterval? {
        LimitAlertRules.runsOutEarly(week(percent, resetsAt: 7 * day - age), serviceID: "claude", now: start)
    }

    func testAWeekRunsOutEarlyOnlyMoreThanTwelveHoursAhead() {
        XCTAssertEqual(toLimit(50, age: 3 * day), 3 * day)
        XCTAssertNil(toLimit(50, age: 78 * hour), "exactly twelve hours before the reset")
        XCTAssertEqual(toLimit(50, age: 78 * hour - 60), 78 * hour - 60)
    }

    func testAWeekHasAPaceOnceItIsADayOldAndHalfUsed() {
        XCTAssertNil(toLimit(60, age: day - 1))
        XCTAssertEqual(toLimit(60, age: day) ?? 0, 16 * hour, accuracy: 0.001)
        XCTAssertNil(toLimit(49.4, age: 3 * day), "49% on the screen")
        XCTAssertNotNil(toLimit(49.5, age: 3 * day), "50% on the screen")
        XCTAssertNil(toLimit(100, age: 3 * day), "it has run out")
        XCTAssertNil(toLimit(60, age: 7 * day + 1), "its reset has passed")
        XCTAssertNil(LimitAlertRules.runsOutEarly(week(60), serviceID: "claude", now: start), "no reset named")
    }

    /// It is worked out anew once it can be shown, so a week that slowed down says nothing.
    func testTheWeeksWarningWaitsForQuietHoursAndIsSentIfStillTrue() {
        var fired = FiredAlerts()
        XCTAssertEqual(poll(&fired, [week(50, resetsAt: 4 * day)], at: 0, inQuiet: true, wanted: early), [])
        XCTAssertEqual(fired, FiredAlerts(), "nothing was sent, so nothing is remembered")
        var slowed = fired
        XCTAssertEqual(poll(&slowed, [week(50, resetsAt: 4 * day)], at: 9 * hour, wanted: early), [])
        XCTAssertEqual(poll(&fired, [week(55, resetsAt: 4 * day)], at: 9 * hour, wanted: early), ["Claude · All models"])
    }

    func testAWeekNobodyReadOrAskedAboutSaysNothing() {
        let windows = [week(80, resetsAt: 4 * day)]
        var fired = FiredAlerts()
        XCTAssertEqual(poll(&fired, windows, at: 0, state: .error, wanted: early), [])
        XCTAssertEqual(poll(&fired, windows, at: 0, isOnline: false, wanted: early), [])
        XCTAssertEqual(poll(&fired, windows, at: 0, wanted: .init()), [])
        let fable = Fixture.bucket(
            id: "seven_day_fable", label: "Fable only", percent: 80, resetsAt: time(4 * day), kind: .modelSpecific
        )
        XCTAssertEqual(poll(&fired, [week(10, resetsAt: 4 * day), fable], at: 0, wanted: early), [], "not watched")
        XCTAssertEqual(fired, FiredAlerts())
    }

    private let unused = LimitAlertSettings(limits: true, unusedWeek: true)

    func testAWeekThatEndsMostlyUnusedIsToldOnceTheDayBefore() {
        var fired = FiredAlerts()
        XCTAssertEqual(poll(&fired, [week(31, resetsAt: 2 * day)], at: 0, wanted: unused), [])
        XCTAssertEqual(poll(&fired, [week(31, resetsAt: 2 * day)], at: day, wanted: .init(limits: true, reset: true, pace: true)), [])
        XCTAssertEqual(poll(&fired, [week(31, resetsAt: 2 * day)], at: day, wanted: unused), ["Claude · All models"])
        XCTAssertEqual(poll(&fired, [week(31, resetsAt: 2 * day + 1)], at: day + 60, wanted: unused), [], "a second later")
        XCTAssertEqual(poll(&fired, [week(8, resetsAt: 9 * day)], at: 8 * day, wanted: unused), ["Claude · All models"])
    }

    func testMostlyUnusedIsMoreThanHalfLeftWithinADay() {
        func ends(_ percent: Double, in left: TimeInterval?) -> Bool {
            LimitAlertRules.endsMostlyUnused(week(percent, resetsAt: left), serviceID: "claude", now: start)
        }
        XCTAssertTrue(ends(49.4, in: day), "exactly 24 hours")
        XCTAssertFalse(ends(49.4, in: day + 1))
        XCTAssertFalse(ends(50, in: hour), "exactly half")
        XCTAssertFalse(ends(49.5, in: hour), "50% on the screen")
        XCTAssertTrue(ends(0, in: 1))
        XCTAssertFalse(ends(0, in: 0), "it resets now")
        XCTAssertFalse(ends(0, in: nil), "no reset named")
        XCTAssertFalse(LimitAlertRules.endsMostlyUnused(
            Fixture.bucket(id: "grok_credits", percent: 10, resetsAt: time(hour), kind: .weekly, windowLength: 30 * day),
            serviceID: "grok", now: start
        ), "a month")
    }

    /// Quiet hours hold it while the reset is ahead; once that has passed there is nothing to use up.
    func testAMostlyUnusedWeekWaitsForQuietHoursUntilItsReset() {
        var fired = FiredAlerts()
        XCTAssertEqual(poll(&fired, [week(20, resetsAt: 10 * hour)], at: 0, inQuiet: true, wanted: unused), [])
        XCTAssertEqual(fired, FiredAlerts())
        var past = fired
        XCTAssertEqual(poll(&past, [week(0, resetsAt: 7 * day + 10 * hour)], at: 11 * hour, wanted: unused), [])
        XCTAssertEqual(poll(&fired, [week(20, resetsAt: 10 * hour)], at: 9 * hour, wanted: unused), ["Claude · All models"])
    }

    /// A bonus pool that ran dry hands over to the plan's own windows.
    func testAPoolThatRanDryIsNoLimit() {
        var fired = FiredAlerts()
        let credits = Fixture.bucket(
            id: "iguana_necktie", label: "Cloud session credits", percent: 100,
            credit: CreditPool(usedDollars: 250, limitDollars: 250)
        )
        let promo = Fixture.bucket(id: "seven_day_promotional", label: "Bonus", percent: 100, kind: .weekly)
        _ = poll(&fired, [week(40, resetsAt: 2 * day), credits, promo], at: 0)
        XCTAssertEqual(fired, FiredAlerts())
    }
}
