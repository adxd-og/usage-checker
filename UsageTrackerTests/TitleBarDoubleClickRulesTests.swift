import XCTest
@testable import Omelette

/// The owner's report of 2026-12-23: a double-click on the dashboard's top strip did
/// nothing, where every other window zooms. The scene hides the title bar, so the
/// strip's double-click is the shell's to answer (`TitleBarDoubleClickRules`,
/// `DashboardShellLayout.titleStripHeight`).
final class TitleBarDoubleClickRulesTests: XCTestCase {
    private func action(
        clickCount: Int = 2,
        distanceFromTop: CGFloat = 12,
        stripHeight: CGFloat = 34,
        isOnWindowButton: Bool = false,
        isFullScreen: Bool = false,
        setting: String? = nil
    ) -> TitleBarDoubleClickRules.Action {
        TitleBarDoubleClickRules.action(
            clickCount: clickCount, distanceFromTop: distanceFromTop, stripHeight: stripHeight,
            isOnWindowButton: isOnWindowButton, isFullScreen: isFullScreen, setting: setting
        )
    }

    func testADoubleClickOnTheStripZoomsTheWindow() {
        XCTAssertEqual(action(), .zoom)
        XCTAssertEqual(action(distanceFromTop: 0), .zoom)
        XCTAssertEqual(action(distanceFromTop: 33.5), .zoom)
    }

    func testTheMacsSettingCanMinimizeOrDoNothingInstead() {
        // The two words AppKit goes by on an ordinary title bar (measured 2026-12-23).
        XCTAssertEqual(action(setting: "Minimize"), .minimize)
        XCTAssertEqual(action(setting: "None"), .nothing)
    }

    func testAnyOtherWordOfTheSettingZoomsAsAppKitDoes() {
        // "Maximize" is the setting's Zoom, "Fill" its Fill; AppKit zooms on a word it
        // does not know too (measured the same day).
        for setting in ["Maximize", "Fill", "Bogus"] {
            XCTAssertEqual(action(setting: setting), .zoom, setting)
        }
    }

    func testASingleOrATripleClickIsNotADoubleClick() {
        for clickCount in [0, 1, 3, 4] {
            XCTAssertEqual(action(clickCount: clickCount), .nothing, "\(clickCount)")
        }
    }

    func testAPressBelowTheStripIsTheContents() {
        XCTAssertEqual(action(distanceFromTop: 34), .nothing)
        XCTAssertEqual(action(distanceFromTop: 300), .nothing)
        // Above the window's top edge: not a press inside this window's frame.
        XCTAssertEqual(action(distanceFromTop: -1), .nothing)
    }

    func testAPressOnAWindowButtonIsTheButtons() {
        XCTAssertEqual(action(isOnWindowButton: true), .nothing)
    }

    func testAFullScreenWindowHasNoTitleBarToDoubleClick() {
        XCTAssertEqual(action(isFullScreen: true), .nothing)
    }

    func testOverTheSidebarTheStripIsTheRowKeptForTheTrafficLights() {
        // 10 pt of window inset, the panel's 16 pt of padding and the 30 pt lights row:
        // down to where the 4 pt gap above the app name begins.
        XCTAssertEqual(DashboardShellLayout.titleStripHeight(atX: 0), 56)
        XCTAssertEqual(DashboardShellLayout.titleStripHeight(atX: 233.5), 56)
        // The moved buttons are whole inside it, and the app name's row is below it.
        XCTAssertGreaterThanOrEqual(
            DashboardShellLayout.titleStripHeight(atX: 0),
            DashboardShellLayout.windowButtonsStripHeight(closeButtonSize: CGSize(width: 16, height: 16))
        )
        XCTAssertLessThan(
            DashboardShellLayout.titleStripHeight(atX: 0),
            DashboardShellLayout.windowInset + DashboardSidebarRules.appNameRowTop
        )
    }

    func testOverTheDetailColumnTheStripIsTheBandAboveTheHeader() {
        // The sidebar ends 10 + 224 pt from the window's left edge; the header starts
        // 10 + 24 pt below its top.
        XCTAssertEqual(DashboardShellLayout.titleStripHeight(atX: 234), 34)
        XCTAssertEqual(DashboardShellLayout.titleStripHeight(atX: 1279), 34)
        XCTAssertEqual(DashboardShellLayout.titleStripHeight(atX: 234),
                       DashboardShellLayout.windowInset + DashboardShellLayout.columnTop)
    }
}
