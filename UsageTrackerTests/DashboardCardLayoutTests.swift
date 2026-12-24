import SwiftUI
import XCTest
@testable import Omelette

/// UX pass § U7: the numbers the Dashboard's tabs share, from the mockups, pinned here and in no
/// tab's own test. Those keep the sums that use them and the numbers that are the tab's alone.
final class DashboardCardLayoutTests: XCTestCase {
    func testTheColumnsGapsAreTheMockups() {
        // The mockups' 20 pt under the title row, of which `DashboardHeader` draws 12.
        XCTAssertEqual(DashboardCardLayout.headerGap, 8)
        XCTAssertEqual(DashboardCardLayout.spacing, 20)
        XCTAssertEqual(DashboardCardLayout.columnBottom, 32)
        XCTAssertEqual(DashboardCardLayout.controlSpacing, 10)
    }

    func testATitleLineIsAFifteenPointTitleAndATwelveAndAHalfPointCaption() {
        XCTAssertEqual(DashboardCardLayout.titleSize, 15)
        XCTAssertEqual(DashboardCardLayout.captionSize, 12.5)
        XCTAssertEqual(DashboardCardLayout.captionSpacing, 10)
        XCTAssertEqual(DashboardCardLayout.titleSpacing, 12)
        XCTAssertEqual(DashboardCardLayout.headerBottom, 12)
    }
}
