import XCTest
@testable import Omelette

/// UX pass 2026-12-23 § U1, O1: what changes how a Bash call runs is named beside Allow.
final class AgentRunMarksTests: XCTestCase {
    /// `tool_input` as the hook's JSON brings it, so a flag has the type it has there.
    private func summary(_ flags: String, tool: String = "Bash") throws -> ToolSummary {
        let json = #"{"command":"make","file_path":"~/a.swift"\#(flags.isEmpty ? "" : "," + flags)}"#
        let input = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
        return try XCTUnwrap(AgentToolSummary.make(toolName: tool, toolInput: input))
    }

    private func request(_ flags: String) throws -> PendingPermission {
        let summary = try summary(flags)
        var request = Fixture.heldRequest(summary: summary.headline, detail: summary.detail)
        request.runMarks = summary.runMarks
        return request
    }

    func testATrueFlagIsAMarkAndAFalseOrAnAbsentOneIsNot() throws {
        XCTAssertEqual(try summary(#""dangerouslyDisableSandbox":true"#).runMarks, AgentRunMarks(sandboxOff: true))
        XCTAssertEqual(try summary(#""run_in_background":true"#).runMarks, AgentRunMarks(inBackground: true))
        XCTAssertEqual(
            try summary(#""dangerouslyDisableSandbox":false,"run_in_background":false"#).runMarks, AgentRunMarks()
        )
        XCTAssertEqual(try summary("").runMarks, AgentRunMarks())
    }

    /// A mark too many costs a glance, a missing one hides that the sandbox is off.
    func testAValueThatIsNotABooleanIsAMarkOnlyWhenItSaysTrue() throws {
        for value in [#""true""#, #"" True ""#, "1"] {
            XCTAssertTrue(try summary(#""dangerouslyDisableSandbox":\#(value)"#).runMarks.sandboxOff, value)
        }
        for value in [#""false""#, #""yes""#, "2", "0", "null", "[true]", #"{"on":true}"#] {
            XCTAssertFalse(try summary(#""dangerouslyDisableSandbox":\#(value)"#).runMarks.sandboxOff, value)
        }
    }

    func testOnlyBashsInputIsReadForThem() throws {
        XCTAssertEqual(try summary(#""dangerouslyDisableSandbox":true"#, tool: "Edit").runMarks, AgentRunMarks())
    }

    func testACommandCutOnTheWireKeepsItsMarks() throws {
        let cut = try summary(#""dangerouslyDisableSandbox":true,"_omelette_truncated":true"#)
        XCTAssertTrue(cut.truncated)
        XCTAssertEqual(cut.runMarks, AgentRunMarks(sandboxOff: true))
    }

    func testAnEventCarriesThemFromTheHooksPayload() throws {
        let payload = AgentFixture.claude(
            "PermissionRequest",
            extra: #""tool_name":"Bash","tool_input":{"command":"make","dangerouslyDisableSandbox":true}"#
        )
        let event = try AgentEventDecoder.decode(AgentFixture.envelope(payload: payload))
        XCTAssertEqual(event.toolRunMarks, AgentRunMarks(sandboxOff: true))
        XCTAssertEqual(try AgentEventDecoder.decode(AgentFixture.envelope(payload: AgentFixture.stop)).toolRunMarks, AgentRunMarks())
    }

    func testTheRowTheBannerAndBothButtonsNameThem() throws {
        let off = try request(#""dangerouslyDisableSandbox":true"#)
        XCTAssertEqual(AgentRowText.heldLook(of: off).marks, "Sandbox off")
        XCTAssertEqual(
            AgentNotificationRules.permissionSubtitle(toolName: "Bash", marks: off.runMarks), "Wants to run Bash · Sandbox off"
        )
        XCTAssertEqual(
            AgentRowText.answerLabel("Allow", held: off, project: "alpha"), "Allow Bash: make, Sandbox off, in alpha"
        )
        XCTAssertEqual(
            AgentRowText.answerLabel("Deny", held: off, project: "alpha"), "Deny Bash: make, Sandbox off, in alpha"
        )
        XCTAssertEqual(
            AgentRowText.heldLook(of: try request(#""run_in_background":true"#)).marks, "In the background"
        )
        let both = try request(#""dangerouslyDisableSandbox":true,"run_in_background":true"#)
        XCTAssertEqual(AgentRowText.heldLook(of: both).marks, "Sandbox off, in the background")

        let usual = try request("")
        XCTAssertNil(AgentRowText.heldLook(of: usual).marks)
        XCTAssertEqual(AgentNotificationRules.permissionSubtitle(toolName: "Bash", marks: usual.runMarks), "Wants to run Bash")
        XCTAssertEqual(AgentRowText.answerLabel("Allow", held: usual, project: "alpha"), "Allow Bash: make, in alpha")
    }
}
