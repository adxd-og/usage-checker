import XCTest
@testable import Omelette

/// Liquid-glass spec § Design → Settings, "Integrations: Claude Code (hooks, status line,
/// MCP), Codex (hooks, notify, MCP), permissions, command line; replaces Agents tab +
/// CommandLineSettingsView in General" (`Settings-Integrations.dc.html`), with status as a
/// dot and text. The 2.x text rules (`AgentsSettingsText`, `CommandLineSettingsText`)
/// keep their own tests.
final class IntegrationsSettingsCopyTests: XCTestCase {
    private let awaiting = AgentHooksInstaller.CodexTrustStatus.awaitingTrust(
        untrusted: ["PermissionRequest", "PreToolUse"]
    )

    // MARK: Status

    func testTheDotFollowsThe2xColours() {
        XCTAssertEqual(AgentsSettingsText.hookStatusDot(.installed), .ok)
        XCTAssertEqual(AgentsSettingsText.hookStatusDot(.outdated), .warning)
        XCTAssertEqual(AgentsSettingsText.hookStatusDot(.notInstalled), .muted)
        XCTAssertEqual(AgentsSettingsText.hookStatusDot(.conflict("x")), .critical)
    }

    func testAnInstallersStateIsADotAndItsWords() {
        XCTAssertEqual(IntegrationsSettingsCopy.installStatus(.installed), SettingsStatus(text: "Installed", dot: .ok))
        XCTAssertEqual(IntegrationsSettingsCopy.installStatus(.notInstalled), SettingsStatus(text: "Not installed", dot: .muted))
        XCTAssertEqual(
            IntegrationsSettingsCopy.installStatus(.outdated),
            SettingsStatus(text: "Installed — older than this build", dot: .warning)
        )
        XCTAssertEqual(
            IntegrationsSettingsCopy.installStatus(.conflict("x")),
            SettingsStatus(text: "Can't write — something else owns this", dot: .critical)
        )
    }

    // MARK: Notes

    func testCodexHooksAwaitingTrustSayWhatIsLeftInAmber() {
        XCTAssertEqual(
            IntegrationsSettingsCopy.codexTrustNote(hooks: .installed, trust: awaiting),
            SettingsCaption(
                text: "Run /hooks in Codex once and trust the Brioche hooks (2 awaiting) — until then Codex ignores them",
                token: .warning
            )
        )
    }

    func testTrustedOrUninstalledCodexHooksNeedNoNote() {
        XCTAssertNil(IntegrationsSettingsCopy.codexTrustNote(hooks: .installed, trust: .trusted))
        XCTAssertNil(IntegrationsSettingsCopy.codexTrustNote(hooks: .notInstalled, trust: awaiting))
    }

    func testPermissionsSayWhyTheyDoNothingYet() {
        XCTAssertEqual(
            IntegrationsSettingsCopy.permissionsNote(claude: .notInstalled, codexHooks: .notInstalled, codexTrust: awaiting),
            SettingsCaption(
                text: "Inactive until the Claude Code or Codex hooks above are installed (and, for Codex, trusted).",
                token: .warning
            )
        )
        XCTAssertNil(IntegrationsSettingsCopy.permissionsNote(claude: .installed, codexHooks: .notInstalled, codexTrust: awaiting))
    }

    func testAStatusLineSomeoneElseOwnsIsQuoted() {
        XCTAssertEqual(
            IntegrationsSettingsCopy.statusLineConflictNote(.conflict("bash ~/sl.sh")),
            SettingsCaption(text: CommandLineSettingsText.conflictCaption("bash ~/sl.sh"), token: .secondary)
        )
        XCTAssertNil(IntegrationsSettingsCopy.statusLineConflictNote(.installed))
    }

