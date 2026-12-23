import XCTest
@testable import Omelette

/// The two rules that decide which provider the dashboard, the floating window and the
/// popover's burn row are talking about. Both are pure and static so they can be tested
/// without driving SwiftUI or the real history log.
final class DashboardSelectionTests: XCTestCase {

    private func snapshot(_ services: [ServiceSnapshot]) -> UsageSnapshot {
        UsageSnapshot(services: services, fetchedAt: Date(), isStale: false, lastError: nil)
    }

    private func reporting(_ id: String) -> ServiceSnapshot {
        Fixture.snapshot(id: id, buckets: [Fixture.bucket(id: "\(id)_session", percent: 10, kind: .session)])
    }

    /// Present in the snapshot but with nothing to show — a signed-out Claude, which is
    /// what every account that never signs in looks like.
    private func silent(_ id: String) -> ServiceSnapshot {
        Fixture.snapshot(id: id, plan: nil, state: .notSignedIn)
    }

    // MARK: - What the picker offers

    func testAProviderReportingNowIsOfferedEvenWithNoHistoryYet() {
        // The case that stranded a Grok-only user: history is written only for providers
        // that have polled `.ok`, so on first run there is none at all.
        let options = DashboardState.availableServices(
            recorded: [],
            snapshot: snapshot([silent("claude"), reporting("grok")]),
            disabled: []
        )
        XCTAssertEqual(options, ["grok"])
    }

    func testAProviderWithHistoryButNoDataRightNowIsStillOffered() {
        // Signed out today, but the past is worth reading.
        let options = DashboardState.availableServices(
            recorded: ["claude", "codex"],
            snapshot: snapshot([silent("claude"), silent("codex")]),
            disabled: []
        )
        XCTAssertEqual(options, ["claude", "codex"])
    }

    func testAProviderSwitchedOffInSettingsIsNotOffered() {
        let options = DashboardState.availableServices(
            recorded: ["claude", "codex", "grok"],
            snapshot: snapshot([silent("claude"), reporting("grok")]),
            disabled: ["grok"]
        )
        XCTAssertEqual(options, ["claude", "codex"])
    }

    func testLiveProvidersLeadAndNothingIsListedTwice() {
        let options = DashboardState.availableServices(
            recorded: ["claude", "grok"],
            snapshot: snapshot([silent("claude"), reporting("grok")]),
            disabled: []
        )
        XCTAssertEqual(options, ["grok", "claude"])
        XCTAssertEqual(options.count, Set(options).count)
    }

    func testAPayAsYouGoProviderCountsAsHavingData() {
        // No rate windows at all, just a dollar figure — the menu bar shows it, so the
        // picker has to offer it.
        let payg = Fixture.snapshot(id: "claude", buckets: [], weekCost: 41.37)
        XCTAssertEqual(
            DashboardState.availableServices(recorded: [], snapshot: snapshot([payg]), disabled: []),
            ["claude"]
        )
    }

    // MARK: - Healing a selection that fell off the list

    func testASelectionThatIsStillOnOfferIsLeftAlone() {
        XCTAssertEqual(
            DashboardState.healedSelection(stored: "codex", available: ["claude", "codex"], polled: ProviderCoordinator.serviceIDs),
            "codex"
        )
    }

    func testASelectionThatFellOffMovesToTheFirstOption() {
        XCTAssertEqual(
            DashboardState.healedSelection(stored: "claude", available: ["grok"], polled: ProviderCoordinator.serviceIDs),
            "grok"
        )
    }

    func testWithNothingToHealToTheSelectionStandsStill() {
        // Before the first poll there is nothing to move to, and blanking the picker
        // would be worse than a selection that is briefly wrong.
        XCTAssertEqual(DashboardState.healedSelection(stored: "claude", available: [], polled: ProviderCoordinator.serviceIDs), "claude")
    }
}

/// A refresh pass may only publish while it is still the newest one and still about the
/// provider it started for. `Task.cancel()` is cooperative and an actor call already in
/// flight runs to completion regardless, so this check is what keeps one provider's
/// numbers off another's tab.
final class DashboardRefreshPassTests: XCTestCase {
    private func pass(_ service: String, _ generation: Int) -> DashboardState.RefreshPass {
        DashboardState.RefreshPass(service: service, generation: generation)
    }

