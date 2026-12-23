import XCTest
@testable import Omelette

/// Features 4.5 § F7: what a key answered can be seen without opening the island, in a strip under
/// the notch or the menu bar of the display with the pointer.
final class HotkeyAnswerRulesTests: XCTestCase {
    private func line(
        _ kind: AgentRowTrace.Kind, _ request: PendingPermission, project: String? = "alpha", name: String? = nil
    ) -> HotkeyAnswerLine {
        HotkeyAnswerRules.line(kind, request: request, project: project, name: name)
    }

    /// VoiceOver says the row's own line at the same moment, and one announcement may cut the other
    /// off, so this one says the answer too, and first.
    func testTheStripSaysTheAnswerTheProjectAndTheCall() {
        let request = Fixture.heldRequest(summary: "npm test", detail: "npm test")
        XCTAssertEqual(
            line(.allowed, request),
            HotkeyAnswerLine(
                title: "Allowed · alpha", text: "Bash: npm test", spoken: "Allowed. Bash: npm test, in alpha"
            )
        )
        XCTAssertEqual(line(.denied, request).title, "Denied · alpha")
        XCTAssertEqual(line(.denied, request).spoken, "Denied. Bash: npm test, in alpha")
        XCTAssertEqual(line(.backInTerminal, request).title, "Back in the terminal · alpha")
        XCTAssertEqual(line(.backInTerminal, request).spoken, "Back in the terminal. Bash: npm test, in alpha")
    }

    /// The row's own label (features 4.5 § F4).
    func testTwoAgentsOfOneProjectAreToldApartByTheirNames() {
        let request = Fixture.heldRequest(summary: "npm test", detail: "npm test")
        let named = line(.allowed, request, name: "fix the login")
        XCTAssertEqual(named.title, "Allowed · alpha · fix the login")
        XCTAssertEqual(named.spoken, "Allowed. Bash: npm test, in alpha · fix the login")
        XCTAssertNotEqual(named, line(.allowed, request, name: "tidy the tests"))
    }

    /// The agent's description can say anything; the strip shows what ran.
    func testTheStripShowsTheCommandAndNotTheAgentsWordsForIt() {
        let request = Fixture.heldRequest(summary: "Clear the derived data", detail: "rm -rf build", described: true)
        XCTAssertEqual(line(.allowed, request).text, "Bash: rm -rf build")
    }

    /// The strip draws two lines and cuts what is left over, so how it ran stands first and the
    /// call is cut to what the marks leave.
    func testALongCallIsCutAndHowItRanIsStillSaid() {
        let command = String(repeating: "x", count: 300)
        var request = Fixture.heldRequest(summary: command, detail: command)
        request.runMarks.sandboxOff = true
        let said = line(.allowed, request)
        XCTAssertEqual(said.text, "Sandbox off · Bash: " + String(repeating: "x", count: 99) + "…")
        XCTAssertEqual(said.text.count, HotkeyAnswerRules.maxCall)
        request.runMarks.inBackground = true
        let both = line(.allowed, request).text
        XCTAssertTrue(both.hasPrefix("Sandbox off, in the background · Bash: xxx"), both)
        XCTAssertEqual(both.count, HotkeyAnswerRules.maxCall)
        XCTAssertTrue(said.spoken.hasPrefix("Allowed. Bash: xxx"), said.spoken)
        XCTAssertTrue(said.spoken.hasSuffix(", the line goes on, Sandbox off, in alpha"), said.spoken)
    }

    /// The agent ended while its request was answered.
    func testWithoutAProjectTheAnswerStandsAlone() {
        let request = Fixture.heldRequest(summary: "npm test", detail: "npm test")
        XCTAssertEqual(
            line(.denied, request, project: nil),
            HotkeyAnswerLine(title: "Denied", text: "Bash: npm test", spoken: "Denied. Bash: npm test")
        )
    }

    func testAPressThatAnsweredNothingHasALineOfItsOwn() {
        XCTAssertEqual(
            HotkeyAnswerRules.line(notAnswered: .early),
            HotkeyAnswerLine(title: "Not answered", text: "Press again.", spoken: "Not answered. Press again.")
        )
        XCTAssertEqual(
            HotkeyAnswerRules.line(notAnswered: .expired).spoken,
            "Not answered. The request ran out. Answer it in the terminal."
        )
    }

    func testTheStripHangsUnderTheNotchOrTheMenuBar() {
        let size = CGSize(width: 177.5, height: 51)
        func frame(_ screen: IslandScreen) -> CGRect { HotkeyAnswerRules.frame(size: size, on: screen) }
        XCTAssertEqual(frame(ScreenFixture.builtIn), CGRect(x: 667, y: 893, width: 178, height: 51))
        XCTAssertEqual(frame(ScreenFixture.externalRight), CGRect(x: 2703, y: 1359, width: 178, height: 51))
        XCTAssertEqual(
            frame(ScreenFixture.externalRightMenuBarHidden), CGRect(x: 2703, y: 1383, width: 178, height: 51),
            "nothing at the top: under the edge"
        )
        // Island on displays without a notch is off: a second display's visible frame does not leave
        // out its menu bar, so the bar's measured height does.
        var bare = ScreenFixture.externalRightMenuBarHidden
        bare.measuredMenuBarHeight = 24
        bare.virtualNotchAllowed = false
        XCTAssertEqual(frame(bare), CGRect(x: 2703, y: 1359, width: 178, height: 51))
    }

    // MARK: One line at a time

    func testASecondAnswerIsNotTakenAwayByTheFirstOnesTimer() {
        let request = Fixture.heldRequest(summary: "npm test", detail: "npm test")
        var strip = HotkeyStripState()
        let first = strip.show(line(.allowed, request))
        let second = strip.show(line(.denied, request))
        XCTAssertTrue(second.isNew)
        XCTAssertFalse(strip.ended(first.number))
        XCTAssertEqual(strip.line, line(.denied, request))
        XCTAssertTrue(strip.ended(second.number))
        XCTAssertNil(strip.line)
    }

    /// A key that macOS repeats must not flood VoiceOver.
    func testTheSameLineAgainStartsItsTimeOverAndIsNotNews() {
        let said = line(.allowed, Fixture.heldRequest(summary: "npm test", detail: "npm test"))
        var strip = HotkeyStripState()
        let first = strip.show(said)
        XCTAssertTrue(first.isNew)
        let again = strip.show(said)
        XCTAssertFalse(again.isNew)
        XCTAssertFalse(strip.ended(first.number), "its time started over")
        XCTAssertTrue(strip.ended(again.number))
        XCTAssertTrue(strip.show(said).isNew, "the strip had gone")
    }
}
