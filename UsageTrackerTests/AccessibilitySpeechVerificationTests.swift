import XCTest
@testable import Omelette

/// Spec 2026-12-23 UX pass § U6: S2 as the plan's R9 sharpens it ("what a tile shows, it speaks"), S17
/// ("when a session turns to "needs you" while the island is open, it is announced") and S26 with R16
/// ("a row's tooltip is the chat's name, then what a click does").
final class AccessibilitySpeechVerificationTests: XCTestCase {
    private let now = SessionFixture.now
    private let calendar = SessionFixture.calendar
    private let locale = SessionFixture.locale

    /// The line beside the ring is the spend limit's dollars whether or not the limit is reached.
    func testATileWithASpendLimitThatStillHasRoomSpeaksItsDollars() throws {
        let extra = ExtraUsage(isEnabled: true, monthlyLimit: 1_500, usedCredits: 900, utilization: 60)
        let service = Fixture.snapshot(
            id: "claude", displayName: "Claude", plan: "Enterprise", extraUsage: extra, at: now
        )
        let hero = try XCTUnwrap(WindowRanking.tileHero(for: service))
        XCTAssertEqual(
            OMProviderTile.heroCaption(for: service, hero: hero, now: now, calendar: calendar, locale: locale).value,
            "$900 of $1,500",
            "what the tile shows"
        )
        XCTAssertEqual(
            OMProviderTile.accessibilityText(
                for: service, hero: hero, mode: .used, now: now, calendar: calendar, locale: locale
            ),
            "Claude, Spend limit 60 percent used, $900 of $1,500"
        )
    }

    /// The agent named is the one that has just begun to wait, not one that was waiting before.
    func testTheAgentThatHasJustBegunToWaitIsTheOneNamed() {
        func session(_ id: String, _ project: String, _ state: AgentState) -> AgentSession {
            AgentSession(sessionID: id, source: .claude, projectName: project, cwd: nil,
                         state: state, stateSince: now, lastEventAt: now, startedAt: now)
        }
        var announcer = WaitingAnnouncer()
        _ = announcer.line(for: [session("a", "movie", .needsYou), session("b", "fleet", .working)], islandOpen: true)
        XCTAssertEqual(
            announcer.line(for: [session("a", "movie", .needsYou), session("b", "fleet", .needsYou)], islandOpen: true),
            "fleet needs you"
        )
    }

    func testAnOpenChatsTooltipSaysThatAClickClosesIt() {
        XCTAssertEqual(
            SessionCopy.rowTooltip(
                SessionFixture.session(id: "s1", title: "Checkout"), expanded: true, aliases: .none,
                home: "/home/tester", calendar: calendar, locale: locale
            ),
            "Checkout\nHide this chat's breakdown"
        )
    }
}
