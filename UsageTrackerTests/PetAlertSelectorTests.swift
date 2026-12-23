import XCTest
@testable import Omelette

/// Notch-island spec 2026-10-29 § 3.5 "Alert selector": eligible readings are live (not
/// last-known) windows of enabled providers, excluding prepaid and promotional pools; the alarm
/// starts at the user's final warning (spec 2026-12-23 UX pass § U2, O31), 90 in most of these
/// tests; the highest used percent wins, ties by provider display order then the shorter window;
/// it is not the tile hero (a 92 % week wins over a 40 % session).
final class PetAlertSelectorTests: XCTestCase {
    /// Monday 2026-10-26 13:48 UTC.
    private let now = Date(timeIntervalSince1970: 1_793_022_480)
    private let all: Set<String> = ["claude", "codex", "antigravity", "grok"]

    private func session(_ percent: Double, id: String = "five_hour") -> UsageBucket {
        Fixture.bucket(id: id, label: "Current session", percent: percent, kind: .session)
    }

    private func week(_ percent: Double, id: String = "seven_day", label: String = "All models") -> UsageBucket {
        Fixture.bucket(id: id, label: label, percent: percent, kind: .weekly)
    }

    private func service(_ id: String, _ buckets: [UsageBucket], state: ServiceState = .ok) -> ServiceSnapshot {
        Fixture.snapshot(id: id, displayName: id.capitalized, buckets: buckets, state: state, at: now)
    }

    func testBelow90PercentNothingFires() {
        let services = [service("claude", [session(89.4), week(60)])]
        XCTAssertNil(PetAlertSelector.alert(in: services, finalWarning: 90, enabledIDs: all))
    }

    func testAWindowAtExactly90PercentFires() {
        let alert = PetAlertSelector.alert(in: [service("claude", [session(90)])], finalWarning: 90, enabledIDs: all)
        XCTAssertEqual(alert?.bucket.id, "five_hour")
        XCTAssertEqual(alert?.usedPercent, 90)
    }

    /// Spec 2026-12-23 UX pass § U2, O31: "near the limit" is the user's final warning, not a
    /// number of the pet's own.
    func testTheAlarmStartsAtTheFinalWarningTheUserSet() {
        let services = [service("claude", [week(92)])]
        XCTAssertNil(PetAlertSelector.alert(in: services, finalWarning: 95, enabledIDs: all))
        XCTAssertNil(PetAlertSelector.alert(in: services, finalWarning: 93, enabledIDs: all))
        XCTAssertEqual(PetAlertSelector.alert(in: services, finalWarning: 92, enabledIDs: all)?.usedPercent, 92)
        XCTAssertEqual(PetAlertSelector.alert(in: services, finalWarning: 80, enabledIDs: all)?.usedPercent, 92)
        // The figure an ear prints is what is compared: 94.5 prints "95%".
        for (percent, alarms) in [(94.4, false), (94.5, true), (94.6, true)] {
            let alert = PetAlertSelector.alert(in: [service("claude", [week(percent)])], finalWarning: 95, enabledIDs: all)
            XCTAssertEqual(alert != nil, alarms, "\(percent)")
        }
    }

    func testANearlyFullWeekWinsOverTheSessionTheTileLeadsWith() {
        let claude = service("claude", [session(40), week(92)])
        XCTAssertEqual(WindowRanking.tileHero(for: claude)?.id, "five_hour", "the tile leads with the session")
        XCTAssertEqual(
            PetAlertSelector.alert(in: [claude], finalWarning: 90, enabledIDs: all),
            PetAlert(serviceID: "claude", serviceName: "Claude", bucket: week(92))
        )
    }

    func testTheHighestUsedPercentWinsAcrossProviders() {
        let services = [service("claude", [week(92)]), service("codex", [session(95, id: "codex_primary")])]
        XCTAssertEqual(PetAlertSelector.alert(in: services, finalWarning: 90, enabledIDs: all)?.serviceID, "codex")
    }

    func testATieGoesToTheProviderShownFirst() {
        let services = [
            service("codex", [week(93, id: "codex_secondary", label: "Weekly")]),
            service("claude", [session(93)]),
        ]
        XCTAssertEqual(PetAlertSelector.alert(in: services, finalWarning: 90, enabledIDs: all)?.serviceID, "codex")
    }

    func testATieWithinAProviderGoesToTheShorterWindow() {
        let alert = PetAlertSelector.alert(in: [service("claude", [week(93), session(93)])], finalWarning: 90, enabledIDs: all)
        XCTAssertEqual(alert?.bucket.id, "five_hour")
    }

    func testAWindowOfUnknownLengthLosesATieAndEqualWindowsKeepTheProvidersOrder() {
        let unknown = Fixture.bucket(id: "claude_other", label: "Other", percent: 94, kind: .other)
        let first = week(94, id: "seven_day_first")
        let second = week(94, id: "seven_day_second")
        XCTAssertNil(unknown.windowDuration)
        let alert = PetAlertSelector.alert(in: [service("claude", [unknown, first, second])], finalWarning: 90, enabledIDs: all)
        XCTAssertEqual(alert?.bucket.id, "seven_day_first")
    }

