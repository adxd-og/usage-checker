import Foundation

/// The names a provider's log gives a chat, each cleaned where it entered (`SessionTitle.clean`).
/// Kept apart, because the one you gave wins over the one the CLI made up. The chat's first prompt
/// is not here: that is your text, not a name.
struct ChatName: Equatable, Sendable {
    /// Claude Code's `custom-title`.
    var custom: String? = nil
    /// Claude Code's `ai-title`, or Codex's `thread_name`, whose index does not say who chose it.
    var generated: String? = nil
}

/// Which name a live session goes by (spec 2026-12-23 features 4.5 § F4).
enum AgentNameRules {
    /// The first that exists: the name you gave the chat, as its log has it, then what the session's
    /// own hook said (`AgentEvent.sessionTitle`, always a name you gave), then the generated one.
    /// The log comes first because a rename is in it at once, and in a hook with the next prompt.
    /// nil when nobody has named the session, and the row says the project alone.
    static func name(hook: String?, log: ChatName?) -> String? {
        log?.custom ?? hook ?? log?.generated
    }
}
