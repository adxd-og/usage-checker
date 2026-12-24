import XCTest
@testable import Omelette

/// UX pass § U7, "no size changed": the sizes the package moved out of a view's call, or off a
/// name two places read, into a constant of the view's own tab, each at what it was before the
/// package. The roles are pinned by `OMFontRolesTests`, the shared numbers by
/// `DashboardCardLayoutTests`, and the two sizes beside `OMFont.title` and `OMFont.bodyStrong` by
/// `HistoryLayoutTests`.
final class TypeRolesVerificationTests: XCTestCase {
    func testAnOpenChatsTokenCountIsStillSeventeenPoints() {
        XCTAssertEqual(HistoryLayout.panelFigureSize, 17)
    }

    func testAnOpenChatsSectionTitlesAndSubAgentModelsAreStillTwelveAndAHalfPoints() {
        XCTAssertEqual(HistoryLayout.panelLabelSize, 12.5)
    }

    func testAChatRowsLastActiveCellIsStillTwelveAndAHalfPoints() {
        XCTAssertEqual(HistoryLayout.rowLastActiveSize, 12.5)
    }

    func testTheAgentsTabsEmptyListLineIsStillTwelveAndAHalfPoints() {
        XCTAssertEqual(AgentsLayout.liveEmptySize, 12.5)
    }
}
