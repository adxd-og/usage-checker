import XCTest
@testable import Omelette

/// Liquid-glass redesign spec § Screens, "Popover · provider": "weekly limits as bars".
/// `Popover-Claude.dc.html`: one group card (padding 14, gap 14) titled "Weekly limits",
/// rows "All models" and "Fable". Extra usage and the week's dollars get a second card.
final class ProviderTabRulesTests: XCTestCase {
    private let session = Fixture.bucket(id: "five_hour", label: "Current session", percent: 53, kind: .session)

    func testAWeeklyRowDropsOnlyAndKeepsAllModelsWhole() {
        XCTAssertEqual(PopoverCopy.limitRowLabel("Fable only"), "Fable")
        XCTAssertEqual(PopoverCopy.limitRowLabel("All models"), "All models")
        XCTAssertEqual(PopoverCopy.limitRowLabel("Cowork"), "Cowork")
    }

    func testAnUntouchedWindowKeepsItsRowButDims() {
        XCTAssertEqual(PopoverView.limitRowOpacity(Fixture.bucket(id: "seven_day_sonnet", label: "Sonnet only", percent: 0, kind: .modelSpecific)), 0.55)
        XCTAssertEqual(PopoverView.limitRowOpacity(Fixture.bucket(id: "seven_day", label: "All models", percent: 41, kind: .weekly)), 1)
    }

    func testTheSpendGroupShowsTheWeeksDollarsOrAnEnabledSpendLimit() {
        let withWeek = Fixture.snapshot(id: "claude", buckets: [session], weekCost: 41.37)
        let noSpend = Fixture.snapshot(id: "claude", buckets: [session])
        let extra = Fixture.snapshot(id: "claude", buckets: [session],
                                     extraUsage: ExtraUsage(isEnabled: true, monthlyLimit: 50, usedCredits: 12.5, utilization: 25))
        let extraOff = Fixture.snapshot(id: "claude", buckets: [session],
                                        extraUsage: ExtraUsage(isEnabled: false, monthlyLimit: 50, usedCredits: 0, utilization: 0))
        XCTAssertTrue(PopoverView.showsSpendGroup(service: withWeek, hasHero: true))
        XCTAssertFalse(PopoverView.showsSpendGroup(service: noSpend, hasHero: true))
        XCTAssertTrue(PopoverView.showsSpendGroup(service: extra, hasHero: true))
        XCTAssertFalse(PopoverView.showsSpendGroup(service: extraOff, hasHero: true))
    }

    func testAWindowlessAccountsWeekLeadsItsSpendGroup() {
        XCTAssertTrue(PopoverView.showsSpendGroup(service: Fixture.snapshot(id: "grok", displayName: "Grok", weekCost: 6.41), hasHero: false))
        XCTAssertFalse(PopoverView.showsSpendGroup(service: Fixture.snapshot(id: "grok", displayName: "Grok", weekCost: 0), hasHero: false))
    }

    func testGroupsAreTheMockupsFourteenPointCards() {
        XCTAssertEqual(PopoverView.groupPadding, 14)
        XCTAssertEqual(PopoverView.groupSpacing, 14)
    }

    // MARK: - Credit pools (cloud session credits spec § A row where the dollars live)

