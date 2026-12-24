import AppKit
import XCTest
@testable import Omelette

/// Spec 2026-12-23 UX pass § U6, O18 and S21: "Each ear's tooltip is its VoiceOver label". Views and
/// a panel built, never ordered in.
@MainActor
final class RestingEarViewTests: XCTestCase {
    func testAnEarsTooltipIsWhatVoiceOverReads() {
        let ear = RestingEarView(frame: .zero)
        ear.label = "Claude week 97 percent used, open Claude"
        XCTAssertEqual(ear.toolTip, "Claude week 97 percent used, open Claude")
        XCTAssertEqual(ear.accessibilityLabel(), ear.toolTip)
        ear.label = nil
        XCTAssertNil(ear.toolTip, "no ear, nothing to say")
    }

    func testTheTooltipShowsWhileAnotherAppIsInFront() {
        XCTAssertTrue(RestingNotchPanel.make().allowsToolTipsWhenApplicationIsInactive)
    }
}
