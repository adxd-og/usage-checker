import XCTest
@testable import Omelette

/// UX pass 2026-12-23 § U1, O1: the three strings of the banner with Allow and Deny, from the held
/// request itself, so that nothing the request says about its own words is lost on the way.
final class AgentPermissionBannerTests: XCTestCase {
    /// A request as `PermissionBroker` holds it for this call.
    private func held(_ tool: String, _ input: [String: Any], sessionID: String = "claude:s1") -> PendingPermission {
        let summary = AgentToolSummary.make(toolName: tool, toolInput: input)
        var request = Fixture.heldRequest(
            sessionID: sessionID, tool: tool, summary: summary?.headline, detail: summary?.detail,
            described: summary?.headlineIsDescription ?? false, attention: summary?.attention
        )
        request.runMarks = summary?.runMarks ?? AgentRunMarks()
        return request
    }

    private func banner(_ request: PendingPermission) -> PermissionBanner {
        AgentNotificationRules.permissionBanner(for: request, projectName: "alpha", source: .claude)
    }

    private let described: [String: Any] = ["command": "rm -rf build", "description": "Clear the derived data"]

    func testADescriptionIsQuotedWithItsCommandUnderIt() {
        XCTAssertEqual(
            banner(held("Bash", described)),
            PermissionBanner(
                title: "alpha · Claude Code", subtitle: "Wants to run Bash",
                body: "“Clear the derived data”\nrm -rf build"
            )
        )
    }

    func testWordsThatAreNotTheAgentsAreNotQuoted() {
        var request = held("Bash", described)
        request.summaryIsDescription = false
        XCTAssertEqual(banner(request).body, "Clear the derived data\nrm -rf build")
        XCTAssertEqual(banner(held("Edit", ["file_path": "~/alpha/a.swift"])).body, "Edit a.swift\n~/alpha/a.swift")
    }

    func testWhatChangesHowTheCallRunsIsInTheSubtitle() {
        let request = held("Bash", ["command": "make", "dangerouslyDisableSandbox": true, "run_in_background": true])
        XCTAssertEqual(banner(request).subtitle, "Wants to run Bash · Sandbox off, in the background")
        XCTAssertEqual(banner(request).body, "make")
    }

    func testAQuestionAndAPlanAreNamedAsSuch() {
        let question = held("AskUserQuestion", ["questions": [["question": "Ship today?"]]])
        XCTAssertEqual(banner(question).subtitle, "Wants to ask you a question")
        let plan = held("ExitPlanMode", ["plan": "# Rework the ring\nStep one."])
        XCTAssertEqual(banner(plan).subtitle, "Wants to show you a plan")
    }

    func testAnUnknownSessionIsAnAgentOfTheSourceItsIDCarries() {
        func title(_ sessionID: String, _ project: String?, _ source: AgentSource?) -> String {
            let request = held("Bash", described, sessionID: sessionID)
            return AgentNotificationRules.permissionBanner(for: request, projectName: project, source: source).title
        }
        XCTAssertEqual(title("codex:t1", nil, nil), "An agent · Codex")
        XCTAssertEqual(title("claude:s1", nil, nil), "An agent · Claude Code")
        XCTAssertEqual(title("t1", "alpha", .codex), "alpha · Codex", "a known session names its own")
    }
}