    func testThePassThatIsStillCurrentPublishes() {
        XCTAssertTrue(DashboardState.canPublish(
            pass: pass("claude", 3), currentService: "claude", currentGeneration: 3
        ))
    }

    func testAPassSupersededByANewerRefreshDoesNot() {
        // Its own result is older than the one already on screen.
        XCTAssertFalse(DashboardState.canPublish(
            pass: pass("claude", 3), currentService: "claude", currentGeneration: 4
        ))
    }

    func testAPassStartedForAnotherProviderDoesNot() {
        // The poll path calls `refreshDerived()` with no generation of its own, so the
        // service is the half that catches a switch mid-scan.
        XCTAssertFalse(DashboardState.canPublish(
            pass: pass("claude", 3), currentService: "grok", currentGeneration: 3
        ))
    }

    func testBothHaveToMatch() {
        XCTAssertFalse(DashboardState.canPublish(
            pass: pass("claude", 3), currentService: "grok", currentGeneration: 4
        ))
    }
}

/// Liquid-glass spec § Packages P2 and § Removals, and the limit-analytics spec
/// (2026-10-16) § The tab: the dashboard has five tabs, Limits after Insights, and a
/// window last left on 2.x's Activity tab reopens on History, where its heatmap went.
final class DashboardTabTests: XCTestCase {
    func testTheDashboardHasFiveTabsInSidebarOrder() {
        XCTAssertEqual(DashboardTab.allCases, [.overview, .agents, .history, .insights, .limits])
        XCTAssertEqual(DashboardTab.allCases.map(\.rawValue), ["Overview", "Agents", "History", "Insights", "Limits"],
                       "2.x stored these raw values; an update must read them back")
    }

    func testAWindowLeftOnActivityReopensOnHistory() {
        XCTAssertEqual(DashboardTab.route(storedValue: "Activity"), .history)
    }

    func testEveryTabReopensOnItself() {
        for tab in DashboardTab.allCases {
            XCTAssertEqual(DashboardTab.route(storedValue: tab.rawValue), tab)
        }
    }

    func testAValueNoTabAnswersToOpensOverview() {
        XCTAssertEqual(DashboardTab.route(storedValue: ""), .overview)
        XCTAssertEqual(DashboardTab.route(storedValue: "Sessions"), .overview)
    }

    func testTheTabIsKeptUnderTheKey2xWrote() {
        XCTAssertEqual(DashboardTab.storageKey, "dashboardTab")
    }

    func testTheSidebarIconsAreTheMockups() {
        // Dashboard-Overview(-Light).dc.html: a 2×2 grid, a person, a clock, a bulb;
        // Dashboard-Limits(-Light).dc.html: a gauge.
        XCTAssertEqual(
            DashboardTab.allCases.map(\.icon),
            ["square.grid.2x2", "person", "clock", "lightbulb", "gauge.with.dots.needle.50percent"]
        )
    }

    func testDownAndUpArrowsStepThroughTheTabsInSidebarOrder() {
        XCTAssertEqual(DashboardTab.step(from: .overview, by: 1), .agents)
        XCTAssertEqual(DashboardTab.step(from: .agents, by: 1), .history)
        XCTAssertEqual(DashboardTab.step(from: .insights, by: -1), .history)
        XCTAssertEqual(DashboardTab.step(from: .insights, by: 1), .limits)
        XCTAssertEqual(DashboardTab.step(from: .limits, by: -1), .insights)
    }

    func testTheArrowsStopAtTheFirstAndLastTabAsAListDoes() {
        XCTAssertEqual(DashboardTab.step(from: .overview, by: -1), .overview)
        XCTAssertEqual(DashboardTab.step(from: .limits, by: 1), .limits)
    }

    /// Spec 2026-12-23 UX pass § U3, O35: ⌘ and the tab's place in the sidebar.
    func testEveryTabHasItsPlaceAsItsDigit() {
        XCTAssertEqual(DashboardTab.allCases.map(\.shortcutDigit), [1, 2, 3, 4, 5])
        XCTAssertEqual(DashboardTab.limits.shortcutDigit, 5)
    }
}
