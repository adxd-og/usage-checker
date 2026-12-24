import XCTest
@testable import Omelette

/// The selection rule alone — the notification centre is deliberately out of reach
/// here, so what's tested is which windows are allowed to page the user.
final class UsageNotifierRulesTests: XCTestCase {
    func testModelScopedAndPromotionalWindowsNeverAlertForClaude() {
        let service = Fixture.snapshot(
            id: "claude",
            buckets: [
                Fixture.bucket(id: "five_hour", percent: 40, kind: .session),
                Fixture.bucket(id: "seven_day", percent: 55, kind: .weekly),
                Fixture.bucket(id: "seven_day_fable", percent: 97, kind: .modelSpecific),
                // Weekly, so only the promo rule keeps it out.
                Fixture.bucket(id: "seven_day_promotional", percent: 99, kind: .weekly),
            ]
        )

        let ids = UsageNotifier.watchableBuckets(for: service).map(\.id)
        XCTAssertEqual(ids, ["five_hour", "seven_day"])
        XCTAssertFalse(ids.contains("seven_day_fable"), "a model-scoped cap informs, it doesn't page")
        XCTAssertFalse(ids.contains("seven_day_promotional"), "a free bonus running dry costs nothing")
    }

    func testAServiceWithOnlyModelScopedWindowsAlertsOnThem() {
        // Gemini's Pro/Flash daily quotas ARE its limits — excluding them would mean
        // the provider could never alert at all.
        let gemini = Fixture.snapshot(
            id: "gemini",
            plan: "Gemini Pro",
            buckets: [
                Fixture.bucket(id: "gemini_pro", percent: 91, kind: .modelSpecific),
                Fixture.bucket(id: "gemini_flash", percent: 12, kind: .modelSpecific),
            ]
        )

        XCTAssertEqual(
            UsageNotifier.watchableBuckets(for: gemini).map(\.id),
            ["gemini_pro", "gemini_flash"]
        )
    }

    func testEnabledExtraUsageIsAppendedAsAWindow() {
        let service = Fixture.snapshot(
            id: "claude",
            plan: "Enterprise",
            buckets: [Fixture.bucket(id: "five_hour", percent: 40, kind: .session)],
            extraUsage: ExtraUsage(isEnabled: true, monthlyLimit: 200, usedCredits: 156.4, utilization: 78.2)
        )

        let watchable = UsageNotifier.watchableBuckets(for: service)
        XCTAssertEqual(watchable.map(\.id), ["five_hour", "extra_usage"])
        let extra = watchable[1]
        XCTAssertEqual(extra.label, "Spend limit")
        XCTAssertEqual(extra.utilization, 78.2)
        XCTAssertEqual(extra.kind, .other)
    }

    func testDisabledExtraUsageIsNotAppended() {
        let service = Fixture.snapshot(
            id: "claude",
            buckets: [Fixture.bucket(id: "five_hour", percent: 40, kind: .session)],
            extraUsage: ExtraUsage(isEnabled: false, monthlyLimit: 200, usedCredits: 156.4, utilization: 78.2)
        )

        XCTAssertEqual(UsageNotifier.watchableBuckets(for: service).map(\.id), ["five_hour"])
    }

    func testAServiceWithNothingButPromotionalPoolsNeverAlerts() {
        let service = Fixture.snapshot(
            id: "claude",
            buckets: [Fixture.bucket(id: "seven_day_promotional", percent: 100, kind: .weekly)]
        )

        XCTAssertTrue(UsageNotifier.watchableBuckets(for: service).isEmpty)
    }

    func testExtraUsageOnASubscriptionPlanIsCreditsNotASpendLimit() {
        let service = Fixture.snapshot(
            id: "claude",
            plan: "Max 20x",
            buckets: [Fixture.bucket(id: "five_hour", percent: 40, kind: .session)],
            extraUsage: ExtraUsage(isEnabled: true, monthlyLimit: 50, usedCredits: 12.5, utilization: 25)
        )

        let extra = UsageNotifier.watchableBuckets(for: service).last
        XCTAssertEqual(extra?.id, "extra_usage")
        XCTAssertEqual(extra?.label, "Extra usage credits")
    }

