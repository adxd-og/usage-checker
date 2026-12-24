import Foundation

struct CLITurn: Sendable, Codable {
    /// The API message id (`msg_…`). Stable across the 3–4 duplicate log lines Claude
    /// Code writes for one response, so it's the dedup key.
    let id: String
    let timestamp: Date
    let model: String
    /// The turn's tokens split by kind, already priced: every turn this aggregator
    /// parses carries a per-category dollar split.
    let tokens: TokenBreakdown
    let projectSlug: String
    /// The chat this turn belongs to: Claude Code's `sessionId`, the same value on the
    /// main transcript and on every sub-agent transcript that chat spawned. `""` for a
    /// log line old enough not to carry one — such a turn still counts towards the day
    /// and window figures, it just belongs to no chat.
    var sessionID: String = ""
    /// `agentId` when the record is a sub-agent's, nil on the main thread.
    var agentID: String? = nil
    /// `attributionAgent`: the agent's type (`general-purpose`, `executor`, `planner`, …).
    var agentKind: String? = nil
    /// `effort` as the record carries it (`high`, `xhigh`, …).
    var effort: String? = nil
    /// True when `tokens.cost` only stands in for a better figure (`ModelPricing.lookup`): a
    /// guess, for a model neither models.dev nor the offline table named when the turn was
    /// read, or a provisional table's rate. Such a turn is priced again when the live table
    /// moves; every other turn keeps its dollars.
    var pricedByFallback: Bool = false

    // The five counters the rest of the app still reads by name.
    var inputTokens: Int { tokens.input }
    var outputTokens: Int { tokens.output }
    var cacheReadTokens: Int { tokens.cacheRead }
    var cacheCreate5mTokens: Int { tokens.cacheWrite5m }
    var cacheCreate1hTokens: Int { tokens.cacheWrite1h }

    var totalTokens: Int { tokens.total }

    /// The dollars priced with the turn, which is what the per-category split shows.
    ///
    /// Recomputing here instead — as this used to — made the headline and the split
    /// disagree the moment a rate moved under a turn already ingested: the split was
    /// priced once at parse time, the headline on every read. The stored figure keeps
    /// the two describing the same turn the same way. The table is still the answer for
    /// a turn that carries no split at all.
    var cost: Double {
        if let stored = tokens.cost { return stored.total }
        let p = ModelPricing.price(for: model)
        return (Double(inputTokens) * p.inputPerM
              + Double(outputTokens) * p.outputPerM
              + Double(cacheReadTokens) * p.cacheReadPerM
              + Double(cacheCreate5mTokens) * p.cacheCreate5mPerM
              + Double(cacheCreate1hTokens) * p.cacheCreate1hPerM) / 1_000_000.0
    }
}

extension CLITurn {
    private enum CodingKeys: String, CodingKey {
        case id, timestamp, model, tokens, projectSlug
        case sessionID, agentID, agentKind, effort
        case pricedByFallback
    }

    /// Hand-written so the optional fields default rather than throw when they are
    /// absent. The cache version bump discards every snapshot written before the chat
    /// fields anyway; this is so a snapshot that reaches the decoder some other way
    /// reports "an older shape" by producing a turn without a chat, not "unreadable".
    /// `pricedByFallback` arrived without a bump (see `isGuessWithoutMark`).
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let model = try c.decode(String.self, forKey: .model)
        self.init(
            id: try c.decode(String.self, forKey: .id),
            timestamp: try c.decode(Date.self, forKey: .timestamp),
            model: model,
            tokens: try c.decode(TokenBreakdown.self, forKey: .tokens),
            projectSlug: try c.decode(String.self, forKey: .projectSlug),
            sessionID: try c.decodeIfPresent(String.self, forKey: .sessionID) ?? "",
            agentID: try c.decodeIfPresent(String.self, forKey: .agentID),
            agentKind: try c.decodeIfPresent(String.self, forKey: .agentKind),
            effort: try c.decodeIfPresent(String.self, forKey: .effort),
            pricedByFallback: try c.decodeIfPresent(Bool.self, forKey: .pricedByFallback)
                ?? Self.isGuessWithoutMark(model: model)
        )
    }

    /// What a turn saved before the mark existed most likely was: a guess when the
    /// offline table has no row for its model. Such a turn was priced either live or by
    /// its family; treating it as a guess only means the table live now prices it once.
    /// Cache v7 is kept as it is — a version bump would reject the v6 days it carries.
    static func isGuessWithoutMark(model: String) -> Bool {
        ModelPricing.table[ModelPricing.normalize(model)] == nil
    }

    /// The same turn, its tokens priced by the table that is live now and marked by
    /// whether that price was a guess again.
    func repricedNow() -> CLITurn {
        let lookup = ModelPricing.lookup(for: model)
        var bare = tokens
        bare.cost = nil
        return CLITurn(
            id: id,
            timestamp: timestamp,
            model: model,
            tokens: bare.priced(with: lookup.price),
            projectSlug: projectSlug,
            sessionID: sessionID,
            agentID: agentID,
            agentKind: agentKind,
            effort: effort,
            pricedByFallback: lookup.isFallback
        )
    }
}

/// What one transcript line says. Claude Code's log is not only turns — the chat's name,
/// the user's prompts and the chat's compactions live in it too — and one JSON parse per
/// line has to answer for all of them.
enum ParsedRecord {
    case turn(CLITurn)
    /// `{"type":"ai-title","aiTitle":…,"sessionId":…}`. A chat carries many; the last wins.
    case title(sessionID: String, title: String)
    /// `{"type":"custom-title","customTitle":…,"sessionId":…}`: what you called the chat. It wins
    /// over an `ai-title` wherever it stands, since a generated one can come after it.
    case customTitle(sessionID: String, title: String)
    /// A human prompt of a chat, already collapsed and cut, and when it was typed (nil for
    /// a line whose time does not read). The first one names a chat with no title.
    case prompt(sessionID: String, text: String, at: Date?)
    /// `{"type":"system","subtype":"compact_boundary",…}` on the chat's own thread: its
    /// context was compacted here.
    case compaction(sessionID: String, at: Date)
}

/// One `String` instance per distinct value in a transcript.
///
/// A session id is 36 bytes — past the 15 Swift keeps inline — so without this every
/// turn held in `recentTurns` pins its own copy of an id it shares with thousands of
/// others: several megabytes across a month of turns for a handful of distinct chats.
struct StringPool {
    private var pool: [String: String] = [:]
    /// A transcript holds a handful of distinct ids; the cap only guards a corrupt file.
    private let limit = 512

    mutating func intern(_ s: String) -> String {
        if let hit = pool[s] { return hit }
        if pool.count < limit { pool[s] = s }
        return s
    }
}

/// The chat's name, as the two records that can carry one leave it.
enum SessionTitle {
    /// Eighty characters, ellipsis included: about what a row of the session list has
    /// room for, and a prompt is often a whole pasted paragraph.
    static let limit = 80

    /// Every name a CLI gives a chat comes through here where it enters: Claude Code's titles, in
    /// the log and in a hook, Codex's `thread_name`, vibe's title. What does not show goes
    /// (`TerminalString`), whitespace and what draws a blank is one space (`words`), and a name past
    /// `limit` is cut and marked. nil when nothing is left to see, a joiner or a mark that draws
    /// nothing included (`AgentToolSummary.drawsNothing`). A name cleaned before comes back as it is
    /// (spec 2026-12-23 features 4.5 § F4).
    static func clean(_ raw: String?, limit: Int = SessionTitle.limit) -> String? {
        // `TerminalString.clean` writes "?" for a string that shows nothing; here that is no name.
        guard let raw, TerminalString.name(raw) != nil else { return nil }
        let words = words(raw)
        guard words.unicodeScalars.contains(where: { $0 != " " && !AgentToolSummary.drawsNothing($0) }) else { return nil }
        return TerminalString.name(words, maxCharacters: limit, maxScalars: limit * 4)
    }

    /// The whole text `clean` cuts a name from: what does not show goes first, then every run of
    /// whitespace, and of what draws a blank (`AgentToolSummary.drawsABlank`), is one space. A Codex
    /// name is compared with the first prompt in this form, both of them
    /// (`CodexUsageAggregator.opensThePrompt`). Cleaning again what shows something changes nothing.
    static func words(_ raw: String) -> String {
        let spaced = TerminalString.clean(raw).unicodeScalars.map { AgentToolSummary.drawsABlank($0) ? " " : $0 }
        return String(String.UnicodeScalarView(spaced))
            .split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    }

    /// The first human prompt as a name. `message.content` is a plain string in every
    /// transcript on this Mac and `[{"type":"text","text":…}]` in the shape the logs
    /// also allow; anything else has no text to show.
    static func firstPrompt(from content: Any?) -> String? {
        if let text = content as? String { return collapse(text) }
        if let parts = content as? [[String: Any]] {
            let text = parts
                .filter { ($0["type"] as? String) == "text" }
                .compactMap { $0["text"] as? String }
                .joined(separator: " ")
            return collapse(text)
        }
        return nil
    }

    /// Every run of whitespace — the newlines a pasted prompt is full of included —
    /// becomes one space, and the result is cut to `limit` characters with an ellipsis
    /// as the last one. nil when there is nothing but whitespace left.
    static func collapse(_ raw: String) -> String? {
        let words = raw.split(whereSeparator: { $0.isWhitespace })
        guard !words.isEmpty else { return nil }
        let collapsed = words.joined(separator: " ")
        guard collapsed.count > limit else { return collapsed }
        var cut = String(collapsed.prefix(limit - 1))
        while cut.last?.isWhitespace == true { cut.removeLast() }
        return cut + "…"
    }
}

struct CLIDailySummary: Sendable, Identifiable {
    let day: Date
    let totalCost: Double
    let totalTokens: Int
    /// The same tokens split by kind. `totalTokens == tokens.total` for Claude and
    /// Codex; for Grok the headline stays the CLI's own figure, which can disagree
    /// with the parts (see `GrokUsageAggregator`).
    let tokens: TokenBreakdown
    let turns: Int
    let byFamily: [String: Double] // opus / sonnet / haiku → $

    var id: Date { day }
}

struct ProjectSummary: Sendable, Identifiable {
    let slug: String
    let displayName: String
    let totalCost: Double
    let totalTokens: Int
    let turns: Int
    let lastActivity: Date
    var id: String { slug }
}

struct CLIBreakdown: Sendable {
    let todayCost: Double
    let todayTokens: Int
    /// Today's tokens split by kind, with per-category dollars when the provider
    /// prices per category.
    let todayTokenBreakdown: TokenBreakdown
    let todayTurns: Int
    let weekCost: Double
    let monthCost: Double
    let byModelToday: [(model: String, cost: Double, tokens: Int, breakdown: TokenBreakdown)]
    let daily: [CLIDailySummary]
    let projectsWeek: [ProjectSummary]
    let projectsMonth: [ProjectSummary]
    let updatedAt: Date
}

/// What ran inside one rate-limit window — the answer to "why is my session at 90%?".
///
/// Cost is a proxy, not a decomposition: the JSONL knows dollars, the rate limit counts
/// in units Anthropic doesn't publish. So this ranks what you were *doing* while the
/// window filled, which is the actionable half of the question.
struct WindowUsage: Sendable {
    let start: Date
    let end: Date
    let cost: Double
    let tokens: Int
    /// The window's tokens split by kind. The headline `tokens` above is untouched —
    /// every existing caller reads it, and for Grok it can disagree with the parts.
    let breakdown: TokenBreakdown
    let turns: Int
    /// Ranked by cost, descending.
    let projects: [ProjectSummary]
    let models: [(model: String, cost: Double, tokens: Int, breakdown: TokenBreakdown)]

    var isEmpty: Bool { turns == 0 }
}

/// A local per-turn cost log the dashboard can chart. Cost is a local-log question,
/// not an API one — a provider is costable exactly when its CLI writes token/dollar
/// figures to disk. Claude Code and the Grok CLI both do, and speak the same shapes
/// here so every cost view works for either without knowing which is selected.
protocol CostLogAggregating: Actor {
    /// Incrementally ingest whatever the CLI has written since the last call.
    func refresh() async
    func breakdown() async -> CLIBreakdown
    func usage(from start: Date, to end: Date) async -> WindowUsage
    /// Every chat with at least one turn in `[start, end]`, clipped to the range at
    /// day granularity. Default: none, until an aggregator keeps session aggregates.
    func sessions(from start: Date, to end: Date) async -> [SessionSummary]
    /// Every turn in `[start, end]` that belongs to a chat, as a value record, oldest
    /// first, with the names of those chats (spec 2026-10-16 § Design, Turns). Reads what
    /// `refresh()` has already ingested. Default: an empty log, for a provider whose log
    /// names no chat (Grok). A conformer must spell it `async`. Otherwise it only
    /// overloads the default, and a call through the existential answers the default.
    func turnCosts(from start: Date, to end: Date) async -> TurnCostLog
}

