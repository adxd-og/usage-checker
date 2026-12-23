import XCTest
@testable import Omelette

/// UX pass 2026-12-23 § U1, O21: while a request is held the row shows the time left to answer.
final class AgentTimeLeftTests: XCTestCase {
    private let expiry = Date(timeIntervalSince1970: 1_700_000_120)
    private func left(_ seconds: TimeInterval) -> Date { expiry.addingTimeInterval(-seconds) }

    func testTheClockCountsDownToNothing() {
        XCTAssertEqual(AgentRowText.timeLeft(until: expiry, now: left(120)), "2:00")
        XCTAssertEqual(AgentRowText.timeLeft(until: expiry, now: left(104.2)), "1:45", "a started second counts")
        XCTAssertEqual(AgentRowText.timeLeft(until: expiry, now: left(9)), "0:09")
        XCTAssertEqual(AgentRowText.timeLeft(until: expiry, now: left(0)), "0:00")
        XCTAssertEqual(AgentRowText.timeLeft(until: expiry, now: left(-5)), "0:00", "a late frame never goes below")
    }

    func testTheWordsAreForTheEyeAndForVoiceOver() {
        XCTAssertEqual(AgentRowText.timeLeftLabel(until: expiry, now: left(105)), "1:45 left")
        XCTAssertEqual(AgentRowText.spokenTimeLeft(until: expiry, now: left(105)), "1 minute 45 seconds left to answer")
        XCTAssertEqual(AgentRowText.spokenTimeLeft(until: expiry, now: left(120)), "2 minutes left to answer")
        XCTAssertEqual(AgentRowText.spokenTimeLeft(until: expiry, now: left(1)), "1 second left to answer")
    }

    /// The narrowest row a request is held in: the island's half column with the pet beside it.
    @MainActor
    func testTheButtonsAndTheShortClockFitTheIslandsHalfColumn() {
        let column = ProviderGridRules.columns(bodyWidth: IslandPresentationRules.regularWidth, showsHabitat: true).half
        let room = column - 2 * OMAgentRow.horizontalPadding - OMAgentRow.heldInset(showsProviderIcon: true)
        let allow = TextMeasure.width(AgentRowText.allowTitle, size: OMButtonRules.fontSize, weight: .semibold)
            + OMButtonRules.leadingPadding(.small, accent: true) + OMButtonRules.trailingPadding(.small, accent: true)
        let deny = TextMeasure.width(AgentRowText.denyTitle, size: OMButtonRules.fontSize, weight: .semibold)
            + OMButtonRules.leadingPadding(.small, accent: false) + OMButtonRules.trailingPadding(.small, accent: false)
        let clock = TextMeasure.width("2:00", size: OMAgentRow.subtitleSize)
        XCTAssertLessThanOrEqual(allow + deny + clock + 2 * OMSpacing.s, room)
    }
}