    func testAnAccountWithOnlyPromoAndScopedWindowsFallsBackToTheScopedOnes() {
        // The promo pool is excluded at both stages, so the model-scoped caps are what's
        // left — better than never alerting at all on such an account.
        let service = Fixture.snapshot(
            id: "claude",
            buckets: [
                Fixture.bucket(id: "seven_day_promotional", percent: 99, kind: .weekly),
                Fixture.bucket(id: "seven_day_opus", percent: 88, kind: .modelSpecific),
                Fixture.bucket(id: "seven_day_fable", percent: 12, kind: .modelSpecific),
            ]
        )

        XCTAssertEqual(
            UsageNotifier.watchableBuckets(for: service).map(\.id),
            ["seven_day_opus", "seven_day_fable"]
        )
    }

    func testAPromoPoolIsRecognizedByItsLabelAlone() {
        // Server-side naming isn't guaranteed to carry "promo" in the key.
        let service = Fixture.snapshot(
            id: "claude",
            buckets: [
                Fixture.bucket(id: "five_hour", percent: 40, kind: .session),
                Fixture.bucket(id: "bonus_grant", label: "Promotional credits", percent: 99, kind: .weekly),
            ]
        )

        XCTAssertEqual(UsageNotifier.watchableBuckets(for: service).map(\.id), ["five_hour"])
    }

    func testACloudSessionCreditPoolNeverAlerts() {
        // At 92 % the pool would page "almost at the limit" over money the account still
        // has; when it runs dry the plan's windows take over and alert on their own.
        let service = Fixture.snapshot(
            id: "claude",
            buckets: [
                Fixture.bucket(id: "five_hour", percent: 7, kind: .session),
                Fixture.bucket(id: "seven_day", percent: 69, kind: .weekly),
                Fixture.bucket(id: "seven_day_fable", percent: 20, kind: .modelSpecific),
                Fixture.cloudCredits,
            ]
        )
        XCTAssertEqual(UsageNotifier.watchableBuckets(for: service).map(\.id), ["five_hour", "seven_day"])
    }

    func testAnAccountWithNothingButACreditPoolNeverAlerts() {
        let service = Fixture.snapshot(id: "claude", buckets: [Fixture.cloudCredits])
        XCTAssertTrue(UsageNotifier.watchableBuckets(for: service).isEmpty)
    }
}

/// The threshold rule's hysteresis. A percentage sitting on a threshold used to alert
/// again every couple of minutes as it rounded across it.
final class UsageNotifierThresholdTests: XCTestCase {
    private func outcome(_ percent: Int, lastFired: Int) -> UsageNotifier.ThresholdOutcome {
        UsageNotifier.thresholdOutcome(percent: percent, lastFired: lastFired, mid: 80, high: 95)
    }

    /// Replays a series of readings and returns the levels that actually alerted.
    private func firedLevels(_ readings: [Int]) -> [Int] {
        var lastFired = 0
        var fired: [Int] = []
        for p in readings {
            switch outcome(p, lastFired: lastFired) {
            case .fire(let level):
                fired.append(level)
                lastFired = level
            case .rearm(let level):
                lastFired = level
            case .unchanged:
                break
            }
        }
        return fired
    }

    func testHoveringOnAThresholdAlertsOnce() {
        XCTAssertEqual(firedLevels([80, 79, 80, 79, 80]), [80])
    }

    func testARealRetreatArmsTheThresholdAgain() {
        XCTAssertEqual(firedLevels([80, 70, 80]), [80, 80])
    }

    func testTheHigherThresholdAlertsOnTopOfTheLowerOne() {
        XCTAssertEqual(firedLevels([82, 96]), [80, 95])
    }

