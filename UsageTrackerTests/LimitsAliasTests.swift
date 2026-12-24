import XCTest
@testable import Omelette

/// Spec 2026-12-23 features 4.5 § F8, on the Limits tab: its chats, its projects and its timeline.
/// Names without an alias come from a lookup in place of the provider's decoder, which reads the disk.
final class LimitsAliasTests: XCTestCase {
    /// 2026-09-06 12:00 UTC, a Sunday.
    private let now = Date(timeIntervalSince1970: 1_788_696_000)
    private let alpha = "-Users-tester-Projects-alpha"
    private let beta = "-Users-tester-Projects-beta"
    private let aliases = ProjectAliases(["/Users/tester/Projects/alpha": "Storefront"])

    private var week: LimitWindow { LimitWindow(start: now.addingTimeInterval(-5 * 86_400), end: now) }

    private func decoded(_ providerID: String, _ slug: String) -> String {
        [alpha: "alpha", beta: "beta"][slug] ?? slug
    }

    private func chat(_ id: String, title: String? = nil, project: String, points: Double) -> ChatShare {
        Fixture.chatShare(id: id, title: title, project: project, points: points, cost: points * 60, lastAt: now)
    }

    private func rows(_ share: LimitShare, _ grouping: LimitsGrouping, _ aliases: ProjectAliases) -> [LimitsRow] {
        LimitsRules.rows(
            of: share, grouping: grouping, serviceID: "claude", aliases: aliases, showsAll: false,
            calendar: SessionFixture.calendar, locale: SessionFixture.locale, projectName: decoded
        ).rows
    }

    func testAChatsProjectIsTheAliasAndItsTooltipKnowsTheFolder() {
        let share = Fixture.limitShare(window: week, chats: [
            chat("a", project: alpha, points: 3), chat("b", title: "Posts", project: beta, points: 1),
        ])
        let shown = rows(share, .chats, aliases)
        XCTAssertEqual(shown.map(\.subtitle), ["Storefront", "beta"])
        XCTAssertTrue(shown[0].title.hasPrefix("Storefront · "), shown[0].title)
        XCTAssertEqual(shown[1].title, "Posts")
        XCTAssertEqual(shown.map(\.folder), ["/Users/tester/Projects/alpha", nil])
    }

    func testAProjectsRowIsTheAliasUnderTheSameIdAndFigures() {
        let share = Fixture.limitShare(window: week, chats: [
            chat("a", project: alpha, points: 3), chat("b", project: beta, points: 1),
        ])
        let real = rows(share, .projects, .none), shown = rows(share, .projects, aliases)
        XCTAssertEqual(real.map(\.title), ["alpha", "beta"])
        XCTAssertEqual(shown.map(\.title), ["Storefront", "beta"])
        XCTAssertEqual(shown.map(\.folder), ["/Users/tester/Projects/alpha", nil])
        XCTAssertEqual(shown.map(\.id), real.map(\.id))
        XCTAssertEqual(shown.map(\.share), real.map(\.share))
        XCTAssertEqual(shown.map(\.dollars), real.map(\.dollars))
    }

    func testTwoFoldersUnderOneNameStayTwoRows() {
        let share = Fixture.limitShare(window: week, chats: [
            chat("a", project: alpha, points: 3), chat("b", project: beta, points: 1),
        ])
        let one = ProjectAliases(["/Users/tester/Projects/alpha": "Shop", "/Users/tester/Projects/beta": "Shop"])
        XCTAssertEqual(rows(share, .projects, one).map(\.title), ["Shop", "Shop"])
        XCTAssertEqual(rows(share, .projects, one).map(\.id), [alpha, beta])
    }

    func testTheTimelinesLegendSaysTheAlias() {
        let chats = [chat("a", project: alpha, points: 3), chat("b", project: beta, points: 1)]
        let bin = LimitBinShare(start: week.start, delta: 4, chats: ["a": 3, "b": 1], outside: 0)
        let share = LimitShare(
            window: week, percent: 4, chats: chats, projects: LimitShareRules.projectShares(chats), outside: 0,
            bins: [bin], cost: 240, tokens: 0, price: nil, costByModel: [:], unbinnedOutside: 0, earlier: nil
        )
        let series = LimitsRules.timeline(
            of: share, serviceID: "claude", aliases: aliases, projectName: decoded
        ).series
        XCTAssertEqual(series.map(\.name), ["Storefront", "beta"])
        XCTAssertEqual(series.map(\.id), [alpha, beta])
        XCTAssertEqual(series.map(\.folder), ["/Users/tester/Projects/alpha", nil])
    }

    /// Limits counts a worktree's chats under the main folder, so the main folder's name is theirs.
    func testAFoldedWorktreeGoesByTheMainFoldersName() throws {
        let link = WorktreeLink(path: "/Users/tester/Projects/alpha-wt", main: "/Users/tester/Projects/alpha", seenAt: now)
        let folded = try XCTUnwrap(
            ProjectWorktrees.folds([link], serviceID: "claude")[ProjectWorktrees.claudeSlug(link.path)]
        )
        let share = Fixture.limitShare(window: week, chats: [chat("a", project: folded, points: 3)])
        XCTAssertEqual(rows(share, .projects, aliases).map(\.title), ["Storefront"])
    }
}