    func testACodexNotifySomeoneElseOwnsIsQuoted() {
        XCTAssertEqual(
            IntegrationsSettingsCopy.codexNotifyConflictNote(.conflict(#"notify = ["x"]"#)),
            SettingsCaption(text: "config.toml already has a notify of its own:\n" + #"notify = ["x"]"#, token: .secondary)
        )
        XCTAssertNil(IntegrationsSettingsCopy.codexNotifyConflictNote(.notInstalled))
    }

    func testOnlyAConflictOffersToCopyOurLine() {
        XCTAssertTrue(IntegrationsSettingsCopy.isConflict(.conflict("x")))
        XCTAssertFalse(IntegrationsSettingsCopy.isConflict(.installed))
        XCTAssertFalse(IntegrationsSettingsCopy.isConflict(.outdated))
        XCTAssertFalse(IntegrationsSettingsCopy.isConflict(.notInstalled))
    }

    // MARK: Failures and files

    func testAnUnreadableFileIsNamedAndNotOverwritten() {
        let error = SettingsFile.Error.unparsable(URL(fileURLWithPath: "/tmp/p7/settings.json"))
        XCTAssertEqual(
            IntegrationsSettingsCopy.failure(error),
            "settings.json isn't valid — Brioche won't overwrite a file it can't read. Fix or move it and try again."
        )
    }

    func testAnotherToolsSettingIsQuoted() {
        XCTAssertEqual(
            IntegrationsSettingsCopy.failure(SettingsFile.Error.conflict("statusLine")),
            "Another tool already owns that setting: statusLine"
        )
    }

    func testAnyOtherErrorIsItsOwnDescription() {
        let error = NSError(domain: "p7", code: 1, userInfo: [NSLocalizedDescriptionKey: "Disk full"])
        XCTAssertEqual(IntegrationsSettingsCopy.failure(error), "Disk full")
    }

    /// Ruling S1: the rows' previews are one right-click away, named after 2.x's
    /// disclosure ("What will be written").
    func testTheContextMenuCopiesWhatWillBeWritten() {
        XCTAssertEqual(IntegrationsSettingsCopy.copyPreviewTitle, "Copy what will be written")
        XCTAssertEqual(CommandLineSettingsText.statusLinePreviewTitle, "What will be written")
    }

    func testTheContextMenuOpensTheFileByName() {
        XCTAssertEqual(IntegrationsSettingsCopy.openFileTitle(URL(fileURLWithPath: "/tmp/p7/.claude.json")), "Open .claude.json")
        XCTAssertEqual(IntegrationsSettingsCopy.openFileTitle(URL(fileURLWithPath: "/tmp/p7/config.toml")), "Open config.toml")
    }

    // MARK: Words

    func testTheLong2xCaptionsSurviveAsHelp() {
        XCTAssertEqual(IntegrationsSettingsCopy.statusLineHelp, CommandLineSettingsText.statusLineCaption)
        XCTAssertTrue(IntegrationsSettingsCopy.claudeMCPHelp.contains(CommandLineSettingsText.mcpCaption))
        XCTAssertTrue(IntegrationsSettingsCopy.claudeMCPHelp.contains(CommandLineSettingsText.mcpClaudeCaption))
        XCTAssertEqual(IntegrationsSettingsCopy.codexMCPHelp, CommandLineSettingsText.mcpCodexCaption)
        XCTAssertEqual(IntegrationsSettingsCopy.commandHelp, CommandLineSettingsText.pathCaption)
        XCTAssertTrue(IntegrationsSettingsCopy.claudeHooksHelp.contains("settings.json.omelette-backup"))
        XCTAssertTrue(IntegrationsSettingsCopy.codexHooksHelp.contains("~/.codex/hooks.json"))
        XCTAssertTrue(IntegrationsSettingsCopy.codexNotifyHelp.contains("top-level key"))
        XCTAssertTrue(IntegrationsSettingsCopy.permissionsHelp.contains("after two minutes"))
        XCTAssertTrue(IntegrationsSettingsCopy.permissionsHelp.contains("in the island only while the terminal running that agent"))
    }

    func testTheRowsReadAsTheMockup() {
        XCTAssertEqual(IntegrationsSettingsCopy.claudeHeader, "Claude Code")
        XCTAssertEqual(IntegrationsSettingsCopy.codexHeader, "Codex")
        XCTAssertEqual(IntegrationsSettingsCopy.hooksTitle, "Hooks")
        XCTAssertEqual(IntegrationsSettingsCopy.statusLineTitle, "Status line")
        XCTAssertEqual(IntegrationsSettingsCopy.mcpTitle, "MCP server")
        XCTAssertEqual(IntegrationsSettingsCopy.codexNotifyTitle, "Notify for finished turns")
        XCTAssertEqual(IntegrationsSettingsCopy.claudeHooksCaption, "Each event is read on this Mac and Brioche sends it to no server. The chat's name and a short activity line go into its status file, and an agent that asks Brioche's MCP server receives them.")
        XCTAssertEqual(IntegrationsSettingsCopy.statusLineCaption, "Session window, reset time, today's cost in Claude Code's status bar.")
        XCTAssertEqual(IntegrationsSettingsCopy.claudeMCPCaption, "Read-only: get_usage, get_agents, get_sessions.")
        XCTAssertEqual(IntegrationsSettingsCopy.codexHooksCaption, "Trust once with /hooks inside Codex.")
        XCTAssertEqual(IntegrationsSettingsCopy.permissionsHeader, "Permissions")
        XCTAssertEqual(IntegrationsSettingsCopy.permissionsTitle, "Answer permission requests from Brioche")
        XCTAssertEqual(
            IntegrationsSettingsCopy.permissionsCaption,
            "Allow / Deny show only while that terminal isn't in front. Unanswered requests go back after 2 minutes."
        )
        XCTAssertEqual(IntegrationsSettingsCopy.commandLineHeader, "Command line")
        XCTAssertEqual(IntegrationsSettingsCopy.commandTitle, "brioche")
        XCTAssertEqual(IntegrationsSettingsCopy.copyPathButton, "Copy PATH line")
        XCTAssertEqual(IntegrationsSettingsCopy.copiedButton, "Copied")
        XCTAssertEqual(IntegrationsSettingsCopy.revealButton, "Reveal in Finder")
        XCTAssertEqual(
            IntegrationsSettingsCopy.commandLineFooter,
            "Add the PATH line to ~/.zshrc, then brioche status works from any terminal."
        )
        XCTAssertEqual(IntegrationsSettingsCopy.copyStatusLineCommand, "Copy Brioche's command")
        XCTAssertEqual(IntegrationsSettingsCopy.copyCodexNotifyLine, "Copy Brioche's line")
    }

    /// The helper hands Brioche the whole event, prompts included (`HookHelper/main.swift`). Brioche
    /// sends it to no server, but one line of it is in `status.json`, and `get_agents` answers with
    /// that line: whoever installs the hooks reads both.
    func testTheHooksWordsSayWhatTheyHandOverAndWhoReceivesTheActivityLine() {
        for words in [IntegrationsSettingsCopy.claudeHooksHelp, IntegrationsSettingsCopy.codexHooksHelp] {
            XCTAssertTrue(words.contains("hand each event, prompts and tool input included, to Brioche"), words)
        }
        for words in [
            IntegrationsSettingsCopy.claudeHooksCaption, IntegrationsSettingsCopy.claudeHooksHelp,
            IntegrationsSettingsCopy.codexHooksHelp,
        ] {
            XCTAssertTrue(words.contains("sends it to no server"), words)
            XCTAssertTrue(words.contains("status file"), words)
            XCTAssertTrue(words.contains("chat's name and a short activity line go into"), words)
            XCTAssertTrue(words.contains("an agent that asks Brioche's MCP server receives them"), words)
            XCTAssertFalse(words.contains("sent anywhere"), words)
        }
    }

    /// Spec 2026-12-23 features 4.5 § F5: Claude Code ignores `async` on the interrupt's hook, so it
    /// waits for that one too. True with each of the three sets.
    func testTheHooksHelpSaysWhatClaudeCodeWaitsFor() {
        let words = IntegrationsSettingsCopy.claudeHooksHelp
        XCTAssertTrue(words.contains("While Allow / Deny is on, Claude Code waits for the permission hook, up to two minutes when the terminal is not in front. It also waits for the hook that reports an interrupt, where there is one, and that one answers at once. It waits for no other."), words)
        XCTAssertFalse(words.contains("none of them but the permission hook"), words)
    }

    /// Spec 2026-12-23 UX pass § U3, O26: until the first read lands a row claims nothing.
    func testARowNotReadYetIsChecking() {
        XCTAssertEqual(IntegrationsSettingsCopy.installStatus(nil), SettingsStatus(text: "Checking…", dot: .muted))
    }

    /// The state on screen is from before the press until the read after it lands.
    func testARowWhoseActionIsBeingReadBackIsChecking() {
        XCTAssertEqual(
            IntegrationsSettingsCopy.installStatus(.notInstalled, isBusy: true),
            SettingsStatus(text: "Checking…", dot: .muted)
        )
        XCTAssertEqual(
            IntegrationsSettingsCopy.installStatus(.installed, isBusy: false),
            IntegrationsSettingsCopy.installStatus(.installed)
        )
    }

    /// Which of the two command names an installer writes is known only after the read.
    func testThePreviewNamesNothingUntilTheFirstRead() {
        XCTAssertEqual(IntegrationsSettingsCopy.preview(isRead: false) { "brioche mcp" }, "Checking…")
        XCTAssertEqual(IntegrationsSettingsCopy.preview(isRead: true) { "brioche mcp" }, "brioche mcp")
    }

    // MARK: Newer hooks (spec 2026-12-23 features 4.5 § F5)

    /// Something to gain is no warning; hooks that Claude Code complains about at every start are one.
    /// The row's status stays "Installed" either way.
    func testTheHooksRowSaysWhatAnUpdateWouldChange() {
        func allowed(_ version: String) -> ClaudeHookAllowance {
            ClaudeHookAllowance(copies: [.init(place: "in the Claude app", version: ClaudeVersion(version))])
        }
        XCTAssertEqual(
            IntegrationsSettingsCopy.claudeHooksOffer(installed: .base, allowed: allowed("2.1.357")),
            SettingsCaption(text: "Update to show errors and interrupts", token: .secondary)
        )
        XCTAssertEqual(
            IntegrationsSettingsCopy.claudeHooksOffer(installed: .full, allowed: allowed("2.1.90")),
            SettingsCaption(
                text: "Claude Code 2.1.90 does not know all of these hooks. Update writes the ones it knows.",
                token: .warning
            )
        )
        XCTAssertNil(IntegrationsSettingsCopy.claudeHooksOffer(installed: .full, allowed: allowed("2.1.357")))
        XCTAssertNil(IntegrationsSettingsCopy.claudeHooksOffer(installed: nil, allowed: allowed("2.1.357")))
    }

    /// Eight, nine or ten, by Claude Code's version (`ClaudeHookTier`).
    func testNoWordsCountClaudeCodesHooks() {
        for words in [IntegrationsSettingsCopy.claudeHooksHelp, OnboardingCopy.agentsDescription] {
            XCTAssertTrue(words.contains("~/.claude/settings.json"), words)
            for number in ["seven", "eight", "nine", "ten"] {
                let counts = words.range(of: "\\b\(number)\\b", options: [.regularExpression, .caseInsensitive])
                XCTAssertNil(counts, "\(number): \(words)")
            }
        }
    }
}