    func testFallingBackToTheLowerBandRearmsOnlyTheHigherAlert() {
        // 96 → 90 → 97: the 95% alert is worth repeating, the 80% one is not.
        XCTAssertEqual(firedLevels([96, 90, 97]), [95, 95])
    }

    func testTheEdgeOfTheRearmBandStillCounts() {
        // 3 points is the margin, so 77 is still "on" 80 and 76 is a retreat.
        XCTAssertEqual(outcome(77, lastFired: 80), .unchanged)
        XCTAssertEqual(outcome(76, lastFired: 80), .rearm(level: 0))
    }

    func testNothingHappensBelowBothThresholds() {
        XCTAssertEqual(firedLevels([10, 40, 79]), [])
    }
}

/// Spec 2026-12-23 UX pass § U5, S31 and S32: the limit banners write a length and a percent as
/// every other surface does.
final class UsageNotifierLimitWordsTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_798_034_700)

    func testACrossedThresholdNamesTheLimitTheLevelAndTheReset() {
        XCTAssertEqual(
            UsageNotifier.thresholdTitle(service: "Claude", window: "All models", level: 80, mode: .used),
            "Claude — All models at 80% used"
        )
        XCTAssertEqual(
            UsageNotifier.thresholdBody(percent: 81.6, resetsAt: now.addingTimeInterval(70 * 60), mode: .used, now: now),
            "Currently 82% used. Resets in 1h 10m."
        )
        XCTAssertEqual(
            UsageNotifier.thresholdBody(percent: 81.6, resetsAt: now.addingTimeInterval(3 * 86_400), mode: .used, now: now),
            "Currently 82% used. Resets in 3d."
        )
        XCTAssertEqual(
            UsageNotifier.thresholdBody(percent: 81.6, resetsAt: now.addingTimeInterval(30), mode: .used, now: now),
            "Currently 82% used. Resets in 1m."
        )
    }

    /// Spec 2026-12-23 UX pass § U2, O7 and S13: "Currently 82%" read as 82 % left to somebody who
    /// counts down. The level is the setting's, turned the same way.
    func testABannerCountsDownWhenTheAppDoes() {
        XCTAssertEqual(
            UsageNotifier.thresholdTitle(service: "Claude", window: "All models", level: 80, mode: .remaining),
            "Claude — All models at 20% left"
        )
        XCTAssertEqual(
            UsageNotifier.thresholdBody(percent: 81.6, resetsAt: now.addingTimeInterval(70 * 60), mode: .remaining, now: now),
            "Currently 18% left. Resets in 1h 10m."
        )
        XCTAssertEqual(
            UsageNotifier.aboutToResetBody(percent: 91.4, mode: .remaining), "Currently 9% left. It's about to start over."
        )
    }

    func testAWindowWithNoResetSaysNothingAboutOne() {
        XCTAssertEqual(
            UsageNotifier.thresholdBody(percent: 95, resetsAt: .distantFuture, mode: .used, now: now), "Currently 95% used."
        )
    }

    func testAWindowAboutToStartOverSaysWhen() {
        XCTAssertEqual(
            UsageNotifier.aboutToResetTitle(service: "Claude", window: "Current session", untilReset: 12 * 60 + 30),
            "Claude — Current session resets in 12m"
        )
        XCTAssertEqual(
            UsageNotifier.aboutToResetBody(percent: 91.4, mode: .used), "Currently 91% used. It's about to start over."
        )
    }

    func testAFastWindowSaysBothLengths() {
        XCTAssertEqual(
            UsageNotifier.burningFastBody(secondsToLimit: 35 * 60, untilReset: 2 * 3_600),
            "At this pace you'll reach the limit in about 35m, and it doesn't reset for another 2h."
        )
        XCTAssertEqual(
            UsageNotifier.burningFastBody(secondsToLimit: 20, untilReset: 4 * 3_600 + 5 * 60),
            "At this pace you'll reach the limit in about 1m, and it doesn't reset for another 4h 5m."
        )
    }
}

