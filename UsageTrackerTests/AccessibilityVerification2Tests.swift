import XCTest
@testable import Omelette

/// Spec 2026-12-23 UX pass § U6, S17 ("when a session turns to "needs you" while the island is open,
/// it is announced") and O18 / S21 ("each ear's tooltip is its VoiceOver label"), with the fix
/// round's two rulings: a folder's name is written as beside Allow and then trimmed, and several
/// that begin to wait are counted as those who wait now.
final class AccessibilityVerification2Tests: XCTestCase {
    private func session(_ id: String, _ project: String) -> AgentSession {
        Fixture.agentSession(sessionID: id, projectName: project, state: .needsYou)
    }

    /// Foundation's trim takes these three for blanks. Trimmed before they are written out, they
    /// would be dropped from the tooltip while the banner beside Allow shows them.
    func testACharacterThatShowsNothingAtTheEndOfAFolderNameIsWrittenOutNotTrimmedAway() {
        for (folder, written) in [
            ("movie\u{200B}", #"movie\u{200B}"#),
            ("movie\u{00A0}", #"movie\u{A0}"#),
            ("movie\u{2028}", #"movie\u{2028}"#),
        ] {
            var announcer = WaitingAnnouncer()
            _ = announcer.line(for: [], islandOpen: true)

            let said = announcer.line(for: [session("a", folder)], islandOpen: true)

            XCTAssertEqual(said, "\(written) needs you", folder.debugDescription)
            XCTAssertEqual(
                AgentNotificationRules.permissionTitle(projectName: folder, source: .claude),
                "\(written) · Claude Code", "as beside Allow"
            )
        }
    }

    /// One goes back to work as two begin to wait: two wait, though one waited and two are new.
    func testAnAgentThatStopsWaitingAsOthersBeginIsNotCounted() {
        var announcer = WaitingAnnouncer()
        _ = announcer.line(for: [session("a", "movie")], islandOpen: true)

        let said = announcer.line(for: [session("b", "fleet"), session("c", "orion")], islandOpen: true)

        XCTAssertEqual(said, "2 agents need you")
    }
}
