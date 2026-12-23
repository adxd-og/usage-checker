import XCTest
@testable import Omelette

/// The header of `Main.dc.html` and `Popover-Claude.dc.html` ("Claude Max 20x · Updated
/// 7s ago"), and the tile's plan line: the plan on its own line without the provider's
/// name said twice. The age is `UpdatedCopy`'s, so the popover and the dashboard sidebar
/// spell it one way ("Just updated", session ruling over the mockup's "Updated just now").
final class PopoverCopyTests: XCTestCase {
    private let fetchedAt = Date(timeIntervalSince1970: 1_790_000_000)
    private func after(_ seconds: TimeInterval) -> Date { fetchedAt.addingTimeInterval(seconds) }

    func testThePlanLineDropsTheProvidersNameAndNeverRepeatsIt() {
        XCTAssertEqual(PopoverCopy.planLine(plan: "Max 20x", displayName: "Claude"), "Max 20x")
        XCTAssertEqual(PopoverCopy.planLine(plan: "Codex Plus", displayName: "Codex"), "Plus")
        XCTAssertEqual(PopoverCopy.planLine(plan: "SuperGrok", displayName: "Grok"), "SuperGrok")
        XCTAssertNil(PopoverCopy.planLine(plan: "Antigravity", displayName: "Antigravity"))
        XCTAssertNil(PopoverCopy.planLine(plan: nil, displayName: "Claude"))
        XCTAssertNil(PopoverCopy.planLine(plan: "  ", displayName: "Claude"))
    }

    /// Spec 2026-12-23 UX pass § U2, S12: "Pro" alone named nobody.
    func testAProviderIsNamedWithItsPlanWhenThePlanSaysMore() {
        func name(_ displayName: String, _ plan: String?) -> String {
            PopoverCopy.nameLine(for: Fixture.snapshot(id: displayName.lowercased(), displayName: displayName, plan: plan))
        }
        XCTAssertEqual(name("Mistral", "Pro"), "Mistral Pro")
        XCTAssertEqual(name("Claude", "Max 20x"), "Claude Max 20x")
        XCTAssertEqual(name("Codex", "Codex Plus"), "Codex Plus")
        XCTAssertEqual(name("Antigravity", "Antigravity"), "Antigravity")
        XCTAssertEqual(name("Grok", nil), "Grok")
    }

    func testTheAllTabSaysOnlyWhenItUpdated() {
        XCTAssertEqual(PopoverCopy.metaLine(service: nil, fetchedAt: fetchedAt, now: after(0)), "Just updated")
    }

    func testThePopoverSaysItsAgeInTheDashboardSidebarsWords() {
        let never = Date(timeIntervalSince1970: 0)
        XCTAssertEqual(PopoverCopy.metaLine(service: nil, fetchedAt: never, now: fetchedAt),
                       UpdatedCopy.text(fetchedAt: never, now: fetchedAt))
        for seconds: TimeInterval in [-30, 3, 7, 125, 7300] {
            XCTAssertEqual(PopoverCopy.metaLine(service: nil, fetchedAt: fetchedAt, now: after(seconds)),
                           UpdatedCopy.text(fetchedAt: fetchedAt, now: after(seconds)), "\(seconds)s")
        }
    }

    func testAProviderTabNamesTheProviderAndItsPlanFirst() {
        let claude = Fixture.snapshot(id: "claude", displayName: "Claude", plan: "Max 20x")
        let codex = Fixture.snapshot(id: "codex", displayName: "Codex", plan: "Codex Plus")
        let grok = Fixture.snapshot(id: "grok", displayName: "Grok", plan: nil)
        XCTAssertEqual(PopoverCopy.metaLine(service: claude, fetchedAt: fetchedAt, now: after(7)), "Claude Max 20x · Updated 7s ago")
        XCTAssertEqual(PopoverCopy.metaLine(service: codex, fetchedAt: fetchedAt, now: after(7)), "Codex Plus · Updated 7s ago")
        XCTAssertEqual(PopoverCopy.metaLine(service: grok, fetchedAt: fetchedAt, now: after(7)), "Grok · Updated 7s ago")
    }
}