    private let gb = Locale(identifier: "en_GB")
    private var utcGB: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        c.locale = Locale(identifier: "en_GB")
        return c
    }
    /// Sunday 2026-10-04 12:00 UTC, the day the menu bar showed the pool's 92 %.
    private let october4 = Date(timeIntervalSince1970: 1_791_115_200)

    func testACloudSessionCreditRowReadsWholeDollarsUsedOverLimit() {
        // $230.92 of $250 spent; claude.ai shows the same pool as "$19 of $250 left".
        XCTAssertEqual(PopoverView.creditRowValue(Fixture.cloudCredits), "$231 / $250")
    }

    /// Spec 2026-12-23 UX pass § U5, S33: what was spent to the cent, the limit in whole dollars.
    func testTheExtraUsageRowReadsSpentOverItsLimit() {
        let extra = ExtraUsage(isEnabled: true, monthlyLimit: 1_500, usedCredits: 431.26, utilization: 28.75)
        XCTAssertEqual(PopoverView.extraUsageValue(extra), "$431.26 / $1,500")
    }

    // MARK: - A last-known page (spec 2026-12-23 UX pass § U2, S8)

    /// Session 53 % used, read at 12:00 with two of its five hours left; the app closed after that.
    private var closed: ServiceSnapshot {
        let window = Fixture.bucket(
            id: "five_hour", label: "Current session", percent: 53,
            resetsAt: october4.addingTimeInterval(2 * 3_600), kind: .session, windowLength: 5 * 3_600
        )
        return Fixture.snapshot(
            id: "antigravity", displayName: "Antigravity", plan: nil, buckets: [window], state: .notRunning, at: october4
        )
    }

    func testALastKnownPageStillShowsItsNumbersDatedAndDimmed() {
        XCTAssertTrue(closed.isRetained)
        XCTAssertEqual(WindowRanking.detailHero(for: closed)?.clampedPercent, 53)
        XCTAssertEqual(
            RetainedCopy.caption(for: closed, now: october4.addingTimeInterval(3_600), calendar: utcGB, locale: gb),
            "Last known values from 12:00"
        )
        XCTAssertEqual(PopoverView.readingOpacity(isLastKnown: true), 0.55)
        XCTAssertEqual(PopoverView.readingOpacity(isLastKnown: false), 1)
        XCTAssertEqual(PopoverView.limitsOpacity(closed.buckets, of: closed, now: october4), 0.55)
        XCTAssertEqual(PopoverView.limitsOpacity([], of: closed, now: october4), 0.55, "nothing but the fold in it")
    }

    func testALastKnownWindowHasNoPace() throws {
        let window = try XCTUnwrap(closed.buckets.first)
        XCTAssertEqual(try XCTUnwrap(PopoverView.pace(for: window, isLastKnown: false, now: october4)), 0.6, accuracy: 0.000_1)
        XCTAssertNil(PopoverView.pace(for: window, isLastKnown: true, now: october4))
    }

    /// Claude's own fetch has failed since 12:00; Claude Code's status line fed the named windows at
    /// 13:28. It is 13:30.
    private func failingClaude(fed: Set<String>) -> ServiceSnapshot {
        func window(_ id: String, _ label: String, _ percent: Double, _ kind: BucketKind) -> UsageBucket {
            Fixture.bucket(
                id: id, label: label, percent: percent, resetsAt: october4.addingTimeInterval(2 * 3_600), kind: kind,
                source: fed.contains(id) ? .statusLine : nil,
                asOf: fed.contains(id) ? october4.addingTimeInterval(88 * 60) : nil
            )
        }
        return Fixture.snapshot(
            id: "claude",
            buckets: [
                window("five_hour", "Current session", 92, .session),
                window("seven_day", "All models", 61, .weekly),
                window("seven_day_opus", "Opus only", 30, .modelSpecific),
            ],
            state: .error, stateMessage: "Rate limited by usage API", at: october4
        )
    }
    private var halfPastOne: Date { october4.addingTimeInterval(90 * 60) }

    func testAWindowTheStatusLineFeedsKeepsItsLiveWordsOnAPageThatIsLastKnown() throws {
        let claude = failingClaude(fed: ["five_hour"])
        let session = try XCTUnwrap(WindowRanking.detailHero(for: claude))
        XCTAssertEqual(session.id, "five_hour")
        let muted = claude.isLastKnown(session, now: halfPastOne)
        XCTAssertFalse(muted)
        XCTAssertEqual(OMHero.statusText(for: session, finalWarning: 90, muted: muted, now: halfPastOne), "Almost at the limit")
        XCTAssertNotNil(PopoverView.pace(for: session, isLastKnown: muted, now: halfPastOne))
        let label = OMHero.accessibilityText(
            for: session, mode: .used, finalWarning: 90, muted: muted, now: halfPastOne, calendar: utcGB, locale: gb
        )
        XCTAssertTrue(label.hasPrefix("Current session, 92 percent used, Almost at the limit"), label)
        XCTAssertTrue(claude.isLastKnown(session, now: halfPastOne.addingTimeInterval(3_600)), "fed an hour ago, and not since")
    }

    /// The weekly nobody feeds is dimmed; the card around it only when nothing in it is current.
    func testTheLimitsCardIsDimmedWholeOnlyWhileEveryWindowInItIsLastKnown() {
        func strengths(fed: Set<String>) -> [Double] {
            let claude = failingClaude(fed: fed)
            let rows = claude.buckets.filter { $0.kind != .session }
            return [PopoverView.limitsOpacity(rows, of: claude, now: halfPastOne)]
                + rows.map { PopoverView.rowOpacity($0, in: rows, of: claude, now: halfPastOne) }
        }
        XCTAssertEqual(strengths(fed: ["five_hour"]), [0.55, 1, 1], "the card dims its rows")
        XCTAssertEqual(strengths(fed: ["five_hour", "seven_day"]), [1, 1, 0.55])
    }

    func testACreditRowsTooltipSaysWhenTheCreditsExpire() {
        XCTAssertEqual(
            PopoverView.creditRowHelp(Fixture.cloudCredits, now: october4, calendar: utcGB, locale: gb),
            // ResetCopy.absolute's own spelling: Date.FormatStyle's `.shortened` time
            // writes en_GB's 07:59 as "7:59".
            "Expires 5 Nov, 7:59"
        )
        let undated = Fixture.bucket(
            id: "nimbus_quill", label: "Included credits", percent: 24,
            credit: CreditPool(usedDollars: 1200, limitDollars: 5000)
        )
        XCTAssertNil(PopoverView.creditRowHelp(undated, now: october4, calendar: utcGB, locale: gb))
    }

    func testOnlyCreditPoolsGetACreditRowAndAPoolAtZeroKeepsIt() {
        let untouched = Fixture.bucket(
            id: "nimbus_quill", label: "Included credits", percent: 0,
            credit: CreditPool(usedDollars: 0, limitDollars: 50)
        )
        let service = Fixture.snapshot(id: "claude", buckets: [session, Fixture.cloudCredits, untouched])
        XCTAssertEqual(PopoverView.creditPools(service).map(\.id), ["iguana_necktie", "nimbus_quill"])
        XCTAssertEqual(PopoverView.creditRowValue(untouched), "$0 / $50")
        XCTAssertNil(PopoverView.creditRowValue(session), "a rate-limit window has no dollars")
    }

    func testACreditPoolOpensTheSpendCardOnItsOwn() {
        // No week's dollars, no extra usage: before this the pool had no row anywhere.
        let service = Fixture.snapshot(id: "claude", buckets: [session, Fixture.cloudCredits])
        XCTAssertTrue(PopoverView.showsSpendGroup(service: service, hasHero: true))
    }

    func testAnAccountWhoseOnlyReadingIsItsCreditHasSomethingToShow() {
        XCTAssertFalse(PopoverView.nothingToShow(Fixture.snapshot(id: "claude", buckets: [Fixture.cloudCredits])))
        XCTAssertTrue(PopoverView.nothingToShow(Fixture.snapshot(id: "claude")))
    }
}
