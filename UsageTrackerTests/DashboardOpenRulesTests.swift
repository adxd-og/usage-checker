import XCTest
@testable import Omelette

/// Spec 2026-12-23 UX pass § U3, O10: the island showed Codex and its Dashboard button opened
/// Claude.
final class DashboardOpenRulesTests: XCTestCase {
    func testAProvidersPageTakesItsProviderAlong() {
        XCTAssertEqual(DashboardOpenRules.provider(page: .provider("codex"), shown: ["claude", "codex"]), "codex")
    }

    func testAllLeavesTheDashboardWhereItWas() {
        XCTAssertNil(DashboardOpenRules.provider(page: .all, shown: ["claude", "codex"]))
        XCTAssertNil(DashboardOpenRules.provider(page: .all, shown: []))
    }

    /// With one provider the island has no All: home is that provider's page.
    func testTheOnlyProvidersHomeIsItsPage() {
        XCTAssertEqual(DashboardOpenRules.provider(page: .all, shown: ["grok"]), "grok")
    }

    func testAProviderThatLeftTheIslandIsNotTaken() {
        XCTAssertNil(DashboardOpenRules.provider(page: .provider("codex"), shown: ["claude", "grok"]))
    }
}
