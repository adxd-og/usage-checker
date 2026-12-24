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

    /// The two paddings are made of `verticalPadding`, `horizontalPadding` and `listBottomPadding`,
    /// so this pins those three too.
    func testTheSharedPaddingIsTwentyByTwentyFourAndLessUnderAListOrAChart() {
        XCTAssertEqual(DashboardCardLayout.listPadding, EdgeInsets(top: 20, leading: 24, bottom: 8, trailing: 24))
        XCTAssertEqual(DashboardCardLayout.chartPadding, EdgeInsets(top: 20, leading: 24, bottom: 14, trailing: 24))
        XCTAssertEqual(DashboardCardLayout.chartSpacing, 10)
    }

    func testAChatsRowKeepsItsTextSizesItsColumnGapAndItsChevron() {
        XCTAssertEqual(DashboardCardLayout.rowTitleSize, 13.5)
        XCTAssertEqual(DashboardCardLayout.rowSubtitleSize, 12)
        XCTAssertEqual(DashboardCardLayout.columnGap, 18)
        XCTAssertEqual(DashboardCardLayout.titleMinWidth, 160)
        XCTAssertEqual(DashboardCardLayout.chevronWidth, 22)
        XCTAssertEqual(DashboardCardLayout.chevronSize, 11)
    }
}
