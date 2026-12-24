import XCTest
@testable import Omelette

/// Liquid-glass redesign spec § Screens, "Popover · All": "2×2 tiles kept, restyled;
/// plan on its own line so nothing truncates", § Principles 2: "No tinted chips under
/// text. State is coloured text". Values from `Main.dc.html`.
final class OMProviderTileLookTests: XCTestCase {
    private let session = Fixture.bucket(id: "five_hour", label: "Current session", percent: 57, kind: .session)
    private let weekly = Fixture.bucket(id: "seven_day", label: "All models", percent: 41, kind: .weekly)

    func testATileShortensItsWindowsToSessionAndWeek() {
        XCTAssertEqual(OMProviderTile.shortLabel(for: session), "Session")
        XCTAssertEqual(OMProviderTile.shortLabel(for: weekly), "Week")
        XCTAssertEqual(OMProviderTile.shortLabel(for: Fixture.bucket(id: "seven_day_opus", label: "Opus only", kind: .modelSpecific)), "Opus")
        XCTAssertEqual(OMProviderTile.shortLabel(for: Fixture.bucket(id: "grok_credits", label: "Credits")), "Credits")
    }

    func testALiveTilePutsItsPlanOnItsOwnLine() {
        let claude = Fixture.snapshot(id: "claude", displayName: "Claude", plan: "Max 20x", buckets: [session, weekly])
        let codex = Fixture.snapshot(id: "codex", displayName: "Codex", plan: "Codex Plus", buckets: [weekly])
        XCTAssertEqual(OMProviderTile.subtitle(for: claude), OMColoredText(text: "Max 20x", token: .secondary))
        XCTAssertEqual(OMProviderTile.subtitle(for: codex), OMColoredText(text: "Plus", token: .secondary))
    }

    /// Task 10's Enterprise fixture: no windows, an enabled spend limit. `WindowRanking`
    /// makes the limit its hero, so the tile draws a ring and names the plan — not
    /// "No data".
    func testASpendLimitAccountShowsItsPlanNotNoData() {
        let extra = ExtraUsage(isEnabled: true, monthlyLimit: 1500, usedCredits: 431.26, utilization: 28.75)
        let service = Fixture.snapshot(id: "claude", displayName: "Claude", plan: "Enterprise", extraUsage: extra)
        XCTAssertNotNil(WindowRanking.detailHero(for: service))
        XCTAssertEqual(OMProviderTile.subtitle(for: service), OMColoredText(text: "Enterprise", token: .secondary))
    }

    func testATileThatIsNotLiveSaysItsStateInColourInsteadOfAChip() {
        let closed = Fixture.snapshot(id: "antigravity", displayName: "Antigravity", plan: "Antigravity Pro",
                                      buckets: [session], state: .notRunning)
        let signedOut = Fixture.snapshot(id: "codex", displayName: "Codex", buckets: [], state: .notSignedIn)
        let failed = Fixture.snapshot(id: "grok", displayName: "Grok", buckets: [], state: .error)
        let empty = Fixture.snapshot(id: "claude", displayName: "Claude", buckets: [])
        XCTAssertEqual(OMProviderTile.subtitle(for: closed), OMColoredText(text: "Not running", token: .secondary))
        XCTAssertEqual(OMProviderTile.subtitle(for: signedOut), OMColoredText(text: "Sign in needed", token: .warning))
        XCTAssertEqual(OMProviderTile.subtitle(for: failed), OMColoredText(text: "Error", token: .critical))
        XCTAssertEqual(OMProviderTile.subtitle(for: empty), OMColoredText(text: "No data", token: .secondary))
    }

    /// Spec 2026-12-23-backlog-closure § P7: "Grey like 'Not running', never red".
    func testAnOpenAppThatCannotBeReadSaysNeedsAgyInGrey() {
        let open = Fixture.snapshot(id: "antigravity", displayName: "Antigravity", plan: "Antigravity Pro",
                                    buckets: [session], state: .unavailable)
        XCTAssertEqual(OMProviderTile.subtitle(for: open), OMColoredText(text: "Needs agy", token: .secondary))
    }

