import Foundation

/// Where a stretch of a chat began (spec 2026-10-16 limit analytics § The tab, item 5).
enum StretchOpening: Equatable, Sendable {
    /// The chat's first turn in the window.
    case firstTurn
    /// A compaction of the chat's context.
    case compaction
    /// A cold start: the context written to the cache again after a break longer than the cache
    /// lasts (`TokenUseRules.idleRebuilds`).
    case coldStart
}

/// One stretch of a chat inside a window: from where it began to the next compaction or
/// cold start (spec § The tab, item 5).
struct ChatStretch: Equatable, Sendable {
    let opening: StretchOpening
    /// Its first and last turn, sub-agents' included.
    let firstAt: Date
    let lastAt: Date
    /// Percent points of the window: what the bin rule gave the chat in the stretch's half
    /// hours (spec § The rule).
    let points: Double
    /// API-list dollars of its turns, sub-agents' included.
    let cost: Double
    /// What rebuilding the context cost in it: the fresh input and cache write of its
    /// cold-start turns, at API-list prices. The chat's first main-thread turn builds the
    /// context rather than rebuilding it, so it never counts here; a later cold start
    /// does, one merged into the first stretch included.
    let coldStartCost: Double
    /// The first prompt typed for it, collapsed and cut like a chat's name; nil when none
    /// was.
    let prompt: String?
}

extension LimitShareRules {
    /// A stretch shorter than this, from its beginning to the next one's, merges into the
    /// next, so a 5-minute cache does not cut a task at every pause.
    static let shortestStretch: TimeInterval = 10 * 60
    /// How long before a stretch's first main-thread turn its opening prompt may have been
    /// typed, when the log holds no earlier main-thread turn of the chat to bound it: a
    /// first answer can take many minutes.
    static let promptLead: TimeInterval = 60 * 60

    /// What `turn`'s rebuild cost: its fresh input and its cache write, in dollars.
    nonisolated static func rebuildCost(_ turn: TurnCost) -> Double {
        (turn.tokens.cost?.input ?? 0) + (turn.tokens.cost?.cacheWrite ?? 0)
    }

    /// Every chat of `share`, cut into its stretches in the share's window, oldest first,
    /// by chat id (spec § The tab, item 5).
    ///
    /// A stretch begins at the chat's first turn in the window, at a compaction of its
    /// context, or at a cold start: a main-thread turn that rebuilt the cache after a break
    /// (`TokenUseRules.idleRebuilds`, the rule Insights counts by; a sub-agent's rebuild is not
    /// its chat's). One shorter than `shortestStretch` up
    /// to the next beginning merges into the next one. A turn belongs to the stretch it ran
    /// in, sub-agents' turns included. Its cold-start cost is `rebuildCost` of its cold-start
    /// turns. The chat's first main-thread turn in the log is never one: it builds the context.
    /// The log reaches back to the turn horizon for every window (`turnSpan`), so a chat
    /// resumed cold in a later window is charged its rebuild there too.
    ///
    /// A stretch's points are what the bin rule gave the chat in its half hours (spec § The
    /// rule): a half hour's points for the chat are split between its stretches the way
    /// the rule split the half hour, by the chat's dollars there, then tokens, then evenly;
    /// a half hour the percent reached late, with no turn of the chat, takes the split of
    /// the half hour before it.
    ///
    /// A stretch's name is the first prompt typed for it: for one a compaction began, the
    /// first after the compaction; for any other, the first after the chat's previous
    /// main-thread turn in the log, a sub-agent's turns aside, or, with no such turn, the
    /// first within `promptLead` before the stretch's first main-thread turn. Never one
    /// typed after the stretch's last turn.
    nonisolated static func stretches(of share: LimitShare, log: TurnCostLog) -> [String: [ChatStretch]] {
        // Found in the whole log: the turn before a break can lie before the window.
        let rebuilds = Set(TokenUseRules.idleRebuilds(turns: log.turns, compactions: log.compactions))
        var turnsByChat: [String: [ChatTurn]] = [:]
        var mainTimesByChat: [String: [Date]] = [:]
        for (index, turn) in log.turns.enumerated() {
            if turn.isMainThread { mainTimesByChat[turn.chatID, default: []].append(turn.timestamp) }
            if share.window.containsTurn(at: turn.timestamp) {
                turnsByChat[turn.chatID, default: []].append(
                    ChatTurn(turn: turn, isColdStart: turn.isMainThread && rebuilds.contains(index))
                )
            }
        }
        var out: [String: [ChatStretch]] = [:]
        for chat in share.chats {
            guard let turns = turnsByChat[chat.id], !turns.isEmpty else { continue }
            out[chat.id] = stretches(
                chatID: chat.id,
                turns: turns.sorted { $0.turn.timestamp < $1.turn.timestamp },
                share: share,
                compactions: log.compactions[chat.id] ?? [],
                prompts: log.prompts[chat.id] ?? [],
                mainTimes: (mainTimesByChat[chat.id] ?? []).sorted()
            )
        }
        return out
    }