extension CostLogAggregating {
    func sessions(from start: Date, to end: Date) async -> [SessionSummary] { [] }
    func turnCosts(from start: Date, to end: Date) async -> TurnCostLog { .empty }
}

actor JSONLAggregator: CostLogAggregating {
    static let shared = JSONLAggregator()

    struct DayAgg {
        var cost = 0.0
        var tokens = 0
        var breakdown = TokenBreakdown.zero
        var turns = 0
        var byFamily: [String: Double] = [:]
    }

    /// What one transcript looked like the last time we read it. `offset` stops just
    /// past the last complete line: a partial tail is deliberately left unconsumed so
    /// the next poll re-reads it whole rather than dropping the turn it belongs to.
    /// `size` and `mtime` are the skip key — a file that still looks exactly like this
    /// holds nothing we haven't already counted, so it is never opened again.
    private struct FileMark: Codable, Equatable {
        var offset: UInt64
        var size: UInt64
        /// Always whole seconds (`markTime`), so it survives the cache's ISO-8601 round
        /// trip byte-identical. Without that, every mark restored from disk would
        /// mismatch the file's nanosecond-precision mtime and the cache would buy
        /// nothing at all. The blind spot — an in-place edit that lands in the same
        /// second and leaves the length untouched — cannot happen to an append-only log.
        var mtime: Date
    }

    /// A day of spend that has already been folded out of `recentTurns`, in a shape
    /// `oldDays` can be rebuilt from.
    struct DayEntry: Codable {
        let day: Date
        let cost: Double
        let tokens: Int
        let breakdown: TokenBreakdown
        let turns: Int
        let byFamily: [String: Double]
    }

    /// One chat's sums, and nothing finer: per session, per agent, per day.
    ///
    /// A month of this Mac's transcripts is a few hundred of these and a few hundred
    /// kilobytes. Keeping the turns instead — which is what `recentTurns` costs — would
    /// pin tens of megabytes to draw a list of ten rows.
    ///
    /// There is deliberately no session-level total: every figure `sessions(from:to:)`
    /// reports is summed from `days`, so a revised turn has one place to be fixed and a
    /// clipped range can never disagree with an unclipped one.
    ///
    /// The days are two tiers, told apart by where a turn is and never by its date
    /// (issue #13). `recentDays` sums the chat's turns that are in `recentTurns`;
    /// `foldedDays` sums every turn that has left it or was already older than the
    /// window when read. A turn is in exactly one tier, so re-binning into another zone
    /// — the recent tier rebuilt from the turns, the folded tier re-keyed by
    /// `DayRekey.midpoint` — can neither count a turn twice nor lose one.
    ///
    /// Internal, not private, and its parts `Equatable`, so its day rules are tested on
    /// a value built the way a transcript builds it — as Codex's `summary` is on its own.
    struct SessionAgg: Codable {
        var projectSlug: String
        var firstAt: Date
        var lastAt: Date
        /// The folded tier, and the only days the cache keeps: stored sums, saved under
        /// `days`, the key every version before 8 wrote all of a chat's days under.
        /// Ascending in practice — a transcript's turns arrive in near-chronological
        /// runs — but only `sessions(from:to:)` promises the order it hands out.
        var foldedDays: [DayTotals]
        /// The recent tier: this chat's turns in `recentTurns`, per local day. Never
        /// saved; `rebuildingRecentDays(from:dayStart:)` makes it again from the turns
        /// on a cache load, on a re-bin and after a fold.
        var recentDays: [DayTotals] = []
        /// Keyed by `agentId`.
        var agents: [String: AgentTotals]
        /// Keyed by `SessionModelSummary.key(model:effort:)`. Both the main thread's
        /// turns and its sub-agents' land here: the row answers what the chat spent on
        /// a model, not which thread spent it. A default so the property needs no line
        /// in `init(projectSlug:at:)`; the cache always writes it (version 5).
        var byModel: [String: ModelTotals] = [:]

        /// `recentDays` is left out: it is rebuilt from `recentTurns`, never read back.
        private enum CodingKeys: String, CodingKey {
            case projectSlug, firstAt, lastAt
            case foldedDays = "days"
            case agents, byModel
        }

        struct DayTotals: Codable, Equatable {
            let day: Date
            var turns: Int
            var tokens: TokenBreakdown
            /// The main thread's share of `tokens`. The day is the only place that split
            /// survives clipping, so `SessionSummary.mainTokens` is summed from here.
            var mainTokens: TokenBreakdown
        }

        struct AgentTotals: Codable, Equatable {
            var kind: String
            var model: String?
            var effort: String?
            var firstAt: Date
            var lastAt: Date
            var turns: Int
            var tokens: TokenBreakdown
        }

        /// One (model, effort) pair's running totals. The pair is kept in the value as
        /// well as in the key: a model id is a slug from a log nobody validates, and
        /// splitting the key back apart on "|" would be a second parser.
        struct ModelTotals: Codable, Equatable {
            var model: String
            var effort: String?
            var turns: Int
            var tokens: TokenBreakdown
        }

        init(projectSlug: String, at date: Date) {
            self.projectSlug = projectSlug
            self.firstAt = date
            self.lastAt = date
            self.foldedDays = []
            self.agents = [:]
        }

        /// Both tiers, one entry per day, ascending: what a range is summed from. A day
        /// can have a share in each — after a zone change, or a fold part-way through
        /// the day — and the two add up.
        var days: [DayTotals] {
            var merged: [DayTotals] = []
            merged.reserveCapacity(foldedDays.count + recentDays.count)
            for entry in foldedDays { Self.merge(entry, into: &merged) }
            for entry in recentDays { Self.merge(entry, into: &merged) }
            return merged.sorted { $0.day < $1.day }
        }

        /// The turn's counters, added where they belong: its day in the recent tier when
        /// the turn goes into `recentTurns`, in the folded tier when it was older than
        /// the window when read. A day is found by its last entry first: turns arrive in
        /// near-chronological runs, so that is almost always the answer, and the linear
        /// fallback is over at most 92 entries.
        mutating func add(_ turn: CLITurn, on day: Date, recent: Bool) {
            let entry = DayTotals(
                day: day, turns: 1, tokens: turn.tokens,
                mainTokens: turn.agentID == nil ? turn.tokens : .zero
            )
            if recent {
                Self.merge(entry, into: &recentDays)
            } else {
                Self.merge(entry, into: &foldedDays)
            }

            // Before the agent branch, so a sub-agent's turn counts towards the chat's
            // model rows exactly as it counts towards the chat's day.
            let effort = SessionModelSummary.effort(from: turn.effort)
            let modelKey = SessionModelSummary.key(model: turn.model, effort: effort)
            var model = byModel[modelKey]
                ?? ModelTotals(model: turn.model, effort: effort, turns: 0, tokens: .zero)
            model.turns += 1
            model.tokens += turn.tokens
            byModel[modelKey] = model

            guard let agentID = turn.agentID else { return }
            var agent = agents[agentID] ?? AgentTotals(
                // Every sub-agent transcript on this Mac carries `attributionAgent`;
                // the fallback is for shapes that predate it.
                kind: turn.agentKind ?? "sub-agent", model: nil, effort: nil,
                firstAt: turn.timestamp, lastAt: .distantPast, turns: 0, tokens: .zero
            )
            if turn.timestamp < agent.firstAt { agent.firstAt = turn.timestamp }
            if turn.timestamp >= agent.lastAt {
                // Last seen wins: an agent can be resumed on another model, and an
                // effort the record omits leaves the last one that said something.
                agent.lastAt = turn.timestamp
                agent.model = turn.model
                agent.effort = turn.effort ?? agent.effort
                if let kind = turn.agentKind { agent.kind = kind }
            }
            agent.turns += 1
            agent.tokens += turn.tokens
            agents[agentID] = agent
        }

        /// A turn that has just left `recentTurns`: its share of its day joins the folded
        /// tier. The recent tier drops it when it is rebuilt from the turns that are
        /// left; the model rows and the agent took the turn when it was read.
        mutating func addFolded(_ turn: CLITurn, on day: Date) {
            Self.merge(DayTotals(
                day: day, turns: 1, tokens: turn.tokens,
                mainTokens: turn.agentID == nil ? turn.tokens : .zero
            ), into: &foldedDays)
        }

        /// A later record for a message id already counted: the difference goes to the
        /// same day, the same agent and the same model row, and the turn count does not
        /// move. The turn is in `recentTurns`, so its day is in the recent tier.
        ///
        /// `modelKey` is the *stored* turn's, never the replacement's. A record's model
        /// and effort are settled by the first line that carried its id (`replaceIfLater`
        /// keeps them), so the two keys are the same string — asking for the stored one
        /// makes that a rule instead of a coincidence. A key that is no longer there is
        /// left alone, exactly as a dropped day and a dropped agent are.
        mutating func revise(
            day: Date, delta: TokenBreakdown, isMain: Bool, agentID: String?, modelKey: String
        ) {
            if let index = recentDays.lastIndex(where: { $0.day == day }) {
                recentDays[index].tokens += delta
                if isMain { recentDays[index].mainTokens += delta }
            }
            if let agentID, var agent = agents[agentID] {
                agent.tokens += delta
                agents[agentID] = agent
            }
            if var model = byModel[modelKey] {
                model.tokens += delta
                byModel[modelKey] = model
            }
        }

        /// Nothing older than the cutoff is kept, in either tier: the ranges never ask
        /// for it, and a chat resumed for months would otherwise grow a row per day forever.
        ///
        /// `byModel` is deliberately untouched. A model row carries no span to prune by,
        /// there are a handful of them per chat, and the row is the chat's whole split
        /// by design — the same reason a range never clips one.
        mutating func drop(before cutoff: Date) {
            foldedDays.removeAll { $0.day < cutoff }
            recentDays.removeAll { $0.day < cutoff }
            agents = agents.filter { $0.value.lastAt >= cutoff }
        }

        /// The same chat with each folded day re-keyed by `key`, days that land on one
        /// key added together. The recent tier is rebuilt from the turns instead; agents
        /// keep their instants, they carry no day.
        func rekeyingFolded(_ key: (Date) -> Date) -> SessionAgg {
            var copy = self
            var merged: [DayTotals] = []
            merged.reserveCapacity(foldedDays.count)
            for saved in foldedDays {
                Self.merge(DayTotals(
                    day: key(saved.day), turns: saved.turns, tokens: saved.tokens,
                    mainTokens: saved.mainTokens
                ), into: &merged)
            }
            copy.foldedDays = merged
            return copy
        }

        /// The same chat with its recent tier made again from `turns` — this chat's turns
        /// out of `recentTurns`, in their order there — each on the day `dayStart` gives
        /// it. The folded tier, the agents and the model rows are left as they are.
        func rebuildingRecentDays(from turns: [CLITurn], dayStart: (Date) -> Date) -> SessionAgg {
            var copy = self
            copy.recentDays = []
            copy.recentDays.reserveCapacity(recentDays.count)
            for turn in turns {
                Self.merge(DayTotals(
                    day: dayStart(turn.timestamp), turns: 1, tokens: turn.tokens,
                    mainTokens: turn.agentID == nil ? turn.tokens : .zero
                ), into: &copy.recentDays)
            }
            return copy
        }

        /// A v7 chat in the v8 shape (issue #13). A v7 snapshot saved a chat's days with
        /// both tiers in one, and they decode as `foldedDays`; `turns` — this chat's turns
        /// in the snapshot's `recentTurns` — are taken back out, so the folded tier keeps
        /// the turns `recentTurns` no longer holds.
        ///
        /// Each turn leaves the saved day with the latest key at or before its instant,
        /// with no upper bound: the keys are midnights of whatever zone a day was binned
        /// in, a fall-back day has 25 hours, and 2.7.0 re-keyed saved days on a relaunch
        /// in another zone without re-binning their turns. A turn earlier than every key
        /// leaves the earliest day; a chat with no saved day has nothing to give back and
        /// the turn is passed over. The turn gives back one turn, its tokens, and its
        /// tokens from `mainTokens` when it is the main thread's; every counter floors at
        /// zero, and a day is removed only when it is empty in every counter (`isEmpty`).
        /// A day that still holds tokens after its turns reach zero stays: a cache re-keyed
        /// forward can hand a recent turn to the neighbouring day, and dropping that day
        /// would erase a folded remainder far larger than the turn. When a chat changed
        /// zone while 2.7.0 ran its days overlap, and a turn can leave the neighbouring
        /// day: that costs at most one turn's share on one day, and nothing goes below
        /// zero. The conversion never fails. Model rows and agents are the chat's whole
        /// split and stay.
        func subtractingRecentTurns(_ turns: [CLITurn]) -> SessionAgg {
            var copy = self
            for turn in turns {
                guard let index = Self.savedDay(givingBack: turn.timestamp, in: copy.foldedDays) else {
                    continue
                }
                var entry = copy.foldedDays[index]
                entry.turns = max(0, entry.turns - 1)
                entry.tokens = Self.flooredDifference(entry.tokens, turn.tokens)
                if turn.agentID == nil {
                    entry.mainTokens = Self.flooredDifference(entry.mainTokens, turn.tokens)
                }
                if Self.isEmpty(entry) {
                    copy.foldedDays.remove(at: index)
                } else {
                    copy.foldedDays[index] = entry
                }
            }
            return copy
        }

        /// A saved day empty in every counter: no turn, every token field zero in `tokens`
        /// and `mainTokens`, and every dollar bucket zero when it is priced.
        static func isEmpty(_ day: DayTotals) -> Bool {
            guard day.turns == 0 else { return false }
            // Dollars are floating-point sums: two turns given back can leave 1e-19 in
            // a bucket that is zero in every sense the app shows. Below a microcent is
            // empty.
            let dust = 0.000_001
            return [day.tokens, day.mainTokens].allSatisfy { tokens in
                tokens.input == 0 && tokens.output == 0 && tokens.cacheRead == 0
                    && tokens.cacheWrite5m == 0 && tokens.cacheWrite1h == 0 && tokens.thinking == 0
                    && (tokens.cost.map {
                        abs($0.input) < dust && abs($0.output) < dust
                            && abs($0.cacheRead) < dust && abs($0.cacheWrite) < dust
                    } ?? true)
            }
        }

        /// The saved day a recent turn at `instant` leaves: the latest key at or before
        /// it, the first of equal keys, or the earliest day when every key is later. nil
        /// only when there is no day.
        private static func savedDay(givingBack instant: Date, in days: [DayTotals]) -> Int? {
            guard !days.isEmpty else { return nil }
            var latestAtOrBefore: Int?
            var earliest = 0
            for (index, saved) in days.enumerated() {
                if saved.day < days[earliest].day { earliest = index }
                guard saved.day <= instant else { continue }
                if let best = latestAtOrBefore, days[best].day >= saved.day { continue }
                latestAtOrBefore = index
            }
            return latestAtOrBefore ?? earliest
        }

        /// `a − b` with every counter floored at zero: a turn given back from a day that
        /// never held it takes that day to nothing, never below. Overflow clamps first
        /// (`JSONLAggregator.subtracting`). The dollars floor bucket by bucket; a side
        /// without dollars leaves the result without them, as `JSONLAggregator.minus` does.
        private static func flooredDifference(_ a: TokenBreakdown, _ b: TokenBreakdown) -> TokenBreakdown {
            var result = TokenBreakdown(
                input: max(0, JSONLAggregator.subtracting(a.input, b.input)),
                output: max(0, JSONLAggregator.subtracting(a.output, b.output)),
                cacheRead: max(0, JSONLAggregator.subtracting(a.cacheRead, b.cacheRead)),
                cacheWrite5m: max(0, JSONLAggregator.subtracting(a.cacheWrite5m, b.cacheWrite5m)),
                cacheWrite1h: max(0, JSONLAggregator.subtracting(a.cacheWrite1h, b.cacheWrite1h)),
                thinking: max(0, JSONLAggregator.subtracting(a.thinking, b.thinking))
            )
            if let ac = a.cost, let bc = b.cost {
                result.cost = TokenCostBreakdown(
                    input: max(0, ac.input - bc.input),
                    output: max(0, ac.output - bc.output),
                    cacheRead: max(0, ac.cacheRead - bc.cacheRead),
                    cacheWrite: max(0, ac.cacheWrite - bc.cacheWrite)
                )
            }
            return result
        }

        /// `entry` added to the entry for its day, found from the end, or appended.
        private static func merge(_ entry: DayTotals, into days: inout [DayTotals]) {
            if let index = days.lastIndex(where: { $0.day == entry.day }) {
                days[index].turns += entry.turns
                days[index].tokens += entry.tokens
                days[index].mainTokens += entry.mainTokens
            } else {
                days.append(entry)
            }
        }
    }

    /// Everything a relaunch needs to answer "what did I spend?" without re-reading
    /// gigabytes of transcripts. Rejected wholesale if it was written by another
    /// version or for another log root.
    private struct CostCacheSnapshot: Codable {
        let version: Int
        let root: String
        let savedAt: Date
        let fileMarks: [String: FileMark]
        let recentTurns: [CLITurn]
        let oldDays: [DayEntry]
        let seenMessageIDs: [UInt64]
        /// One entry per chat: sums per agent and the chat's folded days, never a turn —
        /// its recent days are rebuilt from `recentTurns`. A busy month is a few hundred
        /// kilobytes beside the tens of megabytes `recentTurns` costs.
        let sessions: [String: SessionAgg]
        let titles: [String: String]
        let firstPrompts: [String: String]
        /// Each chat's compactions and human prompts inside the turns' horizon. Optional,
        /// with no version bump: a snapshot written before they were kept decodes with
        /// neither.
        let compactions: [String: [Date]]?
        let prompts: [String: [ChatPrompt]]?
        /// `custom-title` per chat. Optional in the same way: a snapshot written before they were
        /// read has none, and a chat gets its own with the next line written to it.
        let customTitles: [String: String]?
        /// The main transcripts still owed a read-back of their compactions and prompts,
        /// and how far each was read for turns (`chatEventsToReadBack`). nil when none is.
        let chatEventsPending: [String: UInt64]?
    }

    /// 8: a chat's days are two tiers (issue #13, `SessionAgg`). Only the folded tier is
    /// saved, under the `days` key; the recent tier is rebuilt from `recentTurns`. A v7
    /// chat's `days` hold both tiers, so reading a v7 snapshot as a v8 one would count
    /// every recent turn twice. It is converted instead (`convertibleVersion`): restored
    /// like a v8 one — marks, recent turns, ids, day totals, chats and names — with each
    /// chat's recent turns taken back out of its saved days
    /// (`SessionAgg.subtractingRecentTurns`). Nothing is read again, and no day or chat
    /// loses what a transcript Claude Code has deleted since held. The conversion never
    /// fails: a turn leaves the latest saved day at or before it, and every counter
    /// floors at zero.
    ///
    /// 7: an old turn is counted with its final counters (see `ingest`), but a v6
    /// snapshot's `oldDays` and chats took each old turn's first, provisional record
    /// (issue #10), and most of them come from transcripts Claude Code has deleted since.
    /// So a v6 snapshot is not rejected wholesale: its `oldDays`, its chats and their
    /// names are kept, its marks, recent turns and ids are dropped, and the first scan
    /// rebuilds each day and each chat it reaches from the transcripts that survive
    /// (`rebuiltDays`, `rebuiltChats`). A day or chat no surviving transcript covers
    /// keeps its old, low totals — nothing is left to recount it from. Every other older
    /// version is still rejected wholesale, as its own bump decided.
    ///
    /// 6: a v5 snapshot carries "consumed" marks for every transcript the old 90-day
    /// mtime window skipped without reading, and a mark is never revisited — the year
    /// of day totals would arrive only as each of those files happened to be
    /// rewritten. Rejected wholesale: one cold re-read of the logs on the first
    /// launch after the update, then business as usual, exactly as 2.5 and 2.6 asked.
    ///
    /// 5: the chat aggregate carries a per-model split (`byModel`), so a snapshot
    /// written before it holds chats whose "By model" section would be empty until
    /// something happened to rewrite every transcript. Rejected wholesale, like 3 → 4
    /// before it: one cold rebuild, then business as usual.
    ///
    /// 4: the snapshot carries one aggregate per chat, so a snapshot written before
    /// them has no chats to restore and would leave the session list empty until every
    /// transcript happened to be rewritten. Rejected wholesale, like 2 → 3 before it:
    /// one cold rebuild, then business as usual.
    ///
    /// 3: a turn's counters are the *last* record for its message id, not the first
    /// (see `ingest`). Every snapshot written before that holds provisional output
    /// counts, so it is rejected wholesale — one cold rebuild, then business as usual.
    private static let cacheVersion = 8

    /// The version converted to this one without a re-read (see 8 above).
    private static let convertibleVersion = 7

    /// The older version whose day totals and chats a bump keeps while its transcripts
    /// are read again (see 7 above). Anything else that is neither `cacheVersion` nor
    /// `convertibleVersion` is rejected wholesale.
    private static let foldedDaysCarryOverVersions: Set<Int> = [6]

    private let rootURL: URL
    /// The calendar every day boundary in this actor comes from — the fold's, the
    /// daily rows', the chats', and the range `sessions(from:to:)` is asked about. One
    /// calendar so the bins and the query can never disagree. The system's own by
    /// default, following a time-zone change while the app runs; replaced, and the
    /// chats re-binned, by `timeZoneDidChange(calendar:)`.
    private var calendar: Calendar
    /// Where the cache is kept; nil disables it entirely (the tests that don't care).
    private let cacheURL: URL?
    /// Per file, what we already consumed and what the file looked like when we did.
    private var fileMarks: [String: FileMark] = [:]
    /// Turns young enough to feed the rolling today/week/month figures. Turns
    /// that age past `recentWindow` are folded into `oldDays` and released —
    /// holding every turn of the retained year would pin hundreds of MB permanently.
    private var recentTurns: [CLITurn] = []
    /// Day-level aggregates for turns older than `recentWindow` — all `daily` needs.
    private var oldDays: [Date: DayAgg] = [:]
    /// One entry per chat we have counted a turn for, keyed by Claude Code's
    /// `sessionId` — the spec's `sessions` map, named apart from the
    /// `sessions(from:to:)` method it feeds. Sums only; see `SessionAgg`.
    private var sessionAggs: [String: SessionAgg] = [:]
    /// `ai-title` per chat, the last one Claude Code wrote.
    private var titles: [String: String] = [:]
    /// `custom-title` per chat, the last one: the name you gave it.
    private var customTitles: [String: String] = [:]
    /// The first human prompt per chat, already collapsed and cut — the name a chat
    /// with no title goes by.
    private var firstPrompts: [String: String] = [:]
    /// When each chat's own context was compacted, oldest first, for the turns' horizon
    /// (`recentWindow`): the Limits tab cuts a chat into stretches there (spec 2026-10-16
    /// limit analytics § The tab, item 5).
    private var chatCompactions: [String: [Date]] = [:]
    /// Every human prompt of each chat, oldest first, for the same horizon: a stretch is
    /// named by the first one typed for it.
    private var chatPrompts: [String: [ChatPrompt]] = [:]
    /// The main transcripts whose compactions and prompts are still owed a read-back, and
    /// how far each was read for turns: those a cache from before chats' events were kept
    /// never read for them (`loadCache()`), and those a read-back could not open yet. Saved
    /// with the cache, so what one launch could not finish, a later one does.
    private var chatEventsToReadBack: [String: UInt64] = [:]
    /// This launch's read-back, once started: a detached task at utility priority, off the
    /// main actor and off this one.
    private(set) var chatEventsReadBack: Task<Void, Never>?
    private var initialized = false
    private let isoFormatter: ISO8601DateFormatter
    /// Same format without the fractional-seconds requirement. Real Claude Code logs
    /// always carry fractions, but a writer that stops doing so must not silently cost
    /// us every turn's timestamp.
    private let isoFormatterNoFraction: ISO8601DateFormatter
    /// A transcript untouched for longer than this is outside every figure we show, so
    /// it is marked consumed without ever being opened. A year and a day: the Activity
    /// cards reach back 365 days, and a file must still be readable on the last day it
    /// can contribute to one.
    private let mtimeWindow: TimeInterval = 366 * 24 * 3600
    /// How long a day total survives in `oldDays`. Deliberately a constant of its own
    /// rather than `mtimeWindow` again: one says how far back we read, the other how
    /// far back we remember, and tying them together by name is what kept the "Last
    /// year" card from ever exceeding "Last 90 days" (issue #7).
    private let dayRetention: TimeInterval = 366 * 24 * 3600
    /// How long a chat outlives its last turn. Two days longer than the ninety the
    /// History ranges reach, so a chat on the ninetieth day is still whole.
    private let sessionWindow: TimeInterval = 92 * 24 * 3600
    /// A name can arrive on a poll whose chunk carries no assistant record yet — Claude
    /// Code re-emits `ai-title` throughout a transcript — so an unknown session id is
    /// not proof the chat has none. Names are only swept when the three maps together
    /// pass this, which no real machine reaches.
    private let titleCap = 2_000
    /// The rolling figures reach back 30 days; keep turns one day longer so the
    /// month boundary is never clipped.
    private let recentWindow: TimeInterval = 31 * 24 * 3600
    /// Stable 64-bit hashes of message ids already counted, so duplicate log lines
    /// (re-scanned tails, forked sessions replaying old messages) never inflate cost.
    /// It spans every file, which is why it stays even though a repeat inside the
    /// recent window is now an update rather than a drop.
    private var seenMessageIDs: Set<UInt64> = []
    /// Where each recent turn sits in `recentTurns`, keyed by the same stable hash
    /// `seenMessageIDs` uses, so a later record for a known id can revise it in place.
    /// Rebuilt wherever `recentTurns` is rewritten wholesale — a cache load, a fold.
    private var recentIndexByID: [UInt64: Int] = [:]
    /// The days the first scan after a version bump has folded into so far; nil at every
    /// other time. `carryOver` sets it when it keeps an older snapshot's `oldDays` (see
    /// `cacheVersion` 7) and `refresh` clears it once that scan is over. The first fold
    /// into a kept day empties the day, so a day a surviving transcript covers is rebuilt
    /// from the transcripts, and a day none of them covers keeps what it had.
    private var rebuiltDays: Set<Date>?
    /// The same for chats, keyed by `sessionId`: the first turn that scan applies to a
    /// kept chat empties the chat's sums, so a chat whose transcript survives is rebuilt
    /// from it, and a chat whose transcript is gone keeps what it had.
    private var rebuiltChats: Set<String>?
    /// The day the last lookup fell in, dropped on a system time-zone change — and the
    /// one listener for that change: it passes the notice on to this actor (`init`).
    private let dayBins: DayBinCache
    /// How many transcripts the last scan actually opened. Zero is the normal answer
    /// for a poll with nothing new, and for a relaunch off a warm cache.
    private(set) var filesParsedInLastScan = 0
    /// How many times the chats have been re-binned (`rebinChats`): once per cache load
    /// and once per time-zone change. Under a fixed calendar a re-bin moves no day, so
    /// this is how a test sees the system's notice arrive.
    private(set) var rebinCount = 0
    /// The `ModelPricing.generation` the marked turns in `recentTurns` were last priced
    /// at. nil until the first refresh, so that one also re-prices a restored cache.
    private var pricedGeneration: Int?
    /// Set whenever this refresh changed something worth persisting. A quiet poll
    /// leaves it false and the cache file untouched.
    private var dirty = false
    /// The snapshot runs to tens of MB on a busy machine, so a poll that ingests one
    /// turn must not rewrite the whole file. Writes are batched to this interval; the
    /// first one in the process is immediate, so a crash early on still leaves
    /// something warm behind, and `flushCache()` ignores the throttle at quit.
    private let saveInterval: TimeInterval
    private var lastSavedAt: Date?
    private let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        return e
    }()
    private let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }()

    /// Not private: it is the default argument of an internal initializer, and a
    /// default argument may not reference a private member.
    static var defaultCacheURL: URL {
        AgentPaths.appSupportURL.appendingPathComponent("cost-cache-claude-v1.json")
    }

    /// Injectable log root and cache location — the tests point both at a temp
    /// directory instead of the real `~/.claude/projects` and Application Support.
    /// A nil `cacheURL` turns persistence off. The calendar is injectable too: it is
    /// the one that bins turns into days and the one `sessions(from:to:)` reads a
    /// range with, so a test can pin both to the same time zone. `center` is where the
    /// system's time-zone change is heard: the app's default one; a test passes its own
    /// and posts on it.
    init(
        rootURL: URL = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".claude/projects", isDirectory: true),
        cacheURL: URL? = JSONLAggregator.defaultCacheURL,
        saveInterval: TimeInterval = 300,
        calendar: Calendar = .autoupdatingCurrent,
        center: NotificationCenter = .default
    ) {
        self.rootURL = rootURL
        self.cacheURL = cacheURL
        self.saveInterval = saveInterval
        self.calendar = calendar
        self.dayBins = DayBinCache(center: center)
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        self.isoFormatter = f
        let plain = ISO8601DateFormatter()
        plain.formatOptions = [.withInternetDateTime]
        self.isoFormatterNoFraction = plain
        // Last, once every property is set: the handler holds this actor weakly and
        // hops onto it after `dayBins` has already dropped its day.
        dayBins.onZoneChange { [weak self] in
            guard let self else { return }
            Task { await self.followSystemTimeZone() }
        }
    }

    func refresh() async {
        refresh(now: Date())
    }

    /// `refresh()` as of `now`: one moment for every horizon a turn, a day, a chat, a transcript
    /// or a chat's event is measured against, so nothing one step keeps is dropped by the next
    /// (spec 2026-12-23 backlog closure § P5, item 8). The save throttle keeps the real clock:
    /// it measures the time between two writes, not the log's.
    func refresh(now: Date) {
        loadCache(now: now)
        repriceGuessesIfTableChanged()
        // Runaway backstop: ~250 days of continuous uptime before this trips;
        // after a clear, only forked-session replays could double-count.
        if seenMessageIDs.count > 500_000 {
            seenMessageIDs.removeAll()
            dirty = true
        }
        scanAndIngest(now: now)
        // Only the scan right after a bump rebuilds days and chats. Every later fold adds
        // to its day, the ones `pruneAndFold` makes on this very refresh included: a day
        // it reaches first has nothing but deleted transcripts behind its kept total.
        rebuiltDays = nil
        rebuiltChats = nil
        initialized = true
        pruneAndFold(now: now)
        saveIfDue()
        startChatEventsReadBack(now: now)
    }

    /// A turn priced by a guess or by a provisional table (`CLITurn.pricedByFallback`) is
    /// priced again whenever the live table moves — the restored cache on the first refresh
    /// included, which is how one saved by an earlier run gets its real rate. It keeps the
    /// mark for as long as the new price only stands in too. The chat takes the difference
    /// in the same day, agent and model rows (`reviseSession`). Every other turn keeps its
    /// dollars (see `CLITurn.cost`), and folded days keep theirs: a day's sum has no
    /// per-model tokens left to price again.
    private func repriceGuessesIfTableChanged() {
        let current = ModelPricing.generation
        guard pricedGeneration != current else { return }
        pricedGeneration = current
        for i in recentTurns.indices where recentTurns[i].pricedByFallback {
            let stored = recentTurns[i]
            let repriced = stored.repricedNow()
            guard repriced.tokens != stored.tokens
                    || repriced.pricedByFallback != stored.pricedByFallback
            else { continue }
            recentTurns[i] = repriced
            reviseSession(from: stored, to: repriced)
            dirty = true
        }
    }

    /// Writes the cache now, throttle and all, if anything is waiting to be written.
    /// The app calls this on the way out so a session's last few minutes of turns
    /// survive the quit instead of being re-parsed on the next launch.
    func flushCache() {
        guard dirty else { return }
        save()
    }

    func breakdown() -> CLIBreakdown {
        breakdown(now: Date())
    }

    /// `breakdown()` as of `now`: "today" is `now`'s day in this aggregator's calendar,
    /// the same one the daily rows are binned in.
    func breakdown(now: Date) -> CLIBreakdown {
        let startOfDay = calendar.startOfDay(for: now)
        let weekAgo = now.addingTimeInterval(-7 * 24 * 3600)
        let monthAgo = now.addingTimeInterval(-30 * 24 * 3600)

        var todayCost = 0.0
        var todayTokens = 0
        var todayTokenBreakdown = TokenBreakdown.zero
        var todayTurns = 0
        var weekCost = 0.0
        var monthCost = 0.0
        var byModelToday: [String: (cost: Double, tokens: Int, breakdown: TokenBreakdown)] = [:]
        var dailyAcc = oldDays
        var projectsWeekAcc: [String: (cost: Double, tokens: Int, turns: Int, lastActivity: Date)] = [:]
        var projectsMonthAcc: [String: (cost: Double, tokens: Int, turns: Int, lastActivity: Date)] = [:]

        for t in recentTurns {
            let c = t.cost
            let tokens = t.totalTokens
            if t.timestamp >= startOfDay {
                todayCost += c
                todayTokens = TokenBreakdown.saturating(todayTokens, tokens)
                todayTokenBreakdown += t.tokens
                todayTurns += 1
                if let modelDisplay = ModelPricing.displayName(for: t.model) {
                    let p = byModelToday[modelDisplay] ?? (0, 0, .zero)
                    byModelToday[modelDisplay] = (p.cost + c, TokenBreakdown.saturating(p.tokens, tokens), p.breakdown + t.tokens)
                }
            }
            if t.timestamp >= weekAgo {
                weekCost += c
                var pw = projectsWeekAcc[t.projectSlug] ?? (0, 0, 0, t.timestamp)
                pw.cost += c
                pw.tokens = TokenBreakdown.saturating(pw.tokens, tokens)
                pw.turns += 1
                pw.lastActivity = max(pw.lastActivity, t.timestamp)
                projectsWeekAcc[t.projectSlug] = pw
            }
            if t.timestamp >= monthAgo {
                monthCost += c
                var pm = projectsMonthAcc[t.projectSlug] ?? (0, 0, 0, t.timestamp)
                pm.cost += c
                pm.tokens = TokenBreakdown.saturating(pm.tokens, tokens)
                pm.turns += 1
                pm.lastActivity = max(pm.lastActivity, t.timestamp)
                projectsMonthAcc[t.projectSlug] = pm
            }

            let day = dayStart(for: t.timestamp)
            var bucket = dailyAcc[day] ?? DayAgg()
            bucket.cost += c
            bucket.tokens = TokenBreakdown.saturating(bucket.tokens, tokens)
            bucket.breakdown += t.tokens
            bucket.turns += 1
            bucket.byFamily[ModelPricing.family(for: t.model), default: 0] += c
            dailyAcc[day] = bucket
        }

        let daily = dailyAcc.map { (k, v) in
            CLIDailySummary(
                day: k, totalCost: v.cost, totalTokens: v.tokens, tokens: v.breakdown,
                turns: v.turns, byFamily: v.byFamily
            )
        }.sorted { $0.day < $1.day }

        let modelsToday = byModelToday
            .map { ($0.key, $0.value.cost, $0.value.tokens, $0.value.breakdown) }
            .sorted { $0.1 > $1.1 }

        let projectsWeek = projectsWeekAcc
            .map { ProjectSummary(
                slug: $0.key,
                displayName: ProjectName.decode(slug: $0.key),
                totalCost: $0.value.cost,
                totalTokens: $0.value.tokens,
                turns: $0.value.turns,
                lastActivity: $0.value.lastActivity
            ) }
            .sorted { $0.totalCost > $1.totalCost }

        let projectsMonth = projectsMonthAcc
            .map { ProjectSummary(
                slug: $0.key,
                displayName: ProjectName.decode(slug: $0.key),
                totalCost: $0.value.cost,
                totalTokens: $0.value.tokens,
                turns: $0.value.turns,
                lastActivity: $0.value.lastActivity
            ) }
            .sorted { $0.totalCost > $1.totalCost }

        return CLIBreakdown(
            todayCost: todayCost,
            todayTokens: todayTokens,
            todayTokenBreakdown: todayTokenBreakdown,
            todayTurns: todayTurns,
            weekCost: weekCost,
            monthCost: monthCost,
            byModelToday: modelsToday,
            daily: daily,
            projectsWeek: projectsWeek,
            projectsMonth: projectsMonth,
            updatedAt: now
        )
    }

    /// Slices the already-parsed turns to one window. Cheap: `recentTurns` holds a
    /// month, and a rate-limit window is hours.
    func usage(from start: Date, to end: Date) -> WindowUsage {
        var cost = 0.0
        var tokens = 0
        // Not `breakdown`: the actor already has a `breakdown()` method, and a local of
        // that name would shadow it.
        var windowBreakdown = TokenBreakdown.zero
        var turns = 0
        var byProject: [String: (cost: Double, tokens: Int, turns: Int, lastActivity: Date)] = [:]
        var byModel: [String: (cost: Double, tokens: Int, breakdown: TokenBreakdown)] = [:]

        for t in recentTurns where t.timestamp >= start && t.timestamp <= end {
            let c = t.cost
            let tok = t.totalTokens
            cost += c
            tokens = TokenBreakdown.saturating(tokens, tok)
            windowBreakdown += t.tokens
            turns += 1

            var p = byProject[t.projectSlug] ?? (0, 0, 0, t.timestamp)
            p.cost += c
            p.tokens = TokenBreakdown.saturating(p.tokens, tok)
            p.turns += 1
            p.lastActivity = max(p.lastActivity, t.timestamp)
            byProject[t.projectSlug] = p

            if let modelDisplay = ModelPricing.displayName(for: t.model) {
                let m = byModel[modelDisplay] ?? (0, 0, .zero)
                byModel[modelDisplay] = (m.cost + c, TokenBreakdown.saturating(m.tokens, tok), m.breakdown + t.tokens)
            }
        }

        return WindowUsage(
            start: start,
            end: end,
            cost: cost,
            tokens: tokens,
            breakdown: windowBreakdown,
            turns: turns,
            projects: byProject
                .map { ProjectSummary(
                    slug: $0.key,
                    displayName: ProjectName.decode(slug: $0.key),
                    totalCost: $0.value.cost,
                    totalTokens: $0.value.tokens,
                    turns: $0.value.turns,
                    lastActivity: $0.value.lastActivity
                ) }
                .sorted { $0.totalCost > $1.totalCost },
            models: byModel
                .map { ($0.key, $0.value.cost, $0.value.tokens, $0.value.breakdown) }
                .sorted { $0.1 > $1.1 }
        )
    }

    /// Every chat with a turn inside the range, clipped to it at day granularity.
    ///
    /// Day granularity is what makes this cheap and what makes a five-hour window mean
    /// "today": the aggregate keeps a day's sums, not a turn's, so a range is read as
    /// the local days it touches — `[startOfDay(start) … startOfDay(end)]`. A window
    /// shorter than a day therefore widens to the day it falls in, which is what the
    /// History subtitle says out loud.
    ///
    /// `firstAt` and `lastAt` are the chat's own and are never clipped: a row's job is
    /// to identify the chat, and "this one started three months ago" is information.
    func sessions(from start: Date, to end: Date) async -> [SessionSummary] {
        let firstDay = calendar.startOfDay(for: start)
        let lastDay = calendar.startOfDay(for: end)
        guard firstDay <= lastDay else { return [] }
        let afterLastDay = calendar.date(byAdding: .day, value: 1, to: lastDay)
            ?? lastDay.addingTimeInterval(86_400)
        var summaries: [SessionSummary] = []
        summaries.reserveCapacity(sessionAggs.count)

        for (id, agg) in sessionAggs {
            let days = agg.days
                .filter { $0.day >= firstDay && $0.day <= lastDay && !SessionAgg.isEmpty($0) }
                .sorted { $0.day < $1.day }
            guard !days.isEmpty else { continue }

            var turns = 0
            var tokens = TokenBreakdown.zero
            var mainTokens = TokenBreakdown.zero
            for day in days {
                turns += day.turns
                tokens += day.tokens
                mainTokens += day.mainTokens
            }

            // An agent's own days are not stored — it runs inside one turn of the parent
            // and hardly ever crosses midnight — so an agent is in the range whole or
            // not at all.
            let agents = agg.agents
                .filter { $0.value.lastAt >= firstDay && $0.value.firstAt < afterLastDay }
                .map { entry in
                    SessionAgentSummary(
                        id: entry.key,
                        kind: entry.value.kind,
                        model: entry.value.model,
                        effort: entry.value.effort,
                        firstAt: entry.value.firstAt,
                        lastAt: entry.value.lastAt,
                        turns: entry.value.turns,
                        tokens: entry.value.tokens
                    )
                }
                .sorted { lhs, rhs in
                    let l = lhs.tokens.cost?.total ?? 0
                    let r = rhs.tokens.cost?.total ?? 0
                    return l == r ? lhs.id < rhs.id : l > r
                }

            // Every row the chat has, whenever the range starts: the model split is not
            // stored per day, so a row is the chat's own total or nothing at all. Sorted
            // here as well as in `SessionListRule`, the way agents are — a caller that
            // never reaches the UI still gets the expensive model first.
            let models = agg.byModel.values
                .map {
                    SessionModelSummary(
                        model: $0.model, effort: $0.effort, turns: $0.turns, tokens: $0.tokens
                    )
                }
                .sorted { lhs, rhs in
                    let l = lhs.tokens.cost?.total ?? 0
                    let r = rhs.tokens.cost?.total ?? 0
                    return l == r ? lhs.id < rhs.id : l > r
                }

            summaries.append(SessionSummary(
                id: id,
                providerID: "claude",
                title: title(for: id),
                projectSlug: agg.projectSlug,
                origin: nil,
                firstAt: agg.firstAt,
                lastAt: agg.lastAt,
                turns: turns,
                tokens: tokens,
                mainTokens: mainTokens,
                agents: agents,
                days: days.map {
                    SessionDaySummary(day: $0.day, turns: $0.turns, tokens: $0.tokens)
                },
                models: models
            ))
        }

        return summaries.sorted { $0.lastAt == $1.lastAt ? $0.id < $1.id : $0.lastAt > $1.lastAt }
    }

    /// Every turn in `[start, end]` that belongs to a chat, oldest first, with the names
    /// of those chats and their compactions and prompts (spec 2026-10-16 limit analytics
    /// § The tab, item 5). The limit-share rule gives a window's percent to these turns.
    ///
    /// Read straight from `recentTurns`. So a turn carries its final counters (the last
    /// record for its message id, see `ingest`), and the 31-day horizon is this query's
    /// horizon too. A sub-agent's turn already carries its parent's `sessionId` and
    /// lands under that chat. A turn with no `sessionId` comes from a build old enough
    /// to omit it. It belongs to no chat and is left out.
    ///
    /// Spelled `async` to match `CostLogAggregating.turnCosts(from:to:)`, for the reason
    /// `CodexUsageAggregator.sessions(from:to:)` gives.
    func turnCosts(from start: Date, to end: Date) async -> TurnCostLog {
        var log = TurnCostLog()
        for t in recentTurns
        where t.timestamp >= start && t.timestamp <= end && !t.sessionID.isEmpty {
            log.turns.append(TurnCost(
                timestamp: t.timestamp,
                chatID: t.sessionID,
                projectSlug: t.projectSlug,
                model: t.model,
                tokens: t.tokens,
                cost: t.cost,
                isMainThread: t.agentID == nil,
                agentID: t.agentID
            ))
            if log.titles[t.sessionID] == nil,
               let title = title(for: t.sessionID) {
                log.titles[t.sessionID] = title
            }
        }
        log.turns.sort { $0.timestamp < $1.timestamp }
        // Each chat's compactions and prompts the log keeps, not cut to the range: the
        // prompt that opened a stretch can come a minute before the range does.
        for chat in Set(log.turns.map(\.chatID)) {
            if let times = chatCompactions[chat] { log.compactions[chat] = times }
            if let typed = chatPrompts[chat] { log.prompts[chat] = typed }
        }
        return log
    }

    /// What a chat is called: the name you gave it, else the title Claude Code did, else the first
    /// thing you typed in it. By kind, not by which was written last (spec 2026-12-23 features 4.5
    /// § F4).
    private func title(for chat: String) -> String? {
        customTitles[chat] ?? titles[chat] ?? firstPrompts[chat]
    }

    /// The names the log gives its chats, by session id, which is the id Claude Code's hooks send.
    /// Not the first prompts: a live row and `status.json` say these (spec 2026-12-23 features 4.5
    /// § F4).
    func chatNames() -> [String: ChatName] {
        var names = titles.mapValues { ChatName(generated: $0) }
        for (chat, title) in customTitles { names[chat, default: ChatName()].custom = title }
        return names
    }

    // MARK: - Day tiers

    /// The zone moved: `calendar` bins every day from now on. The bin cache forgets its
    /// day and every chat is re-binned (`rebinChats`), so a range asked in the new zone
    /// finds the chats it holds (issue #13). The system's notice passes this actor's
    /// own calendar; a test passes a fixed one.
    func timeZoneDidChange(calendar: Calendar) {
        self.calendar = calendar
        dayBins.reset()
        rebinChats()
    }

    /// The system's zone moved while the app runs, and `DayBinCache` has dropped its
    /// day and passed the notice on. The calendar is this actor's own:
    /// `.autoupdatingCurrent` already reads the new zone; a fixed one stays put.
    private func followSystemTimeZone() {
        timeZoneDidChange(calendar: calendar)
    }

    /// Every chat's days re-binned into this actor's calendar (issue #13): the folded
    /// tier re-keyed by `DayRekey.midpoint`, the recent tier rebuilt from `recentTurns`.
    /// A turn is in one tier, so a re-bin neither counts a turn twice nor loses one, and
    /// a chat's recent days are the days Activity recomputes from the same turns. Run on
    /// a cache load and on a time-zone change. Marks the cache for saving: the keys it
    /// holds may have moved.
    func rebinChats() {
        rebinCount += 1
        guard !sessionAggs.isEmpty else { return }
        let calendar = self.calendar
        sessionAggs = sessionAggs.mapValues { agg in
            agg.rekeyingFolded { DayRekey.midpoint($0, calendar: calendar) }
        }
        rebuildRecentDays()
        dirty = true
    }

    /// Every chat's recent tier rebuilt from `recentTurns` in this actor's calendar: the
    /// tier is a function of those turns and nothing else. Once over the turns, not
    /// once per chat.
    private func rebuildRecentDays() {
        var turnsByChat: [String: [CLITurn]] = [:]
        for turn in recentTurns where !turn.sessionID.isEmpty {
            turnsByChat[turn.sessionID, default: []].append(turn)
        }
        for (id, agg) in sessionAggs {
            sessionAggs[id] = agg.rebuildingRecentDays(
                from: turnsByChat[id] ?? [], dayStart: { dayStart(for: $0) }
            )
        }
    }

    /// A turn leaving `recentTurns` moves its share of its day to its chat's folded tier.
    private func foldIntoChat(_ t: CLITurn) {
        guard !t.sessionID.isEmpty, var agg = sessionAggs[t.sessionID] else { return }
        agg.addFolded(t, on: dayStart(for: t.timestamp))
        sessionAggs[t.sessionID] = agg
    }

    // MARK: - Ingest

    /// One response is one turn, however many lines log it — but the *last* line is the
    /// one that says what the response cost. Claude Code writes 2–4 `type: assistant`
    /// lines per response under the same `message.id`: the first carries a provisional
    /// usage (`output_tokens: 2`, no thinking, `stop_reason: null`) and later ones the
    /// final counts. Keeping the first and dropping the rest is what the dedupe used to
    /// do, and it threw away most of the output on this machine's own logs.
    ///
    /// A turn older than `recentWindow` goes into a day sum, and a day sum has no slot a
    /// later record could revise — so it is not folded on arrival (issue #10). It waits
    /// in `pendingOld`, takes a later record's counters by `laterReading`'s rule, and
    /// once the last record of this call is read it is counted, in its chat and in its
    /// day, once, with the best counters it reached. One call is one transcript's new
    /// bytes, and the lines of one message id are written to the same transcript
    /// seconds apart. A forked chat replaying an old id in another file is still
    /// dropped, as it always was.
    private func ingest(_ records: [ParsedRecord], now: Date) {
        let recentCutoff = now.addingTimeInterval(-recentWindow)
        var pendingOld: [UInt64: CLITurn] = [:]
        // Arrival order, so a chat takes its old turns in the order the transcript wrote
        // them; dictionary order changes from one launch to the next.
        var pendingOrder: [UInt64] = []
        for record in records {
            switch record {
            case .title(let sessionID, let title):
                if titles[sessionID] != title {
                    titles[sessionID] = title
                    dirty = true
                }
                continue
            case .customTitle(let sessionID, let title):
                if customTitles[sessionID] != title {
                    customTitles[sessionID] = title
                    dirty = true
                }
                continue
            case .prompt(let sessionID, let text, let at):
                // The first one names the chat: a transcript is read in order, and every
                // later prompt is the same chat still going.
                if firstPrompts[sessionID] == nil {
                    firstPrompts[sessionID] = text
                    dirty = true
                }
                // Every one inside the turns' horizon names a stretch of the chat.
                if let at, at >= recentCutoff,
                   chatPrompts[sessionID, default: []].insertKeepingOrder(
                       ChatPrompt(at: TurnCostLog.eventTime(at), text: text)
                   ) {
                    dirty = true
                }
                continue
            case .compaction(let sessionID, let at):
                if at >= recentCutoff,
                   chatCompactions[sessionID, default: []].insertKeepingOrder(TurnCostLog.eventTime(at)) {
                    dirty = true
                }
                continue
            case .turn(let turn):
                // Skipped like a line that cannot be read, and before its id is remembered or a
                // calendar sees it: the other records of its response count as if it were not
                // there.
                guard LogTimeRules.isRealTime(turn.timestamp, now: now) else { continue }
                let hash = Self.stableHash(turn.id)
                // A repeat of an id we already hold is the same response told again, with
                // better numbers; anything else about it (time, model, project) is settled
                // by the first record.
                guard seenMessageIDs.insert(hash).inserted else {
                    if let pending = pendingOld[hash] {
                        if let later = Self.laterReading(turn, over: pending) {
                            pendingOld[hash] = later
                        }
                    } else {
                        replaceIfLater(turn, hash: hash)
                    }
                    continue
                }
                // Synthetic / internal Claude Code events aren't user-facing models.
                if ModelPricing.isSynthetic(turn.model) { continue }
                if turn.timestamp < recentCutoff {
                    pendingOld[hash] = turn
                    pendingOrder.append(hash)
                } else {
                    applyToSession(turn, recent: true)
                    recentIndexByID[hash] = recentTurns.count
                    recentTurns.append(turn)
                }
            }
        }
        for hash in pendingOrder {
            guard let turn = pendingOld[hash] else { continue }
            applyToSession(turn, recent: false)
            fold(turn)
        }
    }

    /// A later record's counters on the stored turn, or nil when the record is not the
    /// later reading.
    ///
    /// "Later" is decided by the output count, not by line order: a re-scanned tail or a
    /// forked session can replay the provisional record after the final one, and that
    /// must not shrink the turn. Equal counts keep what is stored — measured over this
    /// machine's transcripts, no message id ever changes anything else once its output
    /// stops growing. Everything but the counters — time, model, project, chat, agent,
    /// effort — stays the stored turn's: the first record settled it.
    static func laterReading(_ record: CLITurn, over stored: CLITurn) -> CLITurn? {
        guard record.tokens.output > stored.tokens.output else { return nil }
        return CLITurn(
            id: stored.id,
            timestamp: stored.timestamp,
            model: stored.model,
            tokens: record.tokens,
            projectSlug: stored.projectSlug,
            sessionID: stored.sessionID,
            agentID: stored.agentID,
            agentKind: stored.agentKind,
            effort: stored.effort,
            // The counters — dollars included — are the record's, so is how they were priced.
            pricedByFallback: record.pricedByFallback
        )
    }

    /// Adopts a later record's counters for a recent turn we already hold, by
    /// `laterReading`'s rule.
    ///
    /// Ids already folded into `oldDays` are not in the index and are never revised: the
    /// fold is a day-level sum with no per-turn slot left to replace. `ingest` holds an
    /// old turn back until its transcript's last record for exactly that reason, so a
    /// record that still reaches here for a folded id comes from another file — a forked
    /// chat replaying it — and is dropped, as it always was.
    private func replaceIfLater(_ turn: CLITurn, hash: UInt64) {
        guard let index = recentIndexByID[hash], index < recentTurns.count else { return }
        let stored = recentTurns[index]
        guard let revised = Self.laterReading(turn, over: stored) else { return }
        recentTurns[index] = revised
        reviseSession(from: stored, to: revised)
        dirty = true
    }

    /// The chat's sums took the stored counters when the turn arrived; the difference
    /// belongs to the same day and the same agent. Ids already folded out of
    /// `recentTurns` never reach here, so a chat is revised exactly where `recentTurns`
    /// is — and, like `oldDays`, is left alone where it is not.
    private func reviseSession(from stored: CLITurn, to replacement: CLITurn) {
        guard !stored.sessionID.isEmpty, var agg = sessionAggs[stored.sessionID] else { return }
        agg.revise(
            day: dayStart(for: stored.timestamp),
            delta: Self.minus(replacement.tokens, stored.tokens),
            isMain: stored.agentID == nil,
            agentID: stored.agentID,
            modelKey: SessionModelSummary.key(
                model: stored.model,
                effort: SessionModelSummary.effort(from: stored.effort)
            )
        )
        sessionAggs[stored.sessionID] = agg
    }

    /// `recentTurns` is append-only apart from the fold, so the index only has to be
    /// rebuilt where the array is replaced wholesale.
    private func rebuildRecentIndex() {
        recentIndexByID.removeAll(keepingCapacity: true)
        recentIndexByID.reserveCapacity(recentTurns.count)
        for (i, t) in recentTurns.enumerated() {
            recentIndexByID[Self.stableHash(t.id)] = i
        }
    }

    private func fold(_ t: CLITurn) {
        let day = dayStart(for: t.timestamp)
        // The first fold into a day in the scan after a version bump: what the old
        // snapshot said about this day is replaced by what the transcripts say, never
        // added to.
        if rebuiltDays?.insert(day).inserted == true { oldDays[day] = nil }
        var agg = oldDays[day] ?? DayAgg()
        agg.cost += t.cost
        agg.tokens = TokenBreakdown.saturating(agg.tokens, t.totalTokens)
        agg.breakdown += t.tokens
        agg.turns += 1
        agg.byFamily[ModelPricing.family(for: t.model), default: 0] += t.cost
        oldDays[day] = agg
    }

    /// A chat's sums take a turn once, when it is read: a recent turn into the recent
    /// tier as it arrives, an old one into the folded tier once its transcript's records
    /// are all read and its counters are final (see `ingest`). A recent turn that later
    /// ages out of `recentTurns` moves to the folded tier in `foldTurns(olderThan:)`
    /// (`foldIntoChat`); nothing else moves a turn between tiers.
    private func applyToSession(_ turn: CLITurn, recent: Bool) {
        guard !turn.sessionID.isEmpty else { return }
        // The first turn a chat gets in the scan after a version bump: the old
        // snapshot's sums for this chat are replaced by what the transcripts say, never
        // added to. Its name is left alone; a surviving `ai-title` overwrites it anyway.
        if rebuiltChats?.insert(turn.sessionID).inserted == true {
            sessionAggs[turn.sessionID] = nil
        }
        var agg = sessionAggs[turn.sessionID]
            ?? SessionAgg(projectSlug: turn.projectSlug, at: turn.timestamp)
        if turn.timestamp < agg.firstAt { agg.firstAt = turn.timestamp }
        if turn.timestamp >= agg.lastAt {
            agg.lastAt = turn.timestamp
            // The chat's project follows its latest turn, the same rule Codex's file
            // uses for the latest `turn_context.cwd`: a chat resumed somewhere else
            // belongs where it is now.
            agg.projectSlug = turn.projectSlug
        }
        agg.add(turn, on: dayStart(for: turn.timestamp), recent: recent)
        sessionAggs[turn.sessionID] = agg
        dirty = true
    }

    /// Moves every turn older than `cutoff` out of `recentTurns`: into its day in
    /// `oldDays` and into its chat's folded tier. If anything moved, every chat's recent
    /// tier is rebuilt from the turns that are left, so each turn is in exactly one tier
    /// (issue #13). `pruneAndFold` calls this with `now − recentWindow`; a test calls
    /// it with a cutoff of its own, so a fold needs no wait.
    func foldTurns(olderThan cutoff: Date) {
        guard recentTurns.contains(where: { $0.timestamp < cutoff }) else { return }
        var kept: [CLITurn] = []
        kept.reserveCapacity(recentTurns.count)
        for t in recentTurns {
            if t.timestamp < cutoff {
                fold(t)
                foldIntoChat(t)
            } else {
                kept.append(t)
            }
        }
        recentTurns = kept
        rebuildRecentIndex()
        rebuildRecentDays()
        dirty = true
    }

    private func pruneAndFold(now: Date) {
        foldTurns(olderThan: now.addingTimeInterval(-recentWindow))
        // A chat's compactions and prompts are kept as long as its turns. Each list is
        // oldest first, so its first entry says whether anything has aged out.
        let eventCutoff = now.addingTimeInterval(-recentWindow)
        if chatCompactions.values.contains(where: { ($0.first ?? .distantFuture) < eventCutoff }) {
            chatCompactions = chatCompactions.compactMapValues { times in
                let kept = times.filter { $0 >= eventCutoff }
                return kept.isEmpty ? nil : kept
            }
            dirty = true
        }
        if chatPrompts.values.contains(where: { ($0.first?.at ?? .distantFuture) < eventCutoff }) {
            chatPrompts = chatPrompts.compactMapValues { prompts in
                let kept = prompts.filter { $0.at >= eventCutoff }
                return kept.isEmpty ? nil : kept
            }
            dirty = true
        }
        let dayCutoff = dayStart(for: now.addingTimeInterval(-dayRetention))
        if oldDays.keys.contains(where: { $0 < dayCutoff }) {
            oldDays = oldDays.filter { $0.key >= dayCutoff }
            dirty = true
        }
        let sessionCutoff = dayStart(for: now.addingTimeInterval(-sessionWindow))
        var sessionsChanged = false
        // A snapshot of the keys: the loop rewrites the dictionary it walks.
        for id in Array(sessionAggs.keys) {
            guard var agg = sessionAggs[id] else { continue }
            if agg.lastAt < sessionCutoff {
                sessionAggs.removeValue(forKey: id)
                titles.removeValue(forKey: id)
                customTitles.removeValue(forKey: id)
                firstPrompts.removeValue(forKey: id)
                sessionsChanged = true
                continue
            }
            let before = (agg.foldedDays.count, agg.recentDays.count, agg.agents.count)
            agg.drop(before: sessionCutoff)
            if (agg.foldedDays.count, agg.recentDays.count, agg.agents.count) != before {
                sessionAggs[id] = agg
                sessionsChanged = true
            }
        }
        // Names whose chat we have never seen a turn for: kept until there are enough of
        // them to be worth sweeping, because the chunk that named the chat can arrive
        // before the chunk that pays for it.
        if titles.count + customTitles.count + firstPrompts.count > titleCap {
            let known = Set(sessionAggs.keys)
            let counts = (titles.count, customTitles.count, firstPrompts.count)
            titles = titles.filter { known.contains($0.key) }
            customTitles = customTitles.filter { known.contains($0.key) }
            firstPrompts = firstPrompts.filter { known.contains($0.key) }
            if (titles.count, customTitles.count, firstPrompts.count) != counts { sessionsChanged = true }
        }
        if sessionsChanged { dirty = true }
    }

    private func dayStart(for date: Date) -> Date {
        dayBins.start(of: date, in: calendar)
    }

    /// FNV-1a over UTF-8: stable across launches (unlike `Hasher`), 8 bytes per
    /// entry instead of a retained id string.
    private static func stableHash(_ s: String) -> UInt64 {
        var h: UInt64 = 0xcbf2_9ce4_8422_2325
        for b in s.utf8 {
            h ^= UInt64(b)
            h = h &* 0x0000_0100_0000_01b3
        }
        return h
    }

    /// `a - b`, for the one case this file has: a turn whose provisional counters were
    /// already added to a chat's sums and now have to be swapped for the real ones.
    /// Both sides come from the same parser and are priced, so the dollars subtract with
    /// the tokens; a side without dollars leaves the difference without them, exactly as
    /// `TokenBreakdown.+` does. Overflow clamps rather than traps — the counters come
    /// out of log files nobody validates.
    private static func minus(_ a: TokenBreakdown, _ b: TokenBreakdown) -> TokenBreakdown {
        var delta = TokenBreakdown(
            input: subtracting(a.input, b.input),
            output: subtracting(a.output, b.output),
            cacheRead: subtracting(a.cacheRead, b.cacheRead),
            cacheWrite5m: subtracting(a.cacheWrite5m, b.cacheWrite5m),
            cacheWrite1h: subtracting(a.cacheWrite1h, b.cacheWrite1h),
            thinking: subtracting(a.thinking, b.thinking)
        )
        if let ac = a.cost, let bc = b.cost {
            delta.cost = TokenCostBreakdown(
                input: ac.input - bc.input,
                output: ac.output - bc.output,
                cacheRead: ac.cacheRead - bc.cacheRead,
                cacheWrite: ac.cacheWrite - bc.cacheWrite
            )
        }
        return delta
    }

    private static func subtracting(_ lhs: Int, _ rhs: Int) -> Int {
        TokenBreakdown.saturatingDifference(lhs, rhs)
    }

    /// Which project a transcript belongs to: the log root's own child directory.
    ///
    /// A main session is `<root>/<slug>/<sessionId>.jsonl`, a sub-agent's is
    /// `<root>/<slug>/<sessionId>/subagents/agent-<id>.jsonl` and a workflow journal one
    /// level deeper again. Taking the file's parent directory — which this did — named
    /// every sub-agent's project "subagents": a row for a project that does not exist,
    /// with spend taken off the project that really paid for it.
    static func projectSlug(for url: URL, root: URL) -> String {
        let rootComponents = root.standardizedFileURL.pathComponents
        let components = url.standardizedFileURL.pathComponents
        guard components.count > rootComponents.count,
              Array(components.prefix(rootComponents.count)) == rootComponents
        else { return url.deletingLastPathComponent().lastPathComponent }
        return components[rootComponents.count]
    }

    // MARK: - File scanning

    private func scanAndIngest(now: Date) {
        filesParsedInLastScan = 0
        guard let enumerator = FileManager.default.enumerator(
            at: rootURL,
            includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else { return }

        let cutoff = now.addingTimeInterval(-mtimeWindow)
        var seenPaths = Set<String>()

        for case let url as URL in enumerator {
            guard url.pathExtension == "jsonl" else { continue }
            let path = url.path
            seenPaths.insert(path)
            let values = try? url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
            // Epoch rather than `.distantPast` for a file whose attributes won't read:
            // both are far outside the window, but only one survives the cache round trip.
            let mtime = Self.markTime(values?.contentModificationDate ?? Date(timeIntervalSince1970: 0))
            let size = UInt64(values?.fileSize ?? 0)

            let start: UInt64
            if let mark = fileMarks[path] {
                // Byte-for-byte what we already read — not opened, on this poll or any
                // relaunch after it. This is the whole point of the cache: 2.3 GB of
                // transcripts costs one `stat` each instead of a full parse.
                if size == mark.size, mtime == mark.mtime { continue }
                // Shorter than what we already consumed: the file was rewritten, so
                // read it from the top. The `seenMessageIDs` dedupe makes the replay free.
                start = size < mark.offset ? 0 : mark.offset
            } else {
                // Nothing written here for a whole year is outside every figure we
                // report; record it consumed rather than reading it.
                if mtime < cutoff {
                    fileMarks[path] = FileMark(offset: size, size: size, mtime: mtime)
                    dirty = true
                    continue
                }
                start = 0
            }

            // Same length, newer timestamp — a touch, or a rewrite of identical bytes.
            // Move the mark on so the next poll can skip it, but don't open anything.
            if size == start {
                fileMarks[path] = FileMark(offset: start, size: size, mtime: mtime)
                dirty = true
                continue
            }

            filesParsedInLastScan += 1
            // One file at a time, drained inside an autorelease pool: the first
            // scan used to buffer every turn from ~1 GB of logs (plus all the
            // JSONSerialization garbage) before deduping, spiking memory past 1 GB.
            autoreleasepool {
                ingest(parseFile(at: url, from: start, size: size, mtime: mtime), now: now)
            }
        }

        // Marks for files the enumerator no longer returns — a deleted project, a
        // cleared session — would otherwise be carried for the life of the process,
        // and now for the life of the cache file too.
        if fileMarks.count > seenPaths.count {
            fileMarks = fileMarks.filter { seenPaths.contains($0.key) }
            dirty = true
        }
    }

    /// `size` and `mtime` are what the file looked like *before* the read: a write that
    /// lands while we parse must leave the mark stale, so the next poll comes back for it.
    private func parseFile(at url: URL, from start: UInt64, size: UInt64, mtime: Date) -> [ParsedRecord] {
        let path = url.path
        guard let handle = try? FileHandle(forReadingFrom: url) else { return [] }
        defer { try? handle.close() }
        do { try handle.seek(toOffset: start) } catch { return [] }
        guard let data = try? handle.readToEnd() else { return [] }

        // Claude Code stores a session at ~/.claude/projects/<project-slug>/<uuid>.jsonl
        // and its sub-agents under <project-slug>/<uuid>/subagents/.
        let projectSlug = Self.projectSlug(for: url, root: rootURL)
        var records: [ParsedRecord] = []
        var pool = StringPool()
        var consumedInChunk = 0
        data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
            guard let base = raw.baseAddress else { return }
            var lineStart = 0
            for i in 0..<raw.count {
                if raw.load(fromByteOffset: i, as: UInt8.self) == 0x0A {
                    if i > lineStart {
                        let line = Data(bytes: base.advanced(by: lineStart), count: i - lineStart)
                        if let record = Self.parseRecord(
                            line, projectSlug: projectSlug, iso: isoFormatter,
                            isoNoFraction: isoFormatterNoFraction, pool: &pool
                        ) {
                            records.append(record)
                        }
                    }
                    lineStart = i + 1
                    consumedInChunk = lineStart
                }
            }
        }
        // Only past the last newline, never to `size`. A poll can land between the
        // write of a line's bytes and its terminator, and marking the whole file
        // consumed skipped that half-written line AND guaranteed it would never be
        // read again — the turn was lost for good. Leaving the offset short makes the
        // next poll re-read the line whole. Unchanged when the chunk holds no newline
        // at all, which is the same situation stretched over more than one poll.
        fileMarks[path] = FileMark(offset: start + UInt64(consumedInChunk), size: size, mtime: mtime)
        dirty = true
        return records
    }

    // MARK: - Reading back chats' compactions and prompts

    /// What a read-back found, by chat id, and which transcripts it finished.
    struct ReadBackChatEvents: Sendable {
        var compactions: [String: [Date]] = [:]
        var prompts: [String: [ChatPrompt]] = [:]
        /// Read as far as asked, or gone: nothing more is owed from them.
        var done: Set<String> = []
    }

    /// Starts reading back the compactions and prompts owed (`chatEventsToReadBack`), once
    /// per launch (spec 2026-10-16 limit analytics § The tab, item 5: a long chat is cut
    /// where it was compacted). About a gigabyte of transcripts on a busy Mac the first
    /// time, so it runs on a detached task at utility priority, and the poll that started
    /// it does not wait. It reads events only: no turn is read twice, so the dedupe of
    /// message ids is not leaned on, nor emptied under it. What it owes stays owed, and
    /// saved, until it has been read.
    private func startChatEventsReadBack(now: Date) {
        guard !chatEventsToReadBack.isEmpty, chatEventsReadBack == nil else { return }
        let files = chatEventsToReadBack
        let cutoff = now.addingTimeInterval(-recentWindow)
        chatEventsReadBack = Task.detached(priority: .utility) { [self] in
            let found = Self.chatEvents(inTranscripts: files, since: cutoff)
            await self.keepReadBack(found, since: cutoff)
        }
    }

    /// Adds what a read-back found to what the scans since have kept, each event once, and
    /// strikes the transcripts it finished from what is owed. One it could not open or
    /// read stays owed, for a later launch. `cutoff` is the horizon it was read for; an event
    /// that crossed it meanwhile goes with the next refresh's prune.
    private func keepReadBack(_ found: ReadBackChatEvents, since cutoff: Date) {
        for (chat, times) in found.compactions {
            for time in times where time >= cutoff {
                chatCompactions[chat, default: []].insertKeepingOrder(time)
            }
        }
        for (chat, typed) in found.prompts {
            for prompt in typed where prompt.at >= cutoff {
                chatPrompts[chat, default: []].insertKeepingOrder(prompt)
            }
        }
        for path in found.done {
            chatEventsToReadBack[path] = nil
        }
        dirty = true
    }

    /// The compactions and human prompts in the first `offset` bytes of each transcript,
    /// from `cutoff` on. Only the lines that name a `compact_boundary` or a human `origin`
    /// are parsed (`parseRecord`), and only those two records are kept: never a turn. A
    /// transcript that is gone is done; one that cannot be opened or read is not.
    private static func chatEvents(
        inTranscripts files: [String: UInt64], since cutoff: Date
    ) -> ReadBackChatEvents {
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let plain = ISO8601DateFormatter()
        plain.formatOptions = [.withInternetDateTime]
        let markers = [Data("compact_boundary".utf8), Data("\"human\"".utf8)]
        var found = ReadBackChatEvents()
        for (path, offset) in files {
            autoreleasepool {
                guard FileManager.default.fileExists(atPath: path) else {
                    found.done.insert(path)
                    return
                }
                guard let handle = FileHandle(forReadingAtPath: path) else { return }
                defer { try? handle.close() }
                let data: Data
                do {
                    data = try handle.read(upToCount: Int(offset)) ?? Data()
                } catch {
                    return
                }
                found.done.insert(path)
                // The lines that hold a marker, each once.
                var lines = Set<Range<Int>>()
                for marker in markers {
                    var from = data.startIndex
                    while from < data.endIndex, let hit = data.range(of: marker, in: from..<data.endIndex) {
                        let start = data[..<hit.lowerBound].lastIndex(of: 0x0A).map { $0 + 1 } ?? data.startIndex
                        let end = data[hit.upperBound...].firstIndex(of: 0x0A) ?? data.endIndex
                        lines.insert(start..<end)
                        from = end
                    }
                }
                var pool = StringPool()
                for line in lines {
                    switch parseRecord(Data(data[line]), projectSlug: "", iso: iso, isoNoFraction: plain, pool: &pool) {
                    case .compaction(let chat, let at) where at >= cutoff:
                        found.compactions[chat, default: []].insertKeepingOrder(TurnCostLog.eventTime(at))
                    case .prompt(let chat, let text, let at?) where at >= cutoff:
                        found.prompts[chat, default: []].insertKeepingOrder(
                            ChatPrompt(at: TurnCostLog.eventTime(at), text: text)
                        )
                    default:
                        break
                    }
                }
            }
        }
        return found
    }

    // MARK: - The on-disk cache

    /// Whether `path` is a sub-agent's transcript: Claude Code writes those under
    /// `<project>/<session>/subagents/`.
    private static func isSubAgentTranscript(_ path: String) -> Bool {
        URL(fileURLWithPath: path).deletingLastPathComponent().lastPathComponent == "subagents"
    }

    /// Whole seconds — see `FileMark.mtime`.
    private static func markTime(_ date: Date) -> Date {
        Date(timeIntervalSince1970: date.timeIntervalSince1970.rounded(.down))
    }

    /// Restores the last run's state, once, before the first scan. Any problem at all —
    /// no file, unreadable, written by another build or for another log root — just
    /// leaves the aggregator cold, which costs time and never correctness. A snapshot
    /// of `convertibleVersion` is converted and restored like a current one (see
    /// `cacheVersion` 8); one of `foldedDaysCarryOverVersions` keeps its day totals and
    /// chats and has the logs read again (`carryOver`).
    private func loadCache(now: Date) {
        guard !initialized, let cacheURL else { return }
        guard let data = try? Data(contentsOf: cacheURL) else { return }
        let snapshot: CostCacheSnapshot
        do {
            snapshot = try decoder.decode(CostCacheSnapshot.self, from: data)
        } catch {
            NSLog("[UT] cost cache unreadable, rebuilding from the logs")
            return
        }
        guard snapshot.root == rootURL.path else {
            NSLog("[UT] cost cache is for another log root, ignoring")
            return
        }
        var sessions = snapshot.sessions
        switch snapshot.version {
        case Self.cacheVersion:
            break
        case Self.convertibleVersion:
            // A v7 chat's saved days hold both tiers: its recent turns come back out of
            // them here, on the saved keys, before `rebinChats` re-keys anything. This
            // never fails (`SessionAgg.subtractingRecentTurns`).
            sessions = Self.convertingV7(snapshot.sessions, recentTurns: snapshot.recentTurns)
            // Saved at the current version even when there is no chat to re-bin.
            dirty = true
        case let version where Self.foldedDaysCarryOverVersions.contains(version):
            carryOver(snapshot)
            return
        default:
            NSLog("[UT] cost cache is for another version, ignoring")
            return
        }
        fileMarks = snapshot.fileMarks
        recentTurns = snapshot.recentTurns
        // Without this the ids restored into `seenMessageIDs` would be known but
        // unreachable, and a final record arriving after a relaunch would be dropped
        // instead of replacing its provisional turn.
        rebuildRecentIndex()
        oldDays = Self.dayTotals(from: snapshot.oldDays, calendar: calendar)
        seenMessageIDs = Set(snapshot.seenMessageIDs)
        sessionAggs = sessions
        restoreNames(from: snapshot)
        chatCompactions = snapshot.compactions ?? [:]
        chatPrompts = snapshot.prompts ?? [:]
        // What is owed a read-back of its compactions and prompts, as far as its turns were
        // read. A snapshot from before chats' events were kept owes the main transcripts
        // written within the turns' horizon (a sub-agent's transcript holds neither event,
        // an older one nothing inside the horizon); a later one owes what it saved as
        // owed, less any transcript whose mark is gone with its file. No mark changes: no
        // turn is read again.
        if snapshot.compactions == nil || snapshot.prompts == nil {
            let horizon = Self.markTime(now.addingTimeInterval(-recentWindow))
            for (path, mark) in fileMarks
            where mark.offset > 0 && mark.mtime >= horizon && !Self.isSubAgentTranscript(path) {
                chatEventsToReadBack[path] = mark.offset
            }
        } else if let pending = snapshot.chatEventsPending {
            chatEventsToReadBack = pending.filter { fileMarks[$0.key] != nil }
        }
        // After `recentTurns`: every chat's recent tier is rebuilt from the turns just
        // restored, in this run's calendar — the days Activity recomputes from the same
        // turns — and its folded tier re-keyed by the midpoint rule (issue #13).
        rebinChats()
        NSLog(
            "[UT] cost cache restored (v%ld): %ld files, %ld recent turns, %ld chats",
            snapshot.version, fileMarks.count, recentTurns.count, sessionAggs.count
        )
    }

    /// A v7 snapshot's chats in the v8 shape: each chat's saved days minus its turns in
    /// `recentTurns` (`SessionAgg.subtractingRecentTurns`), the turns grouped by chat
    /// once. A recent turn whose chat the snapshot no longer holds has nothing to leave
    /// and is passed over.
    private static func convertingV7(
        _ sessions: [String: SessionAgg], recentTurns: [CLITurn]
    ) -> [String: SessionAgg] {
        var turnsByChat: [String: [CLITurn]] = [:]
        for turn in recentTurns where !turn.sessionID.isEmpty {
            turnsByChat[turn.sessionID, default: []].append(turn)
        }
        var converted: [String: SessionAgg] = [:]
        converted.reserveCapacity(sessions.count)
        for (id, agg) in sessions {
            converted[id] = agg.subtractingRecentTurns(turnsByChat[id] ?? [])
        }
        return converted
    }

    /// The names a snapshot kept. Cleaned here too: a version before 4.5 saved the generated ones as
    /// the log wrote them, and the file says nothing of the rule either kind was saved under.
    private func restoreNames(from snapshot: CostCacheSnapshot) {
        titles = snapshot.titles.compactMapValues { SessionTitle.clean($0) }
        customTitles = (snapshot.customTitles ?? [:]).compactMapValues { SessionTitle.clean($0) }
        firstPrompts = snapshot.firstPrompts
    }

    /// The v6 path; a v7 snapshot is converted instead. The day totals and
    /// the chats are what this keeps: most of them come from transcripts Claude Code has
    /// deleted since, and nothing else can recount them. Every chat day decodes as a
    /// folded sum — with the recent turns dropped, nothing could rebuild a recent tier.
    /// Marks, recent turns and ids go, so the first scan reads every transcript again,
    /// and `rebuiltDays` / `rebuiltChats` have it replace — not add to — each day and
    /// each chat it reaches.
    private func carryOver(_ snapshot: CostCacheSnapshot) {
        oldDays = Self.dayTotals(from: snapshot.oldDays, calendar: calendar)
        sessionAggs = snapshot.sessions
        restoreNames(from: snapshot)
        rebuiltDays = []
        rebuiltChats = []
        rebinChats()
        dirty = true
        NSLog(
            "[UT] cost cache v%ld: keeping %ld days and %ld chats, re-reading the logs",
            snapshot.version, oldDays.count, sessionAggs.count
        )
    }

    /// Last one wins rather than merged: a day repeated in a hand-edited file is
    /// corruption, and counting it twice would be worse than dropping half of it. Each
    /// day is re-keyed to this run's calendar (`DayRekey.midpoint`), so a cache saved in
    /// another time zone keeps its dates.
    /// Two saved entries can name one civil date: a day folded before and after a
    /// time-zone change in the same run carries two midnights. They add up; a second
    /// entry that replaced the first would lose a day's worth of turns on every load.
    static func dayTotals(from entries: [DayEntry], calendar: Calendar) -> [Date: DayAgg] {
        var days: [Date: DayAgg] = [:]
        for entry in entries {
            let key = DayRekey.midpoint(entry.day, calendar: calendar)
            var agg = days[key] ?? DayAgg()
            agg.cost += entry.cost
            agg.tokens = TokenBreakdown.saturating(agg.tokens, entry.tokens)
            agg.breakdown += entry.breakdown
            agg.turns += entry.turns
            for (family, cost) in entry.byFamily { agg.byFamily[family, default: 0] += cost }
            days[key] = agg
        }
        return days
    }

    /// Nothing to write, or written too recently to be worth the tens of MB again.
    private func saveIfDue() {
        guard dirty else { return }
        if let lastSavedAt, Date().timeIntervalSince(lastSavedAt) < saveInterval { return }
        save()
    }

    /// The timestamp moves even when the write fails, so a cache we can't write —
    /// a full disk, a revoked sandbox — is retried on the same interval rather than
    /// on every poll.
    private func save() {
        lastSavedAt = Date()
        if saveCache() { dirty = false }
    }

    @discardableResult
    private func saveCache() -> Bool {
        guard let cacheURL else { return true }
        let snapshot = CostCacheSnapshot(
            version: Self.cacheVersion,
            root: rootURL.path,
            savedAt: Date(),
            fileMarks: fileMarks,
            recentTurns: recentTurns,
            oldDays: oldDays.map {
                DayEntry(day: $0.key, cost: $0.value.cost, tokens: $0.value.tokens,
                         breakdown: $0.value.breakdown, turns: $0.value.turns,
                         byFamily: $0.value.byFamily)
            },
            seenMessageIDs: Array(seenMessageIDs),
            sessions: sessionAggs,
            titles: titles,
            firstPrompts: firstPrompts,
            compactions: chatCompactions,
            prompts: chatPrompts,
            customTitles: customTitles,
            chatEventsPending: chatEventsToReadBack.isEmpty ? nil : chatEventsToReadBack
        )
        do {
            let data = try encoder.encode(snapshot)
            try FileManager.default.createDirectory(
                at: cacheURL.deletingLastPathComponent(), withIntermediateDirectories: true
            )
            try data.write(to: cacheURL, options: [.atomic])
            return true
        } catch {
            NSLog("[UT] cost cache write failed: %@", String(describing: error))
            return false
        }
    }

    /// One log line → what it says, as a pure function of the bytes: `static` and
    /// formatter-injected so a test can read a record's identity straight out of a line
    /// copied from a real transcript, with no actor and no log root.
    static func parseRecord(
        _ data: Data,
        projectSlug: String,
        iso: ISO8601DateFormatter,
        isoNoFraction: ISO8601DateFormatter,
        pool: inout StringPool
    ) -> ParsedRecord? {
        guard let any = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let type = any["type"] as? String else { return nil }
        switch type {
        case "assistant":
            return parseTurn(
                any, projectSlug: projectSlug, iso: iso, isoNoFraction: isoNoFraction, pool: &pool
            ).map(ParsedRecord.turn)
        case "custom-title":
            guard let sessionID = any["sessionId"] as? String, !sessionID.isEmpty,
                  let title = SessionTitle.clean(any["customTitle"] as? String)
            else { return nil }
            return .customTitle(sessionID: pool.intern(sessionID), title: title)

        case "ai-title":
            guard let sessionID = any["sessionId"] as? String, !sessionID.isEmpty,
                  let title = SessionTitle.clean(any["aiTitle"] as? String)
            else { return nil }
            return .title(sessionID: pool.intern(sessionID), title: title)
        case "user":
            // Only the user's own prompt names a chat. Everything else Claude Code
            // writes as `type: user` — tool results, the `<local-command-caveat>` meta
            // records, task notifications, a sub-agent's brief — carries no `origin` or
            // another kind, and would name the chat after the tool's own plumbing.
            // `promptSource` is deliberately not part of this: a session driven through
            // the SDK says `sdk` on a prompt the user really typed.
            guard (any["origin"] as? [String: Any])?["kind"] as? String == "human",
                  (any["isSidechain"] as? Bool) != true,
                  let sessionID = any["sessionId"] as? String, !sessionID.isEmpty,
                  let message = any["message"] as? [String: Any],
                  let text = SessionTitle.firstPrompt(from: message["content"])
            else { return nil }
            return .prompt(
                sessionID: pool.intern(sessionID), text: text,
                at: timestamp(of: any, iso: iso, isoNoFraction: isoNoFraction)
            )
        case "system":
            // A compaction of the chat's own context. A sub-agent's (`isSidechain`) is the
            // agent's context, not the chat's.
            guard any["subtype"] as? String == "compact_boundary",
                  (any["isSidechain"] as? Bool) != true,
                  let sessionID = any["sessionId"] as? String, !sessionID.isEmpty,
                  let at = timestamp(of: any, iso: iso, isoNoFraction: isoNoFraction)
            else { return nil }
            return .compaction(sessionID: pool.intern(sessionID), at: at)
        default:
            return nil
        }
    }

    /// A record's `timestamp`: with fractions, as Claude Code writes it, else plain ISO
    /// 8601. nil when it does not read.
    private static func timestamp(
        of any: [String: Any], iso: ISO8601DateFormatter, isoNoFraction: ISO8601DateFormatter
    ) -> Date? {
        guard let text = any["timestamp"] as? String else { return nil }
        return iso.date(from: text) ?? isoNoFraction.date(from: text)
    }

    /// A turn's counter: 0 when it is absent, is no whole number, or is below zero. A negative
    /// count is a damaged line's, and it would price negative dollars.
    private static func tokenCount(_ value: Any?) -> Int {
        max(0, (value as? Int) ?? 0)
    }

    private static func parseTurn(
        _ any: [String: Any],
        projectSlug: String,
        iso: ISO8601DateFormatter,
        isoNoFraction: ISO8601DateFormatter,
        pool: inout StringPool
    ) -> CLITurn? {
        guard let message = any["message"] as? [String: Any] else { return nil }
        guard let usage = message["usage"] as? [String: Any] else { return nil }

        let model = (message["model"] as? String) ?? "unknown"
        let msgID = (message["id"] as? String) ?? ""
        let input = tokenCount(usage["input_tokens"])
        let output = tokenCount(usage["output_tokens"])
        let cacheRead = tokenCount(usage["cache_read_input_tokens"])
        var c5: Int = 0
        var c1h: Int = 0
        if let cc = usage["cache_creation"] as? [String: Any] {
            // The TTL object is the authoritative split, and the aggregate beside it in
            // the same line restates the sum — reading both would double the write.
            c5 = tokenCount(cc["ephemeral_5m_input_tokens"])
            c1h = tokenCount(cc["ephemeral_1h_input_tokens"])
        } else {
            // No TTL object: the tokens were written and charged, but nothing says at
            // which tier. Billing them as 5-minute writes is the conservative reading —
            // it is the tier Claude Code uses unless a caller opts into the 1-hour cache,
            // and the cheaper of the two rates, so an unknown TTL never inflates the
            // bill. Dropping them, which is what this did, lost real spend outright.
            c5 = tokenCount(usage["cache_creation_input_tokens"])
        }

        // New in the logs; absent in everything written before it, hence the default.
        let thinking = tokenCount((usage["output_tokens_details"] as? [String: Any])?["thinking_tokens"])

        let tsStr = (any["timestamp"] as? String) ?? ""
        // A line we can't date must be dropped, not billed as "now": the old
        // `?? Date()` put a turn from an unparseable line into today's spend and into
        // whatever rate window happens to be open, which is the one place a wrong
        // answer is worse than no answer. Fractions first (what Claude Code writes),
        // then plain ISO8601 for a writer that stops emitting them.
        guard let ts = iso.date(from: tsStr) ?? isoNoFraction.date(from: tsStr)
        else { return nil }
        // Older logs may lack a message id — fall back to a content identity so exact
        // duplicate lines still dedupe. `thinking` is part of that identity: two
        // otherwise identical turns that reasoned differently are two turns.
        //
        // The counts are in the key, so the provisional and final records of one id-less
        // response are two identities and both count — deliberately: with no id there is
        // nothing to tie them together, and treating a bigger-output line as an update of
        // a smaller one would silently merge two genuinely distinct turns. Only builds
        // old enough to omit the id are affected, and they are the ones that logged a
        // single line per response.
        let id = msgID.isEmpty
            ? "\(tsStr)|\(model)|\(input)|\(output)|\(cacheRead)|\(c5)|\(c1h)|\(thinking)"
            : msgID

        let pricing = ModelPricing.lookup(for: model)
        return CLITurn(
            id: id,
            timestamp: ts,
            model: model,
            tokens: TokenBreakdown(
                input: input,
                output: output,
                cacheRead: cacheRead,
                cacheWrite5m: c5,
                cacheWrite1h: c1h,
                thinking: thinking
            ).priced(with: pricing.price),
            projectSlug: projectSlug,
            // The record's own fields, never the file name: a sub-agent transcript is
            // named after the agent, and nothing but the record says which chat it
            // belongs to or what kind of agent wrote it.
            sessionID: pool.intern((any["sessionId"] as? String) ?? ""),
            agentID: (any["agentId"] as? String).map { pool.intern($0) },
            agentKind: (any["attributionAgent"] as? String).map { pool.intern($0) },
            effort: (any["effort"] as? String).map { pool.intern($0) },
            pricedByFallback: pricing.isFallback
        )
    }
}