    /// The floating panel's status: the tile's word, and Settings' dot for the same state.
    func testTheFloatingPanelsStatusIsTheTilesWordWithADot() {
        func status(_ state: ServiceState) -> SettingsStatus {
            FloatingMiniLayout.status(of: Fixture.snapshot(id: "antigravity", buckets: [session], state: state))
        }
        XCTAssertEqual(status(.unavailable), SettingsStatus(text: "Needs agy", dot: .muted))
        XCTAssertEqual(status(.notRunning), SettingsStatus(text: "Not running", dot: .muted))
        XCTAssertEqual(status(.notSignedIn), SettingsStatus(text: "Sign in needed", dot: .warning))
        XCTAssertEqual(status(.error), SettingsStatus(text: "Error", dot: .critical))
    }

    func testTheBarUnderTheRingIsLabelledWeekWithItsFigure() {
        XCTAssertEqual(OMProviderTile.secondaryLine(weekly, mode: .used), OMTileCaption(title: "Week", value: "41%"))
        XCTAssertEqual(OMProviderTile.secondaryLine(weekly, mode: .remaining), OMTileCaption(title: "Week", value: "59%"))
    }

    func testTheRingsLabelIsSessionOnALiveTile() throws {
        let claude = Fixture.snapshot(id: "claude", displayName: "Claude", buckets: [session, weekly])
        let hero = try XCTUnwrap(WindowRanking.tileHero(for: claude))
        XCTAssertEqual(OMProviderTile.heroCaption(for: claude, hero: hero).title, "Session")
    }

    // MARK: - Used up (spec 2026-12-23 UX pass § U2, O5)

