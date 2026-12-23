import XCTest
@testable import Omelette

/// Spec 2026-12-23 features 4.5 § F5, the hook tiers: an event name an older Claude Code does not
/// know costs its user the whole settings file, so each version gets the set it knows, and an
/// install of any set is current.
final class ClaudeHookTierTests: XCTestCase {
    private let helper = "/Users/tester/Library/Application Support/UsageTracker/bin/omelette-hook"
    private var directory: URL!
    private var settingsURL: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("ClaudeHookTierTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        settingsURL = directory.appendingPathComponent("settings.json")
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private let eight: Set<String> = [
        "SessionStart", "UserPromptSubmit", "PreToolUse", "PostToolUse", "PermissionRequest", "Notification",
        "Stop", "SessionEnd",
    ]

    private func template(_ tier: ClaudeHookTier) -> [String: Any] {
        AgentHooksInstaller.claudeTemplate(helperPath: helper, tier: tier)
    }

    private func matchers(_ event: String, _ tier: ClaudeHookTier) throws -> [String] {
        try XCTUnwrap(template(tier)[event] as? [[String: Any]]).compactMap { $0["matcher"] as? String }
    }

    private func entry(_ event: String, _ tier: ClaudeHookTier) throws -> [String: Any] {
        let groups = try XCTUnwrap(template(tier)[event] as? [[String: Any]])
        return try XCTUnwrap((groups.first?["hooks"] as? [[String: Any]])?.first)
    }

    private func install() -> ClaudeHooksInstall {
        AgentHooksInstaller.claudeInstall(settingsURL: settingsURL, helperPath: helper)
    }

    // MARK: The sets

    func testTheBaseSetIsTheOneFromBefore() throws {
        XCTAssertEqual(Set(template(.base).keys), eight)
        XCTAssertEqual(try matchers("Notification", .base), ["permission_prompt", "idle_prompt"])
        XCTAssertEqual(
            SettingsFile.canonicalJSON(AgentHooksInstaller.claudeTemplate(helperPath: helper)),
            SettingsFile.canonicalJSON(template(.base)), "what a caller that names no set gets"
        )
    }

    func testTheErrorSetAddsTheFailedTurnAndTheThreeLimitNotices() throws {
        XCTAssertEqual(Set(template(.errors).keys), eight.union(["StopFailure"]))
        XCTAssertEqual(try matchers("Notification", .errors), [
            "permission_prompt", "idle_prompt",
            "quota_auto_resume_fired", "quota_auto_resume_stale", "quota_auto_resume_disabled",
        ])
        XCTAssertEqual(try entry("StopFailure", .errors)["async"] as? Bool, true)
        XCTAssertTrue(AgentHooksInstaller.claudePreviewJSON(helperPath: helper, tier: .errors).contains("StopFailure"))
        XCTAssertFalse(AgentHooksInstaller.claudePreviewJSON(helperPath: helper).contains("StopFailure"))
    }

    /// Claude Code ignores `async` on this event, so the entry does not claim it, and asks for little time.
    func testTheFullSetAddsTheInterrupt() throws {
        XCTAssertEqual(Set(template(.full).keys), eight.union(["StopFailure", "Interrupt"]))
        XCTAssertEqual(try matchers("Notification", .full), try matchers("Notification", .errors))
        XCTAssertNil(try entry("Interrupt", .full)["async"])
        XCTAssertEqual(try entry("Interrupt", .full)["timeout"] as? Int, 5)
    }

    // MARK: In a settings file

    func testAnInstallOfAnySetIsCurrentAndSaysWhichItIs() throws {
        XCTAssertEqual(install(), ClaudeHooksInstall(status: .notInstalled, tier: nil))
        for tier in ClaudeHookTier.allCases {
            try AgentHooksInstaller.installClaude(settingsURL: settingsURL, helperPath: helper, tier: tier)
            XCTAssertEqual(install(), ClaudeHooksInstall(status: .installed, tier: tier))
            XCTAssertEqual(AgentHooksInstaller.claudeStatus(settingsURL: settingsURL, helperPath: helper), .installed)
        }
        try Data("{ not json".utf8).write(to: settingsURL)
        XCTAssertEqual(
            install(), ClaudeHooksInstall(status: .conflict(AgentHooksInstaller.unparsableReason), tier: nil)
        )
    }

    func testASetWithAPieceMissingIsOlder() throws {
        try AgentHooksInstaller.installClaude(settingsURL: settingsURL, helperPath: helper, tier: .full)
        var file = try SettingsFile.readJSON(settingsURL)
        var hooks = try XCTUnwrap(file["hooks"] as? [String: Any])
        hooks["StopFailure"] = nil
        file["hooks"] = hooks
        try JSONSerialization.data(withJSONObject: file).write(to: settingsURL)
        XCTAssertEqual(install(), ClaudeHooksInstall(status: .outdated, tier: nil))
    }

    func testMovingBetweenSetsLeavesNothingOfTheOldOneAndNobodyElsesHookTouched() throws {
        let theirs: [String: Any] = ["hooks": ["Interrupt": [["matcher": "user", "hooks": [["type": "command", "command": "say stopped"]]]]]]
        try JSONSerialization.data(withJSONObject: theirs).write(to: settingsURL)
        func interruptCommands() throws -> [String] {
            let hooks = try XCTUnwrap(try SettingsFile.readJSON(settingsURL)["hooks"] as? [String: Any])
            let groups = hooks["Interrupt"] as? [[String: Any]] ?? []
            return groups.flatMap { $0["hooks"] as? [[String: Any]] ?? [] }.compactMap { $0["command"] as? String }
        }

        try AgentHooksInstaller.installClaude(settingsURL: settingsURL, helperPath: helper, tier: .base)
        try AgentHooksInstaller.installClaude(settingsURL: settingsURL, helperPath: helper, tier: .full)
        XCTAssertEqual(install().tier, .full)
        XCTAssertEqual(try interruptCommands(), ["say stopped", "'\(helper)'"])

        try AgentHooksInstaller.installClaude(settingsURL: settingsURL, helperPath: helper, tier: .base)
        XCTAssertEqual(install().tier, .base)
        XCTAssertEqual(try interruptCommands(), ["say stopped"])

        try AgentHooksInstaller.installClaude(settingsURL: settingsURL, helperPath: helper, tier: .full)
        try AgentHooksInstaller.removeClaude(settingsURL: settingsURL, helperPath: helper)
        XCTAssertEqual(install().status, .notInstalled)
        XCTAssertEqual(try interruptCommands(), ["say stopped"])
    }
}
