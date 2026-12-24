import XCTest
@testable import Omelette

/// Liquid-glass redesign spec § Components, "Agent row: provider logo with a status dot
/// at the bottom-right", § Principles 2 ("the only filled control is the primary
/// action (Allow)") and 3 (no uppercase headings: each row says its state).
/// `Main.dc.html`, `Popover-Claude.dc.html`.
final class AgentRowLookTests: XCTestCase {
    func testOnlyNeedsYouGetsTheAccentWord() {
        XCTAssertEqual(AgentRowText.titleBadge(.needsYou), "Needs you")
        XCTAssertNil(AgentRowText.titleBadge(.working))
        XCTAssertNil(AgentRowText.titleBadge(.done))
        XCTAssertNil(AgentRowText.titleBadge(.idle))
    }

    func testOnTheAllTabTheSecondLineIsWhatTheAgentIsDoing() {
        let waiting = Fixture.agentSession(state: .needsYou, activity: "Which option do you prefer?")
        XCTAssertEqual(AgentRowText.rowSubtitle(for: waiting, providerTab: false), "Which option do you prefer?")
        XCTAssertEqual(AgentRowText.rowSubtitle(for: Fixture.agentSession(state: .working), providerTab: false), "Working")
    }

    func testOnAProviderTabTheSecondLineSaysTheStateUnlessTheTitleDoes() {
        let done = Fixture.agentSession(state: .done, activity: "Probe whether screen capture works from the helper")
        XCTAssertEqual(AgentRowText.rowSubtitle(for: done, providerTab: true),
                       "Done · Probe whether screen capture works from the helper")
        let waiting = Fixture.agentSession(state: .needsYou, activity: "Which option do you prefer?")
        XCTAssertEqual(AgentRowText.rowSubtitle(for: waiting, providerTab: true), "Which option do you prefer?")
    }

    func testTheDotIsYolkBlueGreenOrMuted() {
        XCTAssertEqual(AgentRowText.dotToken(.needsYou), .accent)
        XCTAssertEqual(AgentRowText.dotToken(.working), .working)
        XCTAssertEqual(AgentRowText.dotToken(.done), .ok)
        XCTAssertEqual(AgentRowText.dotToken(.idle), .muted)
    }

    /// UX pass 2026-12-23 § U1, S7: the state can be read without the colour.
    func testTheDotHasAShapeForEveryState() {
        XCTAssertEqual(AgentRowText.dotShape(.needsYou), .filled)
        XCTAssertEqual(AgentRowText.dotShape(.working), .filled)
        XCTAssertEqual(AgentRowText.dotShape(.done), .check)
        XCTAssertEqual(AgentRowText.dotShape(.idle), .ring)
        XCTAssertLessThan(2 * AgentRowText.dotRingWidth, OMAgentRow.dotDiameter, "a ring has a hole")
    }

    /// The two filled ones are told apart by the words "Needs you" on the row.
    func testNoTwoStatesLookTheSameWithoutColour() {
        let looks = AgentState.allCases.map { "\(AgentRowText.dotShape($0)) \(AgentRowText.titleBadge($0) ?? "")" }
        XCTAssertEqual(Set(looks).count, AgentState.allCases.count)
    }

    func testVoiceOverHearsTheStateOnEveryRowActivityOrNot() {
        for state in AgentState.allCases {
            for activity in ["Edit a.swift", nil] as [String?] {
                let label = AgentRowText.accessibilityLabel(for: Fixture.agentSession(state: state, activity: activity))
                XCTAssertTrue(label.contains(AgentRowText.statePhrase(state)), label)
            }
        }
    }

    func testLiveDotsWearAHaloAndFinishedOnesDoNot() {
        XCTAssertEqual(AgentRowText.haloToken(.needsYou), .accentHalo)
        XCTAssertEqual(AgentRowText.haloToken(.working), .workingHalo)
        XCTAssertNil(AgentRowText.haloToken(.done))
        XCTAssertNil(AgentRowText.haloToken(.idle))
    }

    func testTheRowIsTheMockupsRow() {
        XCTAssertEqual(OMAgentRow.horizontalPadding, 14)
        XCTAssertEqual(OMAgentRow.verticalPadding, 11)
        XCTAssertEqual(OMAgentRow.lineSpacing, 10)
        XCTAssertEqual(OMAgentRow.dotDiameter, 8)
        XCTAssertEqual(OMAgentRow.haloWidth, 3)
        XCTAssertEqual(OMAgentRow.titleSize, 13)
        XCTAssertEqual(OMAgentRow.subtitleSize, 11.5)
        // The buttons start under the text: past an 8 pt dot, or a 20 pt logo, and 11 pt.
        XCTAssertEqual(OMAgentRow.textInset(showsProviderIcon: false), 19)
        XCTAssertEqual(OMAgentRow.textInset(showsProviderIcon: true), 31)
    }
}