    func testARetainedOrFailedProviderNeverFires() {
        let retained = service("claude", [week(97)], state: .notRunning)
        XCTAssertTrue(retained.isRetained, "last-known numbers, as retention keeps them")
        let failed = service("codex", [session(99, id: "codex_primary")], state: .error)
        XCTAssertNil(PetAlertSelector.alert(in: [retained, failed], finalWarning: 90, enabledIDs: all))
    }

    /// Spec 2026-12-23 UX pass § U2, S8: a window Claude Code feeds is current while Claude's own fetch
    /// fails, and alarms as any live window does; the week beside it was not fed and stays quiet.
    func testAFailedProvidersWindowFiresWhileItsOwnReadingIsCurrent() {
        func alarm(fed minutes: Double, session: Double, week: Double) -> String? {
            let claude = Fixture.claudeFedByTheStatusLine(minutesAgo: minutes, now: now, session: session, week: week)
            return PetAlertSelector.alert(in: [claude], finalWarning: 90, enabledIDs: all, now: now)?.bucket.id
        }
        XCTAssertEqual(alarm(fed: 1, session: 99, week: 40), "five_hour")
        XCTAssertEqual(alarm(fed: 1, session: 92, week: 99), "five_hour", "the week is fuller, and last known")
        XCTAssertNil(alarm(fed: 1, session: 40, week: 99))
        XCTAssertNil(alarm(fed: 61, session: 99, week: 40))
    }

    /// Under a provider that cannot be read, the number of a window that has reset is the window
    /// before's: it alarms nobody.
    func testAFedWindowStopsAlarmingOnceItsResetHasPassed() {
        func alarm(resetIn minutes: Double) -> String? {
            let claude = Fixture.claudeFedByTheStatusLine(minutesAgo: 10, now: now, sessionResetsIn: minutes)
            return PetAlertSelector.alert(in: [claude], finalWarning: 90, enabledIDs: all, now: now)?.bucket.id
        }
        XCTAssertEqual(alarm(resetIn: 1), "five_hour")
        XCTAssertNil(alarm(resetIn: -1))
    }

    func testPromotionalAndPrepaidPoolsNeverFire() {
        let promo = Fixture.bucket(id: "seven_day_promotional", label: "Promotional", percent: 99, kind: .weekly)
        XCTAssertTrue(promo.isPromotional)
        XCTAssertTrue(Fixture.cloudCredits.isCreditPool)
        let services = [service("claude", [promo, Fixture.cloudCredits, session(20)])]
        XCTAssertNil(PetAlertSelector.alert(in: services, finalWarning: 90, enabledIDs: all))
    }

    func testAProviderThatIsSwitchedOffNeverFires() {
        let services = [service("claude", [week(50)]), service("codex", [session(99, id: "codex_primary")])]
        XCTAssertNil(PetAlertSelector.alert(in: services, finalWarning: 90, enabledIDs: ["claude"]))
        XCTAssertEqual(
            PetAlertSelector.alert(in: services, finalWarning: 90, enabledIDs: nil)?.serviceID, "codex",
            "before the first poll nothing is filtered"
        )
    }

    // MARK: - Off means off (ruling R10)

    private func switchedOn(claude: Bool = true, antigravity: Bool = true, polled: Set<String>? = ["claude", "antigravity"]) -> Set<String>? {
        AppState.switchedOnIDs(
            polledIDs: polled, claudeEnabled: claude, codexEnabled: false,
            antigravityEnabled: antigravity, grokEnabled: false
        )
    }

    /// The poll that asked for Antigravity is still running: its numbers and `polledIDs` still say
    /// it is on, and the switch says it is not.
    func testAProviderSwitchedOffStopsAlarmingWithThePollStillRunning() {
        let services = [service("antigravity", [week(99)])]
        XCTAssertEqual(PetAlertSelector.alert(in: services, finalWarning: 90, enabledIDs: switchedOn())?.serviceID, "antigravity")
        XCTAssertNil(PetAlertSelector.alert(in: services, finalWarning: 90, enabledIDs: switchedOn(antigravity: false)))
    }

