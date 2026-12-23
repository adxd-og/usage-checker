import Foundation

/// What ended a session's turn, or what the session still waits for, beside its state (spec
/// 2026-12-23 features 4.5 § F5). The raw value is `reason` in `status.json`.
enum TurnEndReason: String, Codable, Sendable {
    /// The turn stopped on a usage limit.
    case limit
    /// The limit has reset, and Claude Code waits for Enter.
    case limitBack
    /// The turn stopped on another API error.
    case error
    /// The user interrupted the turn.
    case interrupted
    /// The turn ended, and agents it started still run.
    case background
}

/// The words for it: the row's, VoiceOver's and the MCP server's.
enum TurnEndCopy {
    static let limitBack = "Limit is back · press Enter"

    static func stopped(error: String?) -> String {
        "Stopped: \(phrase(error))"
    }

    static func row(
        _ reason: TurnEndReason, error: String?, agents: Int, resetsAt: Date?,
        now: Date, calendar: Calendar, locale: Locale
    ) -> String {
        switch reason {
        case .limit: return limit(resetsAt: resetsAt, now: now, calendar: calendar, locale: locale)
        case .limitBack: return limitBack
        case .error: return stopped(error: error)
        case .interrupted: return "Interrupted"
        case .background:
            return agents == 1 ? "Waiting for 1 background agent" : "Waiting for \(agents) background agents"
        }
    }

    /// The row's words without the dot between them.
    static func spoken(
        _ reason: TurnEndReason, error: String?, agents: Int, resetsAt: Date?,
        now: Date, calendar: Calendar, locale: Locale
    ) -> String {
        row(reason, error: error, agents: agents, resetsAt: resetsAt, now: now, calendar: calendar, locale: locale)
            .replacingOccurrences(of: " · ", with: ", ")
    }

    /// What `get_agents` says after "idle:", "working:" or "needs you:".
    static func mcp(
        _ reason: TurnEndReason, error: String?, resetsAt: Date?,
        now: Date, calendar: Calendar, locale: Locale
    ) -> String {
        switch reason {
        case .limit:
            let words = limit(resetsAt: resetsAt, now: now, calendar: calendar, locale: locale)
            return (words.prefix(1).lowercased() + words.dropFirst()).replacingOccurrences(of: " · ", with: ", ")
        case .limitBack: return "limit is back, press Enter in its terminal"
        case .error: return "stopped (\(phrase(error)))"
        case .interrupted: return "interrupted"
        case .background: return "waiting for background agents"
        }
    }

    private static func limit(resetsAt: Date?, now: Date, calendar: Calendar, locale: Locale) -> String {
        guard let resetsAt,
              let time = ResetCopy.absolute(resetsAt: resetsAt, now: now, calendar: calendar, locale: locale)
        else { return "Rate limited" }
        return resetsAt > now ? "Usage limit · back \(time)" : "Usage limit · back since \(time)"
    }

    /// One phrase for each value Claude Code documents for `StopFailure`'s `error`. `rate_limit` is
    /// the limit and never comes here.
    private static func phrase(_ error: String?) -> String {
        switch error {
        case "authentication_failed": return "sign-in failed"
        case "oauth_org_not_allowed": return "organization not allowed"
        case "account_on_hold": return "account on hold"
        case "billing_error": return "billing problem"
        case "invalid_request": return "invalid request"
        case "model_not_found": return "model not found"
        case "server_error": return "server error"
        case "max_output_tokens": return "output limit reached"
        case "cloud_credential_error": return "cloud sign-in failed"
        default: return "error"
        }
    }
}
