import Foundation

/// The Command line section's words, kept apart from the view that shows them — the
/// view reads `~/.claude` and a test cannot.
enum CommandLineSettingsText {
    /// `$HOME` rather than the expanded path: this line goes into a dotfile that is
    /// often shared between machines, and the quotes are what carry it past the space
    /// in "Application Support".
    static let pathExportLine = #"export PATH="$HOME/Library/Application Support/UsageTracker/bin:$PATH""#

    static let pathCaption = "Add that line to ~/.zshrc and open a new terminal; `brioche status` then works from anywhere, and `omelette` still answers for anything set up before the rename. Without it, call the tool by the full path above. Brioche keeps the links pointing at itself, so moving or updating the app changes nothing."

    static let statusLineCaption = #"Puts Brioche's numbers in Claude Code's status bar, after the model and how full its context is: the session window, when it resets, today's cost, and a flag when an agent is waiting for you. Restart Claude Code, or start a new chat, to see it. Or add it yourself: a `statusLine` entry in ~/.claude/settings.json whose command is the path above followed by `statusline`, with "refreshInterval": 60 so the countdown keeps ticking while the chat is idle."#

    static let statusLinePreviewTitle = "What will be written"

    static let mcpCaption = "Lets Claude Code and Codex ask Brioche what your limits are before they start something expensive. Three read-only tools over stdio: `get_usage` (every provider's windows, resets and costs), `get_agents` (which agents are working or waiting for you) and `get_sessions` (your recent chats with their tokens and cost). The tools write nothing, and Brioche itself sends none of it off your Mac; the agent that asks gets the answer, each agent's project, chat name and activity line included, and passes it on to its own model. Or add it yourself: `claude mcp add brioche -- <path> mcp` (the path is shown above), or an `[mcp_servers.brioche]` table in ~/.codex/config.toml."

    static let mcpClaudeCaption = "Adds `brioche` to `mcpServers` in ~/.claude.json — the file Claude Code keeps its own state in, so Brioche rewrites it with sorted keys and keeps the original as .claude.json.omelette-backup. An entry from before the rename, named `omelette`, keeps working; Disable, then Enable moves it. Restart Claude Code to pick it up."

    static let mcpCodexCaption = "Adds an `[mcp_servers.brioche]` table at the end of ~/.codex/config.toml. Other tables are left exactly as they are. An `[mcp_servers.omelette]` table from before the rename keeps working; Disable, then Enable moves it. Restart Codex to pick it up."

    /// The buttons on an installer row, decided here rather than in the view so the
    /// one state that matters can be tested: an entry that is ours but is not what
    /// this build writes — an older home, or a missing `refreshInterval` — keeps the
    /// write action, worded as an update, with Disable beside it. `nil` means there
    /// is nothing to write. `offersUpdate`: the entry is current, and there is more to write
    /// (`ClaudeHookOffer`).
    static func installButtonTitle(_ status: HookInstallStatus, offersUpdate: Bool = false) -> String? {
        switch status {
        case .notInstalled, .conflict: return "Enable"
        case .outdated: return "Update"
        case .installed: return offersUpdate ? "Update" : nil
        }
    }

    /// A conflict shows the button greyed rather than hiding it: the row has to say
    /// that writing is the thing that is unavailable.
    static func installButtonIsEnabled(_ status: HookInstallStatus) -> Bool {
        if case .conflict = status { return false }
        return true
    }

    static func showsDisableButton(_ status: HookInstallStatus) -> Bool {
        switch status {
        case .installed, .outdated: return true
        case .notInstalled, .conflict: return false
        }
    }

    static let disableButtonTitle = "Disable"

    /// A status line someone else owns. Shown with their command so the user can decide
    /// what to do about it — Brioche never overwrites it.
    static func conflictCaption(_ command: String) -> String {
        "`settings.json` already has a status line of its own:\n\(command)"
    }
}