    func testTheMoodAndTheEarsStopWithTheAlert() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "UTC"))
        let services = [service("antigravity", [week(99)])]
        let mood = PetMoodInput(
            sessions: [], services: services, finalWarning: 90, enabledIDs: switchedOn(antigravity: false),
            claudeBinaryFound: true, keepAwake: .idle
        )
        XCTAssertEqual(PetMoodRules.mood(mood, now: now, calendar: calendar), .idle)
        let ears = IslandEarRules.ears(
            IslandEarInput(
                mood: mood, mode: .used, petOn: true, showsEars: true, statusItemShown: false, earHeight: 32
            ),
            now: now, calendar: calendar, locale: Locale(identifier: "en_US_POSIX")
        )
        XCTAssertEqual(ears, .none)
    }

    func testEveryProviderSwitchedOffIsNothingOnAtOnce() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "UTC"))
        let mood = PetMoodInput(
            sessions: [], services: [service("claude", [week(99)])],
            finalWarning: 90, enabledIDs: switchedOn(claude: false, antigravity: false),
            claudeBinaryFound: true, keepAwake: .idle
        )
        XCTAssertEqual(PetMoodRules.mood(mood, now: now, calendar: calendar), .nothingOn)
    }

    func testASwitchedOnSetFollowsTheSwitchesAndKeepsTheAdminKeyThePollFound() {
        XCTAssertEqual(
            AppState.switchedOnIDs(
                polledIDs: ["claude", "anthropic-admin"], claudeEnabled: false, codexEnabled: true,
                antigravityEnabled: false, grokEnabled: true
            ),
            ["codex", "grok", "anthropic-admin"]
        )
        XCTAssertEqual(
            AppState.switchedOnIDs(
                polledIDs: ["claude"], claudeEnabled: true, codexEnabled: false,
                antigravityEnabled: false, grokEnabled: false
            ),
            ["claude"]
        )
    }

    func testBeforeTheFirstPollThereIsNoSetToLimitBy() {
        XCTAssertNil(switchedOn(polled: nil))
    }

    // MARK: - Model-scoped windows (ruling R2, as `UsageNotifier` and `headlinePercent`)

    func testAModelScopedWindowDoesNotAlarmBesideACoreWindow() {
        let opus = Fixture.bucket(id: "seven_day_opus", label: "Opus only", percent: 91, kind: .modelSpecific)
        XCTAssertNil(PetAlertSelector.alert(in: [service("claude", [week(30), opus])], finalWarning: 90, enabledIDs: all))
    }

    /// Live on this Mac when ruled: Argon full for days, the Gemini windows nearly empty, and a
    /// real Claude session at 95 % hidden behind it.
    func testAFullModelWindowNeitherAlarmsNorMasksARealWindowElsewhere() {
        let argon = Fixture.bucket(
            id: "antigravity_model-gemini-4-argon", label: "Gemini 4 Argon", percent: 100, kind: .modelSpecific
        )
        let antigravity = service("antigravity", [week(3, id: "antigravity_weekly", label: "Gemini weekly"), argon])
        XCTAssertNil(PetAlertSelector.alert(in: [antigravity], finalWarning: 90, enabledIDs: all))
        XCTAssertEqual(
            PetAlertSelector.alert(in: [antigravity, service("claude", [session(95)])], finalWarning: 90, enabledIDs: all)?.serviceID,
            "claude"
        )
    }

    func testACoreWindowStillAlarmsBesideAModelWindowThatIsFuller() {
        let opus = Fixture.bucket(id: "seven_day_opus", label: "Opus only", percent: 99, kind: .modelSpecific)
        XCTAssertEqual(
            PetAlertSelector.alert(in: [service("claude", [week(92), opus])], finalWarning: 90, enabledIDs: all)?.bucket.id,
            "seven_day"
        )
    }

    /// Scoping is all this provider has, so those windows are its limits.
    func testAProviderWithOnlyModelWindowsStillAlarms() {
        let opus = Fixture.bucket(id: "seven_day_opus", label: "Opus only", percent: 91, kind: .modelSpecific)
        XCTAssertEqual(PetAlertSelector.alert(in: [service("claude", [opus])], finalWarning: 90, enabledIDs: all)?.bucket.id, "seven_day_opus")
    }

    /// A bonus pool is not a core window: beside one, the model windows are still all there is.
    func testAPoolBesideModelWindowsDoesNotTakeTheirPlace() {
        let opus = Fixture.bucket(id: "seven_day_opus", label: "Opus only", percent: 91, kind: .modelSpecific)
        let pool = Fixture.bucket(
            id: "cloud_credits", label: "Cloud session credits", percent: 95, kind: .other,
            credit: CreditPool(usedDollars: 95, limitDollars: 100)
        )
        XCTAssertEqual(PetAlertSelector.alert(in: [service("claude", [pool, opus])], finalWarning: 90, enabledIDs: all)?.bucket.id, "seven_day_opus")
    }

    /// The self-set weekly budget a pay-as-you-go user chose is a limit they want to hear about.
    func testTheSelfSetBudgetWindowStaysEligible() {
        let budget = Fixture.bucket(
            id: AppState.payAsYouGoBudgetBucketID, label: "Weekly budget", percent: 93, kind: .weekly
        )
        XCTAssertEqual(
            PetAlertSelector.alert(in: [service("claude", [budget])], finalWarning: 90, enabledIDs: all)?.bucket.id,
            AppState.payAsYouGoBudgetBucketID
        )
    }

    func testAWindowPastItsLimitReadsAsFull() {
        let budget = Fixture.bucket(
            id: AppState.payAsYouGoBudgetBucketID, label: "Weekly budget", percent: 137, kind: .weekly
        )
        XCTAssertEqual(PetAlertSelector.alert(in: [service("claude", [budget])], finalWarning: 90, enabledIDs: all)?.usedPercent, 100)
    }
}
