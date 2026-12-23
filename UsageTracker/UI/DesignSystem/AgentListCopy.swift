/// The words around the agents list: the link under it, the one-time hooks offer above it and
/// the empty row (UX pass 2026-12-23 § U1, S38). What a row says is `AgentRowText`'s.
enum AgentListCopy {
    /// The act, wherever a button offers it.
    static let installHooks = "Install hooks"
    /// The link under a list whose states are guessed. It opens Settings.
    static let installHooksLinkHelp = "Opens Settings, where Brioche's hooks make states exact instead of guessed from log files"
    /// The prompt row's button. It writes the file at once.
    static let installHooksPromptHelp = "Writes Brioche's hooks into ~/.claude/settings.json"
    /// The one-time banner's sentence about its button.
    static let hooksBannerNote = "\(installHooks) adds them to ~/.claude/settings.json"
    /// The prompt row's other answer: the offer never comes back on its own.
    static let notNow = "Not now"
    /// The list's only row when nothing runs, in the island and on the dashboard.
    static let empty = "No agent sessions"
}
