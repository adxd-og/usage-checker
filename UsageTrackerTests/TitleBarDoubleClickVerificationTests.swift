import XCTest
@testable import Omelette

/// Spec "The Dashboard's top strip answers a double-click" (2026-12-23), design item 1:
/// the gates on a press hold whatever the Mac's setting says, and the setting read is
/// the one AppKit reads.
final class TitleBarDoubleClickVerificationTests: XCTestCase {
    private func minimizeSetting(
        clickCount: Int = 2,
        distanceFromTop: CGFloat = 12,
        isOnWindowButton: Bool = false,
        isFullScreen: Bool = false
    ) -> TitleBarDoubleClickRules.Action {
        TitleBarDoubleClickRules.action(
            clickCount: clickCount, distanceFromTop: distanceFromTop, stripHeight: 34,
            isOnWindowButton: isOnWindowButton, isFullScreen: isFullScreen, setting: "Minimize"
        )
    }

    /// A Mac set to "Minimize" must not lose the window to a single press, or to one
    /// that is the content's, a window button's or a full screen window's.
    func testTheMinimizeSettingAnswersOnlyTheDoubleClickZoomWouldAnswer() {
        XCTAssertEqual(minimizeSetting(), .minimize)
        XCTAssertEqual(minimizeSetting(clickCount: 1), .nothing, "a single press")
        XCTAssertEqual(minimizeSetting(clickCount: 3), .nothing, "a third press")
        XCTAssertEqual(minimizeSetting(distanceFromTop: 34), .nothing, "below the strip")
        XCTAssertEqual(minimizeSetting(distanceFromTop: -1), .nothing, "above the window")
        XCTAssertEqual(minimizeSetting(isOnWindowButton: true), .nothing, "on a window button")
        XCTAssertEqual(minimizeSetting(isFullScreen: true), .nothing, "in full screen")
    }

    /// "Double-click a window's title bar to" is stored under this key; under any other
    /// the Mac's choice would never be seen and every double-click would zoom.
    func testTheSettingIsReadUnderTheKeyAppKitReads() {
        XCTAssertEqual(TitleBarDoubleClickRules.settingKey, "AppleActionOnDoubleClick")
    }
}
