import Foundation

/// Where a provider's tokens went, read from its cost log's turns (spec 2026-12-23 features
/// 4.5 § F3). Insights shows the figures; the Limits tab's cold start is the same rebuild.
/// Nothing here is called waste: a rebuild after lunch is the price of a break.
enum TokenUseRules {
    /// How long a prompt cache lasts after the last turn that wrote or read it: Anthropic's
    /// default lifetime and its longer one. The log says which with the counter a write is in.
    static let shortCacheLifetime: TimeInterval = 5 * 60
    static let longCacheLifetime: TimeInterval = 60 * 60
    /// A rebuild writes at least this many tokens, and at least half the prompt before it.
    static let smallestRebuild = 10_000

    /// The turns that wrote their context to the cache again because it had expired over a
    /// break, as offsets into `turns`, oldest first.
    ///
    /// Each thread, a chat or one sub-agent of it, is read by itself, every turn against the
    /// one before it. A rebuild came after a gap longer than the cache lasts, on the same
    /// model, with a prompt that did not shrink, and wrote `smallestRebuild` tokens and half
    /// the previous prompt. A thread's first turn here has none before it, so a chat that
    /// began before the log does is not charged for it. A model switch rebuilds too, but no
    /// break caused it. `compactions` are the chats' own, by chat id: a compacted context is a
    /// new one, however large.
    static func idleRebuilds(turns: [TurnCost], compactions: [String: [Date]] = [:]) -> [Int] {
        var threads: [ThreadKey: LastTurn] = [:]
        var rebuilds: [Int] = []
        let oldestFirst = turns.indices.sorted {
            turns[$0].timestamp == turns[$1].timestamp ? $0 < $1 : turns[$0].timestamp < turns[$1].timestamp
        }
        for index in oldestFirst {
            let turn = turns[index]
            let prompt = promptTokens(turn.tokens)
            guard prompt > 0 else { continue }
            let key = ThreadKey(chatID: turn.chatID, isMainThread: turn.isMainThread, agentID: turn.agentID)
            let last = threads[key]
            if let last, isRebuild(turn, prompt: prompt, after: last),
               !(turn.isMainThread && wasCompacted(compactions[turn.chatID], after: last.at, upTo: turn.timestamp)) {
                rebuilds.append(index)
            }
            threads[key] = LastTurn(
                at: turn.timestamp, model: turn.model, prompt: prompt,
                cacheLifetime: cacheLifetime(turn.tokens) ?? last?.cacheLifetime
            )
        }
        return rebuilds
    }

    /// How long what `tokens` wrote to the cache lasts; nil when they wrote nothing. A turn can
    /// write both ways: the 1-hour part comes first in the prompt, so the 5-minute part is the
    /// chat's tail, and the cache is as good as gone with it.
    static func cacheLifetime(_ tokens: TokenBreakdown) -> TimeInterval? {
        if tokens.cacheWrite5m > 0 { return shortCacheLifetime }
        return tokens.cacheWrite1h > 0 ? longCacheLifetime : nil
    }

    /// Everything the model read for a turn: fresh input, cache read and cache write.
    private static func promptTokens(_ tokens: TokenBreakdown) -> Int {
        [tokens.cacheRead, tokens.cacheWrite].reduce(tokens.input, TokenBreakdown.saturating)
    }

    /// One conversation with a model: a chat's own, or one of its sub-agents'.
    private struct ThreadKey: Hashable {
        let chatID: String
        let isMainThread: Bool
        let agentID: String?
    }

    /// What the next turn of a thread is compared with.
    private struct LastTurn {
        let at: Date
        let model: String
        let prompt: Int
        /// Of the thread's last write; nil while the log holds none.
        let cacheLifetime: TimeInterval?
    }

    /// The numbers' half of the rule. With no write in the log to say how long the cache
    /// lasts, it is given the longer lifetime: a break is then never assumed.
    private static func isRebuild(_ turn: TurnCost, prompt: Int, after last: LastTurn) -> Bool {
        let written = turn.tokens.cacheWrite
        return turn.timestamp.timeIntervalSince(last.at) > (last.cacheLifetime ?? longCacheLifetime)
            && turn.model == last.model
            && prompt >= last.prompt
            && written >= smallestRebuild
            && written >= last.prompt - last.prompt / 2
    }

    private static func wasCompacted(_ times: [Date]?, after start: Date, upTo end: Date) -> Bool {
        times?.contains { $0 > start && $0 <= end } ?? false
    }
}