/// Quiet hours, hour by hour (spec 2026-12-23 UX pass § U2, O34).
final class UsageNotifierQuietHoursTests: XCTestCase {
    private func quiet(_ hours: ClosedRange<Int>, from start: Int, to end: Int, enabled: Bool = true) -> [Int] {
        hours.filter { UsageNotifier.isQuiet(hour: $0, enabled: enabled, start: start, end: end) }
    }

    func testQuietHoursWrapOverMidnight() {
        XCTAssertEqual(quiet(0...23, from: 23, to: 9), Array(0...8) + [23])
        XCTAssertEqual(quiet(0...23, from: 1, to: 6), Array(1...5))
        XCTAssertEqual(quiet(0...23, from: 7, to: 7), [], "equal ends are no quiet hours")
        XCTAssertEqual(quiet(0...23, from: 23, to: 9, enabled: false), [])
    }

    func testASummaryInsideQuietHoursWaitsForTheirEndOnTheSameDay() {
        func arrival(_ hour: Int, from start: Int = 23, to end: Int = 9, enabled: Bool = true) -> Int? {
            UsageNotifier.dailySummaryArrival(hour: hour, quietEnabled: enabled, quietStart: start, quietEnd: end)
        }
        XCTAssertEqual(arrival(9), 9)
        XCTAssertEqual(arrival(7), 9)
        XCTAssertNil(arrival(23), "the day it belongs to ends first")
        XCTAssertEqual(arrival(23, enabled: false), 23)
        XCTAssertNil(arrival(30))
    }

    /// The menu offers the day's hours; `defaults write` reaches others.
    func testAStoredSummaryHourIsReadIntoTheDay() {
        for (stored, read) in [(-3, 0), (-1, 0), (0, 0), (1, 1), (9, 9), (22, 22), (23, 23), (24, 23), (30, 23)] {
            XCTAssertEqual(UsageNotifier.summaryHour(stored: stored), read, "stored \(stored)")
        }
    }
}

/// The daily summary's "have I already sent one today?" key.
final class UsageNotifierDayKeyTests: XCTestCase {
    private let tokyo = {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Asia/Tokyo")!
        return cal
    }()

    /// 2026-08-27 00:30 in Tokyo — still 2026-08-26 in GMT, which is the whole point.
    private var earlyMorningInTokyo: Date {
        var c = DateComponents()
        c.year = 2026
        c.month = 8
        c.day = 27
        c.hour = 0
        c.minute = 30
        return tokyo.date(from: c)!
    }

    func testTheKeyIsTheLocalCalendarDay() {
        // The old key rendered the local midnight as a GMT timestamp, so the string it
        // stored named the previous day.
        XCTAssertEqual(UsageNotifier.dayKey(for: earlyMorningInTokyo, calendar: tokyo), "2026-08-27")
    }

    func testAKeyMatchesTheDayItWasWrittenFor() {
        let day = earlyMorningInTokyo
        let key = UsageNotifier.dayKey(for: day, calendar: tokyo)
        XCTAssertTrue(UsageNotifier.isSameDay(storedKey: key, as: day, calendar: tokyo))
    }

    func testYesterdaysKeyDoesNotMatchToday() {
        let day = earlyMorningInTokyo
        let yesterday = day.addingTimeInterval(-24 * 3600)
        XCTAssertFalse(
            UsageNotifier.isSameDay(
                storedKey: UsageNotifier.dayKey(for: yesterday, calendar: tokyo),
                as: day,
                calendar: tokyo
            )
        )
    }

