import XCTest
@testable import Omelette

/// `Dashboard-Agents(-Light).dc.html`: the Agents tab's measurements (liquid-glass spec
/// § Screens, "Agents").
final class AgentsLayoutTests: XCTestCase {
    func testTheSourceAndRangeFiltersSitTwelvePointsApartOnTheTitleRow() {
        XCTAssertEqual(AgentsLayout.headerControlsSpacing, 12)
    }

    // MARK: The stats row

    func testTheStatsColumnsAreTwentyFourPointsApart() {
        XCTAssertEqual(AgentsLayout.statColumnGap, 24)
    }

    func testAStatIsA12Point5LabelOverA26PointFigure() {
        XCTAssertEqual(AgentsLayout.statLabelSize, 12.5)
        XCTAssertEqual(AgentsLayout.statValueSize, 26)
        XCTAssertEqual(AgentsLayout.statValueTracking, -0.5)
        XCTAssertEqual(AgentsLayout.statLabelValueSpacing, 3)
    }

    // MARK: Live card

    func testTheLiveRowsStartSixPointsUnderTheirHeader() {
        XCTAssertEqual(AgentsLayout.liveHeaderGap, 6)
    }

    func testLiveRowsLineUpWithTheTitleAndKeepTheMockupsFourteenPointPadding() {
        // The row pads 14 pt at the sides and 11 pt above and below at either size; the card adds the rest.
        XCTAssertEqual(AgentsLayout.liveRowsInset, 10)
        XCTAssertEqual(AgentsLayout.liveRowsInset + OMAgentRow.horizontalPadding, DashboardCardLayout.horizontalPadding)
        XCTAssertEqual(AgentsLayout.liveRowPadding, 14)
        XCTAssertEqual(AgentsLayout.liveRowOuterPadding, 3)
        XCTAssertEqual(AgentsLayout.liveRowOuterPadding + OMAgentRow.verticalPadding, AgentsLayout.liveRowPadding)
    }
}
