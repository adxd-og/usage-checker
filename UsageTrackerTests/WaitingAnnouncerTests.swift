import XCTest
@testable import Omelette

/// Spec 2026-12-23 UX pass § U6, S17: "when a session turns to "needs you" while the island is open,
/// it is announced".
final class WaitingAnnouncerTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    private func session(_ id: String, _ project: String, _ state: AgentState) -> AgentSession {
        AgentSession(sessionID: id, source: .claude, projectName: project, cwd: nil,
                     state: state, stateSince: t0, lastEventAt: t0, startedAt: t0)
    }

    func testAnAgentThatBeginsToWaitIsSaidOnce() {
        var announcer = WaitingAnnouncer()
        XCTAssertNil(announcer.line(for: [session("a", "movie", .working)], islandOpen: true))
        XCTAssertEqual(announcer.line(for: [session("a", "movie", .needsYou)], islandOpen: true), "movie needs you")
        XCTAssertNil(announcer.line(for: [session("a", "movie", .needsYou)], islandOpen: true), "it waits still")
        XCTAssertNil(announcer.line(for: [session("a", "movie", .working)], islandOpen: true))
        XCTAssertEqual(
            announcer.line(for: [session("a", "movie", .needsYou)], islandOpen: true), "movie needs you", "and again"
        )
    }

    func testAFolderNameIsSaidAsItIsWrittenBesideAllow() {
        var announcer = WaitingAnnouncer()
        _ = announcer.line(for: [], islandOpen: true)
        let said = announcer.line(for: [session("a", "pay\u{202E}roll\nallow", .needsYou)], islandOpen: true)
        XCTAssertEqual(said, #"pay\u{202E}roll allow needs you"#)
    }

    func testTwoAtOnceAreCounted() {
        var announcer = WaitingAnnouncer()
        _ = announcer.line(for: [], islandOpen: true)
        XCTAssertEqual(
            announcer.line(for: [session("a", "movie", .needsYou), session("b", "fleet", .needsYou)], islandOpen: true),
            "2 agents need you"
        )
    }

    func testSeveralNewOnesAreCountedWithThoseThatWaitedAlready() {
        var announcer = WaitingAnnouncer()
        _ = announcer.line(for: [session("a", "movie", .needsYou)], islandOpen: true)
        let three = [session("a", "movie", .needsYou), session("b", "fleet", .needsYou), session("c", "orion", .needsYou)]
        XCTAssertEqual(announcer.line(for: three, islandOpen: true), "3 agents need you", "three wait now")
    }

    func testWhatBeganWhileTheIslandWasClosedIsNotSaidAfterItOpens() {
        var announcer = WaitingAnnouncer()
        XCTAssertNil(announcer.line(for: [session("a", "movie", .needsYou)], islandOpen: true), "the first reading")
        let both = [session("a", "movie", .needsYou), session("b", "fleet", .needsYou)]
        XCTAssertNil(announcer.line(for: both, islandOpen: false))
        XCTAssertNil(announcer.line(for: both, islandOpen: true), "its row says it")
    }
}