    private let gb = Locale(identifier: "en_GB")
    private var utc: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }
    /// Sunday 2026-09-06 11:20 UTC.
    private var noon: Date { utc.date(from: DateComponents(year: 2026, month: 9, day: 6, hour: 11, minute: 20))! }

    private func usedUpClaude(state: ServiceState = .ok) -> ServiceSnapshot {
        Fixture.snapshot(id: "claude", displayName: "Claude", buckets: [
            Fixture.bucket(id: "five_hour", label: "Current session", percent: 100,
                           resetsAt: noon.addingTimeInterval(100 * 60), kind: .session),
            weekly,
        ], state: state, at: noon.addingTimeInterval(-30 * 60))
    }

    func testAUsedUpWindowSaysSoAndWhenItIsBack() throws {
        let claude = usedUpClaude()
        let hero = try XCTUnwrap(WindowRanking.tileHero(for: claude))
        XCTAssertEqual(
            OMProviderTile.heroCaption(for: claude, hero: hero, now: noon, calendar: utc, locale: gb),
            OMTileCaption(title: "Limit reached", value: "back at 13:00")
        )
        XCTAssertEqual(
            OMProviderTile.accessibilityText(for: claude, hero: hero, mode: .remaining, now: noon, calendar: utc, locale: gb),
            "Claude, Current session 0 percent left, limit reached, back at 13:00"
        )
    }

    func testAUsedUpSpendLimitKeepsItsDollars() throws {
        let extra = ExtraUsage(isEnabled: true, monthlyLimit: 1500, usedCredits: 1560, utilization: 104)
        let service = Fixture.snapshot(id: "claude", displayName: "Claude", plan: "Enterprise", extraUsage: extra)
        let hero = try XCTUnwrap(WindowRanking.tileHero(for: service))
        XCTAssertEqual(
            OMProviderTile.heroCaption(for: service, hero: hero, now: noon, calendar: utc, locale: gb),
            OMTileCaption(title: "Limit reached", value: "$1,560 of $1,500")
        )
        XCTAssertEqual(
            OMProviderTile.accessibilityText(for: service, hero: hero, mode: .used, now: noon, calendar: utc, locale: gb),
            "Claude, Spend limit 100 percent used, limit reached, $1,560 of $1,500"
        )
    }

    /// Prepaid credits are not a window: spent, they do not come "back" on the day they expire.
    func testASpentCreditPoolsTileKeepsItsNameAndItsDate() throws {
        let pool = Fixture.bucket(
            id: "iguana_necktie", label: "Cloud session credits", percent: 100, resetsAt: noon.addingTimeInterval(30 * 86_400),
            credit: CreditPool(usedDollars: 250, limitDollars: 250)
        )
        let service = Fixture.snapshot(id: "claude", displayName: "Claude", buckets: [pool])
        let hero = try XCTUnwrap(WindowRanking.tileHero(for: service))
        XCTAssertEqual(
            OMProviderTile.heroCaption(for: service, hero: hero, now: noon, calendar: utc, locale: gb),
            OMTileCaption(title: "Cloud session credits", value: "30d left")
        )
        XCTAssertEqual(
            OMProviderTile.accessibilityText(for: service, hero: hero, mode: .used, now: noon, calendar: utc, locale: gb),
            "Claude, Cloud session credits 100 percent used, 30d left"
        )
    }

    /// Last-known numbers make no claim about now: the provider stopped answering at 100 %, and
    /// the window may have started over since.
    func testARetainedUsedUpTileOnlyDatesItsNumbers() throws {
        let closed = usedUpClaude(state: .error)
        let hero = try XCTUnwrap(WindowRanking.tileHero(for: closed))
        XCTAssertEqual(
            OMProviderTile.heroCaption(for: closed, hero: hero, now: noon, calendar: utc, locale: gb),
            OMTileCaption(title: "Last known", value: "10:50")
        )
        XCTAssertEqual(
            OMProviderTile.accessibilityText(for: closed, hero: hero, mode: .used, now: noon, calendar: utc, locale: gb),
            "Claude, Current session 100 percent used, last known 10:50, Error"
        )
    }

    /// Spec 2026-12-23 UX pass § U6, S4: the date is words, which say how old the figures are.
    func testALastKnownTilesDateKeepsItsStrengthAndItsFiguresGiveWay() throws {
        let closed = usedUpClaude(state: .error)
        let hero = try XCTUnwrap(WindowRanking.tileHero(for: closed))
        let dated = OMProviderTile.heroCaption(for: closed, hero: hero, now: noon, calendar: utc, locale: gb)
        XCTAssertEqual(OMProviderTile.captionStrength(dated, figures: OMDimming.lastKnown), 1)
        let dollars = OMTileCaption(title: "Last 7 days · as of 12:50", value: "$6.41")
        XCTAssertEqual(OMProviderTile.captionStrength(dollars, figures: OMDimming.lastKnown), OMDimming.lastKnown)
        XCTAssertEqual(OMProviderTile.captionStrength(dollars, figures: 1), 1)
    }

    // MARK: - A window is last known by its own reading (spec 2026-12-23 UX pass § U2, S8)

    /// § U6, S2: "a tile with a window appends its reset". Once: a used-up window has just said when
    /// it is back.
    func testATileSaysWhenItsWindowResets() throws {
        let claude = Fixture.snapshot(id: "claude", displayName: "Claude", buckets: [
            Fixture.bucket(id: "five_hour", label: "Current session", percent: 42,
                           resetsAt: noon.addingTimeInterval(100 * 60), kind: .session),
            weekly,
        ], at: noon)
        let hero = try XCTUnwrap(WindowRanking.tileHero(for: claude))
        XCTAssertEqual(
            OMProviderTile.accessibilityText(
                for: claude, hero: hero, mode: .remaining, waiting: true, now: noon, calendar: utc, locale: gb
            ),
            "Claude, Current session 58 percent left, resets in 1h 40m (13:00), an agent needs you"
        )
        let spent = usedUpClaude()
        XCTAssertEqual(
            OMProviderTile.captionSpoken(for: spent, hero: spent.buckets[0], now: noon, calendar: utc, locale: gb),
            "limit reached, back at 13:00"
        )
        // Past the moment, before the next poll: the tile says "Limit reached / resets now".
        XCTAssertEqual(
            OMProviderTile.captionSpoken(
                for: spent, hero: spent.buckets[0], now: noon.addingTimeInterval(101 * 60), calendar: utc, locale: gb
            ),
            "limit reached, resets now"
        )
        XCTAssertNil(OMProviderTile.captionSpoken(for: claude, hero: weekly, now: noon, calendar: utc, locale: gb))
    }

    func testATileCountsDownAWindowClaudeCodeFeedsWhileClaudesOwnFetchFails() throws {
        let claude = Fixture.claudeFedByTheStatusLine(minutesAgo: 1, now: noon)
        let hero = try XCTUnwrap(WindowRanking.tileHero(for: claude))
        XCTAssertEqual(
            OMProviderTile.heroCaption(for: claude, hero: hero, now: noon, calendar: utc, locale: gb),
            OMTileCaption(title: "Session", value: "1h 40m left")
        )
        XCTAssertEqual(
            OMProviderTile.accessibilityText(for: claude, hero: hero, mode: .used, now: noon, calendar: utc, locale: gb),
            "Claude, Current session 99 percent used, resets in 1h 40m (13:00), Error"
        )
        let spent = Fixture.claudeFedByTheStatusLine(minutesAgo: 1, now: noon, session: 100)
        XCTAssertEqual(
            OMProviderTile.accessibilityText(
                for: spent, hero: try XCTUnwrap(WindowRanking.tileHero(for: spent)), mode: .used, now: noon,
                calendar: utc, locale: gb
            ),
            "Claude, Current session 100 percent used, limit reached, back at 13:00, Error"
        )
    }

    func testATileDatesAFedWindowByItsOwnReadingOnceThatIsAnHourOld() throws {
        let claude = Fixture.claudeFedByTheStatusLine(minutesAgo: 61, now: noon)
        let hero = try XCTUnwrap(WindowRanking.tileHero(for: claude))
        XCTAssertEqual(
            OMProviderTile.heroCaption(for: claude, hero: hero, now: noon, calendar: utc, locale: gb),
            OMTileCaption(title: "Last known", value: "10:19"), "Claude's own last answer is from 08:20"
        )
        XCTAssertEqual(
            OMProviderTile.accessibilityText(for: claude, hero: hero, mode: .used, now: noon, calendar: utc, locale: gb),
            "Claude, Current session 99 percent used, last known 10:19, Error"
        )
    }

    func testATileDimsEachWindowByItsOwnReading() {
        func strengths(_ service: ServiceSnapshot) -> [Double] {
            service.buckets.map { OMProviderTile.windowOpacity($0, of: service, now: noon) }
        }
        XCTAssertEqual(strengths(Fixture.claudeFedByTheStatusLine(minutesAgo: 1, now: noon)), [1, OMDimming.lastKnown])
        XCTAssertEqual(strengths(Fixture.claudeFedByTheStatusLine(minutesAgo: 61, now: noon)), [OMDimming.lastKnown, OMDimming.lastKnown])
        XCTAssertEqual(strengths(Fixture.claudeFedByTheStatusLine(minutesAgo: 61, now: noon, state: .ok)), [1, 1])
    }

    func testARetainedPayAsYouGoTileDatesItsDollars() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let at = calendar.date(from: DateComponents(year: 2026, month: 9, day: 25, hour: 12, minute: 50))!
        let live = Fixture.snapshot(id: "grok", displayName: "Grok", weekCost: 6.41, at: at)
        var retained = Fixture.snapshot(id: "grok", displayName: "Grok", weekCost: 6.41, state: .error, at: at)
        retained.isCarriedOver = true
        XCTAssertEqual(OMProviderTile.spendTitle(for: live), "Last 7 days")
        XCTAssertEqual(
            OMProviderTile.spendTitle(for: retained, now: at.addingTimeInterval(3600), calendar: calendar,
                                      locale: Locale(identifier: "en_GB")),
            "Last 7 days · as of 12:50"
        )
    }

    func testTheTileIsTheMockupsTile() {
        XCTAssertEqual(OMProviderTile.surface, .tile)
        XCTAssertEqual(OMProviderTile.padding, 12)
        XCTAssertEqual(OMProviderTile.sectionSpacing, 11)
        XCTAssertEqual(OMProviderTile.logoSize, 22)
        XCTAssertEqual(OMProviderTile.nameSize, 13)
        XCTAssertEqual(OMProviderTile.subtitleSize, 11)
        XCTAssertEqual(OMProviderTile.barHeight, 4)
    }
}