    /// A turn of a chat in the window, and whether it is a cold start.
    private struct ChatTurn {
        let turn: TurnCost
        let isColdStart: Bool
    }

    /// One chat's stretches from its turns in the share's window, which are in time order.
    private static func stretches(
        chatID: String,
        turns: [ChatTurn],
        share: LimitShare,
        compactions: [Date],
        prompts: [ChatPrompt],
        mainTimes: [Date]
    ) -> [ChatStretch] {
        let window = share.window
        let firstAt = turns[0].turn.timestamp
        var candidates: [(at: Date, opening: StretchOpening)] = compactions
            .filter { $0 > firstAt && $0 < window.end }
            .map { (at: $0, opening: StretchOpening.compaction) }
        candidates += turns
            .filter { $0.isColdStart && $0.turn.timestamp > firstAt }
            .map { (at: $0.turn.timestamp, opening: StretchOpening.coldStart) }
        candidates.sort { $0.at < $1.at }

        // A stretch shorter than `shortestStretch` merges into the next one: the next
        // one's beginning is dropped.
        var starts: [(at: Date, opening: StretchOpening)] = [(at: firstAt, opening: .firstTurn)]
        for candidate in candidates
        where candidate.at.timeIntervalSince(starts[starts.count - 1].at) >= shortestStretch {
            starts.append(candidate)
        }

        // A turn belongs to the stretch it ran in: from that stretch's beginning up to, not
        // including, the next one's. Its cold-start cost goes with it.
        var groups = [[TurnCost]](repeating: [], count: starts.count)
        var coldStartCosts = [Double](repeating: 0, count: starts.count)
        var current = 0
        for chatTurn in turns {
            let turn = chatTurn.turn
            while current + 1 < starts.count, turn.timestamp >= starts[current + 1].at { current += 1 }
            groups[current].append(turn)
            if chatTurn.isColdStart { coldStartCosts[current] += rebuildCost(turn) }
        }

        // The bin rule's points for this chat, half hour by half hour.
        var points = [Double](repeating: 0, count: starts.count)
        let binCount = share.bins.count
        if binCount > 0 {
            var use = [[Int: StretchUse]](repeating: [:], count: binCount)
            for (index, group) in groups.enumerated() {
                for turn in group {
                    use[binIndex(of: turn.timestamp, in: window, binCount: binCount)][index, default: StretchUse()]
                        .add(turn)
                }
            }
            for (bin, binShare) in share.bins.enumerated() {
                guard let given = binShare.chats[chatID], given > 0 else { continue }
                let source = !use[bin].isEmpty ? use[bin] : (bin > 0 ? use[bin - 1] : [:])
                for (index, part) in split(given, among: source) { points[index] += part }
            }
        }

        var out: [ChatStretch] = []
        for (index, (start, group)) in zip(starts, groups).enumerated() where !group.isEmpty {
            let lastAt = group[group.count - 1].timestamp
            let firstMain = group.first(where: \.isMainThread)?.timestamp ?? group[0].timestamp
            let opener: ChatPrompt?
            switch start.opening {
            case .compaction:
                opener = prompts.first { $0.at >= start.at && $0.at <= lastAt }
            case .firstTurn, .coldStart:
                if let previous = mainTimes.last(where: { $0 < firstMain }) {
                    opener = prompts.first { $0.at > previous && $0.at <= lastAt }
                } else {
                    let earliest = firstMain.addingTimeInterval(-promptLead)
                    opener = prompts.first { $0.at >= earliest && $0.at <= lastAt }
                }
            }
            out.append(ChatStretch(
                opening: start.opening,
                firstAt: group[0].timestamp,
                lastAt: lastAt,
                points: points[index],
                cost: group.reduce(0) { $0 + $1.cost },
                coldStartCost: coldStartCosts[index],
                prompt: opener?.text
            ))
        }
        return out
    }

    /// What one stretch of a chat spent in one half hour.
    private struct StretchUse {
        var cost = 0.0
        var tokens = 0

        mutating func add(_ turn: TurnCost) {
            cost += turn.cost
            tokens = TokenBreakdown.saturating(tokens, turn.tokens.total)
        }
    }

    /// `points` split between stretches the way the bin rule splits a half hour between
    /// chats: by dollars; by tokens when it has no dollars; evenly when it has neither.
    private static func split(_ points: Double, among use: [Int: StretchUse]) -> [Int: Double] {
        guard !use.isEmpty else { return [:] }
        let dollars = use.values.reduce(0) { $0 + $1.cost }
        if dollars > 0 { return use.mapValues { points * $0.cost / dollars } }
        // As a `Double`: a sum stopped at `Int.max` would hand out more than `points`.
        let tokens = use.values.reduce(0.0) { $0 + Double($1.tokens) }
        if tokens > 0 { return use.mapValues { points * Double($0.tokens) / tokens } }
        return use.mapValues { _ in points / Double(use.count) }
    }
}
