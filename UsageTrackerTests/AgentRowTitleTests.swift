import XCTest
@testable import Omelette

/// Spec 2026-12-23 features 4.5 § F4: "project · name" on a live row, in each of its tooltips and in
/// what VoiceOver says, and which part gives way in a narrow row. The widths are the island's, in
/// points: "Usage tracker" is 89 drawn whole, " · auth refactor" is 90.
@MainActor
final class AgentRowTitleTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private let iTerm = AgentHostInfo(pid: 4242, bundleID: "com.googlecode.iterm2", tty: "/dev/ttys004")

    private func row(project: String = "Usage tracker", name: String?, state: AgentState = .working) -> AgentSession {
        var row = Fixture.agentSession(
            projectName: project, state: state, stateSince: now.addingTimeInterval(-300), host: iTerm
        )
        row.name = name
        return row
    }

    // MARK: What it says

    func testTheTitleIsTheProjectThenTheNameThenNeedsYou() {
        let waiting = row(name: "auth refactor", state: .needsYou)
        XCTAssertEqual(
            AgentRowText.title(for: waiting, metrics: .dashboard),
            AgentRowTitle(project: "Usage tracker", name: "auth refactor", badge: "Needs you")
        )
        XCTAssertEqual(
            AgentRowText.title(for: waiting, metrics: .popover),
            AgentRowTitle(project: "Usage tracker", name: "auth refactor", badge: nil),
            "in the island Needs you opens the second line"
        )
    }

    func testASessionNobodyNamedIsTheProjectAlone() {
        XCTAssertEqual(
            AgentRowText.title(for: row(name: nil), metrics: .popover),
            AgentRowTitle(project: "Usage tracker", name: nil, badge: nil)
        )
        XCTAssertEqual(SessionCopy.liveLabel(project: "Usage tracker", name: nil), "Usage tracker")
        XCTAssertEqual(SessionCopy.liveLabel(project: "Usage tracker", name: ""), "Usage tracker", "another writer's file")
    }

    // MARK: A folder's name

    private let folders = [
        (name: "al\u{202E}pha", shown: #"al\u{202E}pha"#), ("al\npha", "al pha"), ("\u{200D}", #"\u{200D}"#),
        ("Usage tracker", "Usage tracker"), ("résumé-site", "résumé-site"), ("проект", "проект"),
    ]

    func testAFoldersNameIsOneLegibleLineInTheTitle() {
        for (name, shown) in folders {
            XCTAssertEqual(AgentRowText.title(for: row(project: name, name: "auth"), metrics: .popover).project, shown)
        }
    }

    func testAFoldersNameIsOneLegibleLineForVoiceOver() {
        for (name, shown) in folders {
            XCTAssertEqual(
                AgentRowText.accessibilityLabel(for: row(project: name, name: "auth"), now: now),
                "\(shown), auth, Claude Code, Working, for 5 minutes"
            )
        }
    }

    func testAFoldersNameIsOneLegibleLineInTheTooltips() {
        for (name, shown) in folders {
            XCTAssertEqual(AgentRowText.jumpHelp(for: row(project: name, name: nil)), "Jump to \(shown)")
            XCTAssertEqual(AgentRowText.jumpHelp(for: row(project: name, name: "auth")), "Jump to \(shown) · auth")
            var asking = row(project: name, name: "auth", state: .needsYou)
            asking.attention = .plan
            XCTAssertEqual(
                AgentRowText.jumpHelp(for: asking), "\(shown) · auth. Click to go to the terminal and answer"
            )
        }
    }

    func testVoiceOverSaysTheNameAfterTheProject() {
        XCTAssertEqual(
            AgentRowText.accessibilityLabel(for: row(name: "auth refactor"), now: now),
            "Usage tracker, auth refactor, Claude Code, Working, for 5 minutes"
        )
    }

    // MARK: Its tooltips. Where the row has no room for the name, they are how to see it.

    func testTheJumpSaysTheNameAfterTheProject() {
        let named = row(name: "auth refactor")
        XCTAssertEqual(AgentRowText.jumpHelp(for: named), "Jump to Usage tracker · auth refactor")
        XCTAssertEqual(
            AgentRowText.jumpHelp(for: named, missedTab: true),
            "Jump to Usage tracker · auth refactor. Last time cmux came to the front but did not select the tab"
        )
    }

    func testAQuestionsTooltipSaysWhichSessionAsks() {
        for attention in [AgentAttention.question(count: 1, multiSelect: false), .plan] {
            var asking = row(name: "auth refactor", state: .needsYou)
            asking.attention = attention
            XCTAssertEqual(
                AgentRowText.jumpHelp(for: asking),
                "Usage tracker · auth refactor. Click to go to the terminal and answer"
            )
        }
    }

    func testAHeldRequestToAskSaysWhichSessionAsks() {
        var asking = row(name: "auth refactor", state: .needsYou)
        asking.attention = .question(count: 1, multiSelect: false)
        asking.pendingPermissionID = "req-1"
        XCTAssertEqual(
            AgentRowText.jumpHelp(for: asking),
            "Usage tracker · auth refactor. Allow lets the agent ask; then answer in the terminal"
        )
    }

    func testARowWhoseTerminalIsNotKnownSaysWhichSessionItIs() {
        var guessed = row(name: "auth refactor")
        guessed.host = AgentHostInfo(pid: nil, bundleID: nil, tty: nil)
        XCTAssertEqual(
            AgentRowText.jumpHelp(for: guessed),
            "Usage tracker · auth refactor. Opens the project folder: its terminal isn't known"
        )
    }

    // MARK: How wide its parts are

    /// 112 and 193 points are the title's room in the island beside the pet and without it.
    func testTheNameGivesWayBeforeTheProject() {
        func widths(_ project: CGFloat, _ name: CGFloat, in room: CGFloat) -> AgentTitleWidths {
            AgentRowText.titleWidths(project: project, name: name, badge: 0, room: room)
        }
        XCTAssertEqual(widths(89, 90, in: 193), AgentTitleWidths(project: 89, name: 90), "both whole")
        XCTAssertEqual(widths(89, 90, in: 166), AgentTitleWidths(project: 89, name: 77), "the name is cut")
        XCTAssertEqual(widths(89, 90, in: 139), AgentTitleWidths(project: 89, name: 50), "to its least")
        XCTAssertEqual(widths(89, 90, in: 112), AgentTitleWidths(project: 89, name: nil), "then it is left out")
        XCTAssertEqual(widths(89, 26, in: 112), AgentTitleWidths(project: 89, name: nil), "a short one is never cut")
        XCTAssertEqual(widths(35, 172, in: 112), AgentTitleWidths(project: 35, name: 77), "a short project leaves room")
    }

    func testAProjectWiderThanItsRowIsCutAndHasNoName() {
        XCTAssertEqual(
            AgentRowText.titleWidths(project: 196, name: 38, badge: 0, room: 112),
            AgentTitleWidths(project: 112, name: nil)
        )
    }

    /// The Agents tab, whose rows are wide.
    func testNeedsYouIsNeverPushedOutByAName() {
        func widths(in room: CGFloat) -> AgentTitleWidths {
            AgentRowText.titleWidths(project: 92, name: 302, badge: 81, room: room)
        }
        XCTAssertEqual(widths(in: 732), AgentTitleWidths(project: 92, name: 302))
        XCTAssertEqual(widths(in: 300), AgentTitleWidths(project: 92, name: 127))
        XCTAssertEqual(widths(in: 200), AgentTitleWidths(project: 92, name: nil))
    }

    /// The dot, four letters and the ellipsis, at the title's size in the island and in the
    /// dashboard. A row with less room than that shows no name.
    func testTheLeastOfANameIsFourLetters() {
        for metrics in [OMAgentRowMetrics.popover, .dashboard] {
            XCTAssertLessThanOrEqual(
                TextMeasure.width(" · auth…", size: metrics.titleSize), AgentRowText.minimumNameWidth
            )
        }
    }
}
