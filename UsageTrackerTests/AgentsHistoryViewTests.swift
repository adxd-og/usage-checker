import XCTest
@testable import Omelette

/// The persisted source filter. The stored value is a raw string, so it has to
/// survive a value written by a future build (or a hand-edited defaults plist).
final class AgentsHistorySourceTests: XCTestCase {
    func testAllMeansNoFilter() {
        XCTAssertNil(AgentsHistoryView.selectedSource("all"))
    }

    func testAProviderIdSelectsThatSource() {
        XCTAssertEqual(AgentsHistoryView.selectedSource("claude"), .claude)
        XCTAssertEqual(AgentsHistoryView.selectedSource("codex"), .codex)
    }

    func testAnUnknownStoredValueFallsBackToAll() {
        XCTAssertNil(AgentsHistoryView.selectedSource("antigravity"))
        XCTAssertNil(AgentsHistoryView.selectedSource(""))
    }

    func testTheStoredKeyIsTheOneTheSpecFixed() {
        XCTAssertEqual(AgentsHistoryView.sourceKey, "agentsHistorySource")
    }

    func testTheFilterOffersAllClaudeAndCodexInThatOrder() {
        XCTAssertEqual(AgentsHistoryView.sourceItems.map(\.title), ["All", "Claude", "Codex"])
    }

    func testEverySegmentIsAValueTheFilterUnderstands() {
        XCTAssertNil(AgentsHistoryView.selectedSource(AgentsHistoryView.sourceItems[0].id))
        XCTAssertEqual(
            AgentsHistoryView.sourceItems.dropFirst().map { AgentsHistoryView.selectedSource($0.id) },
            [.claude, .codex]
        )
    }
}

/// What makes the Agents tab read its history again (UX pass 2026-12-23 § U1, O16): the live count,
/// and a session that ended. The count alone misses one session ending as another starts; every
/// hook event, as before, read the whole log for nothing.
final class AgentsHistoryReloadKeyTests: XCTestCase {
    func testASessionThatEndedAsAnotherStartedReloads() {
        XCTAssertNotEqual(
            AgentsHistoryView.historyReloadKey(sessions: 3, ended: 0),
            AgentsHistoryView.historyReloadKey(sessions: 3, ended: 1)
        )
    }

    func testANewSessionReloads() {
        XCTAssertNotEqual(
            AgentsHistoryView.historyReloadKey(sessions: 0, ended: 0),
            AgentsHistoryView.historyReloadKey(sessions: 1, ended: 0)
        )
    }

    func testTheTwoNumbersCannotBeMistakenForEachOther() {
        XCTAssertNotEqual(
            AgentsHistoryView.historyReloadKey(sessions: 1, ended: 12),
            AgentsHistoryView.historyReloadKey(sessions: 11, ended: 2)
        )
    }

    func testAnUnchangedStoreDoesNotReload() {
        XCTAssertEqual(
            AgentsHistoryView.historyReloadKey(sessions: 3, ended: 1),
            AgentsHistoryView.historyReloadKey(sessions: 3, ended: 1)
        )
    }
}
