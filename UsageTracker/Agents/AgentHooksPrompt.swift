import Foundation

/// Whether to offer the one-time "turn on precise agent status" prompt.
///
/// Hooks stay opt-in — nothing is written to `~/.claude/settings.json` without a
/// click — so this decides only whether to *ask*. Pure over its inputs, and the
/// file check takes its URLs, so a test never reaches the real `~/.claude`.
enum AgentHooksPrompt {
    /// Show the prompt only when there is something to gain and the user has not
    /// answered yet: Claude Code has been used on this machine, our hooks are not
    /// installed, and the prompt was not dismissed.
    ///
    /// `.outdated` and `.installed` never prompt — the hooks are already there and
    /// Settings › Integrations owns the update — and neither does `.conflict`, where a
    /// one-click install would fail anyway.
    static func shouldShow(claudePresent: Bool, status: HookInstallStatus, dismissed: Bool) -> Bool {
        claudePresent && status == .notInstalled && !dismissed
    }

    /// The one-time launch banner's words (`UsageNotifier.promptForHooksIfNeeded`).
    static let bannerTitle = "See what your agents are doing"
    static let bannerBody = "Brioche can show which Claude Code agent is working or waiting for you. "
        + "\(AgentListCopy.hooksBannerNote); reversible in \(SettingsPath.path(.integrations))."

    /// What every button that installs Claude Code's hooks runs (the popover's row, the
    /// notification's action, the tour, Settings), so no two of them can write another path or
    /// another set. The installer itself stays pure over its URLs; this is the one place that names
    /// the real ones and asks which set the installed Claude Code may get.
    @MainActor static func installClaudeHooks() throws {
        try AgentHooksInstaller.installClaude(
            settingsURL: AgentPaths.claudeSettingsURL,
            helperPath: AgentPaths.helperSymlinkURL.path,
            tier: ClaudeHookSupport.shared.allowed.tier
        )
    }

    /// Has Claude Code ever run here? Its project transcripts or a settings file
    /// of its own are the two traces it leaves whether or not hooks exist.
    static func claudeIsPresent(
        projectsURL: URL = AgentPaths.claudeProjectsURL,
        settingsURL: URL = AgentPaths.claudeSettingsURL
    ) -> Bool {
        let fm = FileManager.default
        return fm.fileExists(atPath: projectsURL.path) || fm.fileExists(atPath: settingsURL.path)
    }
}
