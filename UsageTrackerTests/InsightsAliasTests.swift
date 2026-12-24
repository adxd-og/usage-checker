import XCTest
@testable import Omelette

/// Spec 2026-12-23 features 4.5 § F8, on Insights' "By project".
final class InsightsAliasTests: XCTestCase {
    private func project(_ slug: String, _ name: String, cost: Double) -> ProjectSummary {
        ProjectSummary(
            slug: slug, displayName: name, totalCost: cost, totalTokens: 0, turns: 1,
            lastActivity: Date(timeIntervalSince1970: 1_788_696_000)
        )
    }

    func testARenamedProjectSaysTheAliasAndItsTooltipTheFolder() {
        let rows = InsightsRules.projectRows(
            [project("-opt-shop", "opt / shop", cost: 2), project("-srv-blog", "srv / blog", cost: 1)],
            providerID: "claude", aliases: ProjectAliases(["/opt/shop": "Storefront"])
        )
        XCTAssertEqual(rows.map(\.name), ["Storefront", "srv / blog"])
        XCTAssertEqual(rows.map(\.folder), ["/opt/shop", nil])
        XCTAssertEqual(rows.map(\.help), ["Folder: /opt/shop", "-srv-blog"], "without a name of yours, as before")
        XCTAssertEqual(rows.map(\.id), ["-opt-shop", "-srv-blog"])
    }

    /// Equal dollars stand in the order of the folders' names.
    func testARenameMovesNoRow() {
        let projects = [project("-srv-a", "a", cost: 1), project("-srv-b", "b", cost: 1)]
        let rows = InsightsRules.projectRows(
            projects, providerID: "claude", aliases: ProjectAliases(["/srv/a": "Zebra"])
        )
        XCTAssertEqual(rows.map(\.name), ["Zebra", "b"])
    }
}
