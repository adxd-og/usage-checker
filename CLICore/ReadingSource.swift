import Foundation

/// Where a rate-limit window's numbers came from (spec 2026-11-02 Claude limits from the
/// status line, § Source tag). The app keeps it on `UsageBucket.source`; `status.json`
/// spells it with the raw value (`StatusSnapshot.Window.source`), so the CLI and the MCP
/// server, which cannot see the app's types, read the same spelling. In CLICore because
/// both sides need it.
enum ReadingSource: String, Codable, Equatable, Sendable {
    /// The provider's own usage fetch; for Claude, the OAuth usage endpoint. A window with
    /// no source at all — every record written before the tag, every other provider's —
    /// reads as this.
    case oauth
    /// Claude Code's status line: the limits `brioche statusline` left for the app
    /// (`StatusLineDrop`), newer than the OAuth reading they replaced.
    case statusLine

    /// What a surface says after a window from here: "from Claude Code" for the status
    /// line; nothing for the provider's own fetch, which every surface already assumes.
    var words: String? {
        switch self {
        case .oauth: return nil
        case .statusLine: return "from Claude Code"
        }
    }
}

/// How long a window that carries its own date passes for current while its provider's own fetch
/// fails: one rule for the app's snapshot (`ServiceSnapshot.isLastKnown`) and for the readers of
/// `status.json` (`StatusSnapshot.Service.isLastKnown`).
enum FedReadingRules {
    /// The widget's bound too (`WidgetMoment.oldAfter`), which its target keeps for itself.
    static let oldAfter: TimeInterval = 3600

    /// For an hour, exactly an hour being old, and only until its reset: the number of a window that
    /// has reset is the window before's. `resetsAt` is nil where the provider names none.
    static func isCurrent(readAt: Date, resetsAt: Date?, now: Date) -> Bool {
        if let resetsAt, resetsAt <= now { return false }
        return now.timeIntervalSince(readAt) < oldAfter
    }
}
