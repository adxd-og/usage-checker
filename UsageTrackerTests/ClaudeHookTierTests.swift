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

    // MARK: Which set a version may get

    func testAVersionIsThreeNumbersAtTheStartOfWhatClaudePrints() {
        XCTAssertEqual(ClaudeVersion("2.1.357 (Claude Code)\n"), ClaudeVersion(major: 2, minor: 1, patch: 357))
        XCTAssertEqual(ClaudeVersion("2.1.78"), ClaudeVersion(major: 2, minor: 1, patch: 78))
        for text in ["", "Claude Code 2.1.357", "2.1", "2.1.357.4", "2.1.x", "v2.1.357", "2.2.0-beta.1", "2.1.-3", "2.1.٣", "2.1.99999999999999999999"] {
            XCTAssertNil(ClaudeVersion(text), text)
        }
    }

    func testVersionsCompareByNumber() {
        XCTAssertLessThan(ClaudeVersion(major: 2, minor: 1, patch: 78), ClaudeVersion(major: 2, minor: 1, patch: 335))
        XCTAssertLessThan(ClaudeVersion(major: 2, minor: 1, patch: 999), ClaudeVersion(major: 2, minor: 2, patch: 0))
        XCTAssertLessThan(ClaudeVersion(major: 2, minor: 9, patch: 9), ClaudeVersion(major: 3, minor: 0, patch: 0))
    }

    func testEachSetIsForItsVersionsAndAnUnknownOneGetsTheBaseSet() {
        let sets: [(String, ClaudeHookTier)] = [
            ("1.0.90", .base), ("2.1.77", .base), ("2.1.78", .errors), ("2.1.334", .errors),
            ("2.1.335", .full), ("2.2.0", .full), ("3.0.0", .full), ("no version", .base),
        ]
        for (text, tier) in sets {
            XCTAssertEqual(ClaudeHookTier.allowed(by: ClaudeVersion(text)), tier, text)
        }
        XCTAssertEqual(ClaudeHookTier.allowed(by: nil), .base)
    }

    /// The copies this Mac has, by where they are and what they are.
    private func allowed(_ copies: (place: String, version: String)...) -> ClaudeHookAllowance {
        ClaudeHookAllowance(copies: copies.map {
            ClaudeHookAllowance.Copy(place: $0.place, version: ClaudeVersion($0.version))
        })
    }

    func testTheLineUnderTheHooksForEachPairOfInstalledAndAllowed() {
        let tooMany = "does not know all of these hooks. Update writes the ones it knows."
        let lines: [(ClaudeHookTier, String, String?)] = [
            (.base, "2.1.77", nil),
            (.base, "2.1.90", "Update to show errors"),
            (.base, "2.1.357", "Update to show errors and interrupts"),
            (.errors, "2.1.77", "Claude Code 2.1.77 \(tooMany)"),
            (.errors, "2.1.90", nil),
            (.errors, "2.1.357", "Update to show interrupts"),
            (.full, "2.1.77", "Claude Code 2.1.77 \(tooMany)"),
            (.full, "2.1.90", "Claude Code 2.1.90 \(tooMany)"),
            (.full, "2.1.357", nil),
        ]
        for (installed, version, line) in lines {
            let known = allowed(("at ~/.local/bin/claude", version))
            XCTAssertEqual(ClaudeHookOffer.text(installed: installed, allowed: known), line, "\(installed) \(version)")
            XCTAssertEqual(ClaudeHookOffer.hasUpdate(installed: installed, allowed: known), line != nil, "\(installed) \(version)")
        }
    }

    /// `claude --version` answers for one copy only: with two, the line says which one it means.
    func testTheCopyThatDoesNotKnowTheHooksIsNamedByItsPlaceWhereThereAreTwo() {
        let new = "2.1.357"
        let old = "2.1.50"
        let app = "in the Claude app"
        let path = "at ~/.local/bin/claude"
        let lines: [(ClaudeHookAllowance, String)] = [
            (allowed((path, old)), "Claude Code 2.1.50"),
            (allowed((app, old)), "Claude Code 2.1.50"),
            (allowed((path, new), (app, old)), "Claude Code 2.1.50 in the Claude app"),
            (allowed((path, old), (app, new)), "Claude Code 2.1.50 at ~/.local/bin/claude"),
        ]
        for (found, copy) in lines {
            XCTAssertEqual(
                ClaudeHookOffer.text(installed: .full, allowed: found),
                "\(copy) does not know all of these hooks. Update writes the ones it knows."
            )
        }
    }

    func testNothingIsSaidWhereTheVersionOrTheInstallIsUnknown() {
        for installed in ClaudeHookTier.allCases {
            for unknown in [ClaudeHookAllowance.unknown, allowed(("at /usr/local/bin/claude", "no version"))] {
                XCTAssertEqual(unknown.tier, .base)
                XCTAssertNil(ClaudeHookOffer.text(installed: installed, allowed: unknown))
                XCTAssertFalse(ClaudeHookOffer.hasUpdate(installed: installed, allowed: unknown))
            }
        }
        let newest = allowed(("at ~/.local/bin/claude", "2.1.357"))
        XCTAssertNil(ClaudeHookOffer.text(installed: nil, allowed: newest), "the status says what is wrong there")
        XCTAssertFalse(ClaudeHookOffer.hasUpdate(installed: nil, allowed: newest))
    }

    /// Both copies read one `settings.json`, so the older one decides, and the line names it.
    func testAnOlderSecondCopyThatKeepsASetOffIsNamed() {
        let cli = (place: "at ~/.local/bin/claude", version: "2.1.357")
        for both in [allowed(cli, ("in the Claude app", "2.1.90")), allowed(("in the Claude app", "2.1.90"), cli)] {
            XCTAssertEqual(both.tier, .errors)
            XCTAssertEqual(
                ClaudeHookOffer.text(installed: .errors, allowed: both),
                "Claude Code 2.1.90 in the Claude app is older and keeps interrupts off."
            )
            XCTAssertFalse(ClaudeHookOffer.hasUpdate(installed: .errors, allowed: both), "there is nothing to write")
            XCTAssertEqual(ClaudeHookOffer.text(installed: .base, allowed: both), "Update to show errors")
        }
        XCTAssertEqual(
            ClaudeHookOffer.text(installed: .base, allowed: allowed(cli, ("in the Claude app", "2.1.40"))),
            "Claude Code 2.1.40 in the Claude app is older and keeps errors and interrupts off."
        )
        XCTAssertNil(ClaudeHookOffer.text(installed: .full, allowed: allowed(cli, ("in the Claude app", "2.1.340"))))
    }
}
