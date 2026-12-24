import XCTest
@testable import Omelette

/// Spec 2026-12-23 features 4.5 § F9: one window from one card to five. The cards scroll when a line
/// under them, or a small display, needs more than it has.
final class WhatsNewLayoutTests: XCTestCase {
    private func height(_ cards: Int, controls: Int = 0, older: Int = 0, on screen: CGFloat? = nil) -> CGFloat {
        WhatsNewLayout.height(cards: cards, controls: controls, olderReleases: older, availableHeight: screen)
    }

    func testTheWindowGrowsWithItsCardsAndTheirControls() {
        XCTAssertEqual(height(4) - height(3), WhatsNewLayout.cardHeight)
        XCTAssertEqual(height(4, controls: 3) - height(4), 3 * WhatsNewLayout.controlHeight)
        XCTAssertEqual(height(5, older: 1) - height(5), WhatsNewLayout.headerHeight)
        XCTAssertEqual(height(1), WhatsNewLayout.minimumHeight, "one card still looks like a window")
        XCTAssertLessThan(height(5, controls: 4, older: 1), 760, "4.5's five fit a laptop's display")
    }

    func testAShortDisplayCutsItAsItCutsSettings() {
        XCTAssertEqual(height(5, controls: 4, older: 1, on: 600), 600 - SettingsWindowLayout.screenMargin)
        XCTAssertEqual(height(5, controls: 4, older: 1, on: 2_000), height(5, controls: 4, older: 1))
        XCTAssertEqual(height(5, controls: 4, older: 1, on: 100), WhatsNewLayout.minimumHeight)
    }
}
