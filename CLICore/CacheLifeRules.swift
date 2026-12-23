import Foundation

/// Where a session's prompt cache stands, for the colour of its status-line segment.
enum CacheLifeState: Equatable, Sendable {
    /// Plenty left. Dim, like the percentages beside it.
    case warm
    /// The moment to send one more message before the next turn pays a cache write.
    case closing
    /// Past its TTL, or Claude Code says the last response cached nothing: the next
    /// turn writes the cache again.
    case expired
}

/// `cache 47m` and the state that colours it. The text never carries escape codes;
/// the line adds them when it prints colour.
struct CacheLifeSegment: Equatable, Sendable {
    let text: String
    let state: CacheLifeState
}

/// How long the session's prompt cache stays warm, in the status line's words.
///
/// Anthropic's prompt cache goes cold 5 minutes (default TTL) or 1 hour (extended TTL)
/// after the last request that wrote or read it, and the turn after that pays a full
/// cache write. Claude Code works out the moment from the API's cache counters and
/// pipes it in as `prompt_cache.expires_at`; this rule only turns it into words and a
/// state. CLICore, so Foundation only: the app and the `omelette` CLI both compile it.
enum CacheLifeRules {
    /// An expired cache. Not a negative countdown: the fact worth a glance is that the
    /// next turn pays a write, not how long ago the cache went.
    static let coldText = "cache cold"

    /// The extended TTL as Claude Code spells it in `prompt_cache.ttl`.
    static let extendedTTL = "1h"

    /// On a 1-hour cache the last five minutes are closing; on a 5-minute cache, or one
    /// whose TTL we do not recognise, the last minute is.
    static let extendedClosingWindow: TimeInterval = 5 * 60
    static let defaultClosingWindow: TimeInterval = 60

    /// nil when there is nothing to count: no `prompt_cache` yet (no response, or
    /// Claude Code before 2.1.251), or a session in which caching was never observed —
    /// a "cold" there would blame a cache nobody saw.
    nonisolated static func segment(cache: StatusLineInput.PromptCache?, now: Date) -> CacheLifeSegment? {
        guard let cache, cache.cachingObserved else { return nil }
        guard cache.warm, let expiresAt = cache.expiresAt, expiresAt > now else {
            return CacheLifeSegment(text: coldText, state: .expired)
        }
        let remaining = expiresAt.timeIntervalSince(now)
        let closingWindow = cache.ttl == extendedTTL ? extendedClosingWindow : defaultClosingWindow
        return CacheLifeSegment(
            text: "cache " + DurationCopy.single(remaining),
            state: remaining < closingWindow ? .closing : .warm
        )
    }

    /// Dim throughout, like the rest of the line: plain dim while warm, the context
    /// bar's dim yellow while closing, its dim red once cold.
    nonisolated static func colour(for state: CacheLifeState) -> String {
        switch state {
        case .warm: StatusLineText.ANSI.percent
        case .closing: StatusLineText.ANSI.filling
        case .expired: StatusLineText.ANSI.tight
        }
    }
}