    func testTheKeyAnOlderBuildWroteIsStillUnderstood() {
        // Older builds stored `ISO8601DateFormatter().string(from: startOfDay)`.
        // Without this the upgrade would send a second summary on the day it happens.
        let day = earlyMorningInTokyo
        let startOfDay = tokyo.startOfDay(for: day)
        let legacyKey = ISO8601DateFormatter().string(from: startOfDay)

        XCTAssertNotEqual(legacyKey, UsageNotifier.dayKey(for: day, calendar: tokyo))
        XCTAssertTrue(UsageNotifier.isSameDay(storedKey: legacyKey, as: day, calendar: tokyo))
    }

    func testNothingStoredMeansNothingSent() {
        XCTAssertFalse(UsageNotifier.isSameDay(storedKey: "", as: Date(), calendar: tokyo))
        XCTAssertFalse(UsageNotifier.isSameDay(storedKey: "not a date", as: Date(), calendar: tokyo))
    }
}

/// Release 4.5 fix list § G2, item 59: how long before a limit runs out the pace alert speaks. The
/// stored minutes can be any number (`defaults write`, a damaged file), and none may trap.
final class PaceAlertLeadTests: XCTestCase {
    func testAStoredLeadIsReadBetweenFiveMinutesAndADay() {
        let cases: [(stored: Int, minutes: Double)] = [
            (.min, 5), (-1, 5), (0, 5), (4, 5), (5, 5), (6, 6), (45, 45),
            (1_439, 1_439), (1_440, 1_440), (1_441, 1_440), (.max / 60 + 1, 1_440), (.max, 1_440),
        ]
        for (stored, minutes) in cases {
            XCTAssertEqual(UsageNotifier.paceAlertLead(storedMinutes: stored), minutes * 60, "\(stored)")
        }
    }

    func testEveryLeadSettingsOffersIsTakenAsItStands() {
        XCTAssertFalse(NotificationsSettingsCopy.leadOptions.isEmpty)
        for option in NotificationsSettingsCopy.leadOptions {
            XCTAssertEqual(
                UsageNotifier.paceAlertLead(storedMinutes: option.minutes), Double(option.minutes) * 60, option.label
            )
        }
    }
}

/// Which shape of "needs you" banner a session gets. The notification centre is out
/// of reach here, so what is tested is the choice and the words, not the delivery.
final class AgentNeedsYouBannerTests: XCTestCase {
    private func session(attention: AgentAttention?, activity: String?, detail: String?) -> AgentSession {
        var built = Fixture.agentSession(projectName: "Usage tracker", state: .needsYou, activity: activity)
        built.activityDetail = detail
        built.attention = attention
        return built
    }

    func testAPlainApprovalKeepsItsSentenceTitleAndHasNoSubtitle() {
        let banner = UsageNotifier.needsYouBanner(
            for: session(attention: nil, activity: "Warm the cache", detail: "swift build")
        )
        XCTAssertEqual(banner.title, "Usage tracker needs you")
        XCTAssertNil(banner.subtitle)
        XCTAssertEqual(banner.body, "Warm the cache")
    }

    func testAQuestionGetsTheProviderTitleAndTheOptions() {
        let banner = UsageNotifier.needsYouBanner(for: session(
            attention: .question(count: 1, multiSelect: false),
            activity: "Question: Which provider?",
            detail: "Which provider?\n• Claude\n• Codex"
        ))
        XCTAssertEqual(banner.title, "Usage tracker · Claude Code")
        XCTAssertEqual(banner.subtitle, "Has a question for you")
        XCTAssertEqual(banner.body, "Which provider?\n• Claude\n• Codex")
    }

    func testAPlanGetsItsOwnSubtitle() {
        let banner = UsageNotifier.needsYouBanner(for: session(
            attention: .plan,
            activity: "Plan ready for review: Rework the ring",
            detail: "# Rework the ring\n\nStep one."
        ))
        XCTAssertEqual(banner.subtitle, "Plan ready for review")
        XCTAssertEqual(banner.body, "Rework the ring\nStep one.")
    }
}
