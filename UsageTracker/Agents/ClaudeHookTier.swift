import Foundation

/// Which of Claude Code's events Brioche asks for (spec 2026-12-23 features 4.5 § F5). Before 2.1.101
/// an event name Claude Code did not know made it ignore the whole settings file, and it warns at
/// every start since, so nobody gets a set their version does not know.
enum ClaudeHookTier: Int, Comparable, CaseIterable, Sendable {
    /// 4.4.0's eight events: for any version, and for one nobody could read.
    case base
    /// And the failed turn with the three notices about a usage limit.
    case errors
    /// And the interrupt.
    case full

    static func < (a: ClaudeHookTier, b: ClaudeHookTier) -> Bool { a.rawValue < b.rawValue }
}

/// Our entries in `~/.claude/settings.json`, from one read. `tier` is nil unless they are exactly
/// one set.
struct ClaudeHooksInstall: Equatable, Sendable {
    let status: HookInstallStatus
    let tier: ClaudeHookTier?
}
