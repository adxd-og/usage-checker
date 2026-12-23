import XCTest
@testable import Omelette

/// Spec 2026-12-23 features 4.5 § F7: what a key answered can be seen without opening the island. The
/// strip's second line holds `maxCall` characters at most; how the command ran stands first on it, and
/// the call has what is left.
final class HotkeyAnswerRulesVerification2Tests: XCTestCase {
    /// A request whose call, as the row reads it, is `length` characters long ("Bash: xxx…").
    private func request(callOf length: Int, sandboxOff: Bool = false, inBackground: Bool = false) -> PendingPermission {
        let command = String(repeating: "x", count: length - "Bash: ".count)
        var request = Fixture.heldRequest(summary: command, detail: command)
        request.runMarks.sandboxOff = sandboxOff
        request.runMarks.inBackground = inBackground
        XCTAssertEqual(AgentRowText.heldCall(request).count, length, "the fixture's own premise")
        return request
    }

    private func text(_ request: PendingPermission) -> String {
        HotkeyAnswerRules.line(.allowed, request: request, project: "alpha", name: nil).text
    }

    /// With nothing to say about how it ran, nothing is taken from the call.
    func testWithoutMarksTheCallHasAllOfTheLine() {
        XCTAssertEqual(text(request(callOf: 120)), "Bash: " + String(repeating: "x", count: 114))
        XCTAssertEqual(text(request(callOf: 121)), "Bash: " + String(repeating: "x", count: 113) + "…")
    }

    /// The marks stand first also when nothing has to be cut, and a call that fills exactly what they
    /// leave is shown whole.
    func testHowItRanStandsFirstAlsoForACallThatIsNotCut() {
        for (sandboxOff, inBackground, marks) in [
            (true, false, "Sandbox off"),
            (false, true, "In the background"),
            (true, true, "Sandbox off, in the background"),
        ] {
            let short = request(callOf: 14, sandboxOff: sandboxOff, inBackground: inBackground)
            XCTAssertEqual(text(short), "\(marks) · Bash: xxxxxxxx")

            let left = HotkeyAnswerRules.maxCall - marks.count - 3
            let full = request(callOf: left, sandboxOff: sandboxOff, inBackground: inBackground)
            XCTAssertEqual(text(full), "\(marks) · Bash: " + String(repeating: "x", count: left - 6))
        }
    }
}
