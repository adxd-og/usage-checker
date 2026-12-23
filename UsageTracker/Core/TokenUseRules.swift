import Foundation

/// Where a provider's tokens went, read from its cost log's turns (spec 2026-12-23 features
/// 4.5 § F3). Insights shows the figures; the Limits tab's cold start is the same rebuild.
/// Nothing here is called waste: a rebuild after lunch is the price of a break.
enum TokenUseRules {
    /// How long a prompt cache lasts after the last turn that wrote or read it: Anthropic's
    /// default lifetime and its longer one. Claude's log says which with the counter a write is
    /// in. Codex's reader files a write under the five-minute counter for its price, so a Codex
    /// log that carried writes would be read with five minutes, which nobody has measured.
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

/// Where a provider's last 30 days of API-list dollars went. The three parts overlap: a
/// sub-agent's rebuild is in two of them. They are no split of the total.
struct TokenUse: Equatable, Sendable {
    /// More than zero: `TokenUseRules.use(of:now:calendar:)` answers nil for less.
    let total: Double
    /// Dollars of the turns that are not a chat's own.
    let subAgents: Double
    /// nil when no turn of the log wrote to the cache, as in Codex's today: the log cannot say.
    let rebuilds: CacheRebuilds?
    /// Dollars spent reading context past `TokenUseRules.largeContext` from the cache, by the
    /// chats' own turns and by their sub-agents'.
    let largeContext: Double

    /// Percent of `total`.
    var subAgentShare: Double { share(subAgents) }
    var rebuildShare: Double? { rebuilds.map { share($0.cost) } }
    var largeContextShare: Double { share(largeContext) }

    private func share(_ part: Double) -> Double { part / total * 100 }
}

/// Turns that rebuilt the cache after a break, and what writing it again cost.
struct CacheRebuilds: Equatable, Sendable {
    let cost: Double
    let count: Int
}

extension TokenUseRules {
    /// Context past this many tokens is large: the owner's line (spec § F3).
    static let largeContext = 200_000

    /// Dollars spent reading the part of a context past `limit` tokens from the cache, in every
    /// turn: a sub-agent's large context costs what a chat's does. The first `limit` tokens are
    /// read again in a small chat too.
    static func readsAbove(tokens limit: Int, turns: [TurnCost]) -> Double {
        turns.reduce(0) { sum, turn in
            let read = turn.tokens.cacheRead
            guard read > limit, let dollars = turn.tokens.cost?.cacheRead else { return sum }
            return sum + dollars * Double(read - limit) / Double(read)
        }
    }

    /// Where the last 30 days went: thirty calendar days up to `now`, today included, as
    /// "Daily average, 30 days" beside it counts them. nil when they cost nothing, or no number.
    /// `log` should reach back further: a break that began before the 30 days is told by the
    /// turn before it.
    static func use(of log: TurnCostLog, now: Date, calendar: Calendar = .current) -> TokenUse? {
        let start = ActivityCardRule.cutoffs(now: now, calendar: calendar).thirty
        func isInside(_ turn: TurnCost) -> Bool { turn.timestamp >= start && turn.timestamp <= now }
        let turns = log.turns.filter(isInside)
        let total = turns.reduce(0) { $0 + $1.cost }
        guard total > 0, total.isFinite else { return nil }

        var rebuilds: CacheRebuilds?
        if log.turns.contains(where: { $0.tokens.cacheWrite > 0 }) {
            let rebuilt = idleRebuilds(turns: log.turns, compactions: log.compactions)
                .map { log.turns[$0] }
                .filter(isInside)
            rebuilds = CacheRebuilds(
                cost: rebuilt.reduce(0) { $0 + LimitShareRules.rebuildCost($1) }, count: rebuilt.count
            )
        }
        return TokenUse(
            total: total,
            subAgents: turns.reduce(0) { $1.isMainThread ? $0 : $0 + $1.cost },
            rebuilds: rebuilds,
            largeContext: readsAbove(tokens: largeContext, turns: turns)
        )
    }
}

extension CostLogAggregating {
    /// Where the 30 days up to `now` went, from the turns this log has already read, on its own
    /// actor: a month of a heavy account is over 100,000 turns. nil for a log that gives no
    /// turns (Grok's and Mistral's today) and for 30 days that cost nothing.
    func tokenUse(now: Date, calendar: Calendar = .current) async -> TokenUse? {
        let log = await turnCosts(from: now.addingTimeInterval(-LimitShareRules.turnHorizon), to: now)
        return TokenUseRules.use(of: log, now: now, calendar: calendar)
    }
}
