import XCTest
@testable import Omelette

/// Spec 2026-12-23 backlog closure § P9, A token sum never traps: whatever counts a local log
/// holds, every sum of them stops at `Int.max` instead of stopping the app, in the four
/// aggregators and in what they hand on. A huge count stays a huge count: no ceiling, no line
/// skipped.
///
/// Without the fix the arithmetic traps, so the red run of every test here but vibe's is the test
/// host stopping ("Crash: …"), not a failed assertion. vibe's sums saturated already: its test
/// keeps them so.
///
/// Each log is written under a per-test temp root, in the shape its CLI writes.
final class TokenSumTests: XCTestCase {
    private var root: URL!
    /// 2026-09-06 12:00 UTC, a Sunday, for the readers that take a moment (Claude, vibe) and for
    /// the pure rules.
    private let fixed = Date(timeIntervalSince1970: 1_788_696_000)
    /// For Codex and Grok, whose refresh reads the clock itself: at least an hour into the UTC
    /// day, so a turn a few minutes back is today's.
    private lazy var clock: Date = {
        let real = Date()
        return max(real, utc.startOfDay(for: real).addingTimeInterval(3_600))
    }()
    private let utc: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        calendar.locale = Locale(identifier: "en_US_POSIX")
        return calendar
    }()

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("TokenSumTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    // MARK: - Helpers

    private func write(_ lines: [String], to path: String) throws {
        let url = root.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try (lines.joined(separator: "\n") + "\n").write(to: url, atomically: true, encoding: .utf8)
    }

    /// Two turns of `Int.max` tokens each, today, on one model in one project: every sum the
    /// dashboard, the popover and `status.json` read is `Int.max`.
    private func assertBothTurnsSaturate(
        _ b: CLIBreakdown, _ window: WindowUsage, file: StaticString = #filePath, line: UInt = #line
    ) {
        XCTAssertEqual(b.todayTurns, 2, file: file, line: line)
        XCTAssertEqual(b.todayTokens, Int.max, file: file, line: line)
        XCTAssertEqual(b.todayTokenBreakdown.total, Int.max, file: file, line: line)
        XCTAssertEqual(b.byModelToday.map { $0.tokens }, [Int.max], "by model", file: file, line: line)
        XCTAssertEqual(b.daily.map(\.totalTokens), [Int.max], "by day", file: file, line: line)
        XCTAssertEqual(b.projectsWeek.map(\.totalTokens), [Int.max], file: file, line: line)
        XCTAssertEqual(b.projectsMonth.map(\.totalTokens), [Int.max], file: file, line: line)
        XCTAssertEqual(StatusCosts.entry(b).todayTokens, Int.max, "what status.json carries", file: file, line: line)
        XCTAssertEqual(window.tokens, Int.max, file: file, line: line)
        XCTAssertEqual(window.projects.map(\.totalTokens), [Int.max], file: file, line: line)
        XCTAssertEqual(window.models.map { $0.tokens }, [Int.max], file: file, line: line)
    }

    // MARK: - Grok

    private func grokLine(_ event: String, secondsAgo: Double, usage: String) -> String {
        let seconds = Int(clock.addingTimeInterval(-secondsAgo).timeIntervalSince1970)
        return """
        {"timestamp":\(seconds),"method":"_x.ai/session/update","params":{"sessionId":"s-1",\
        "update":{"sessionUpdate":"turn_completed","usage":{\(usage)}},"_meta":{"eventId":"\(event)"}}}
        """
    }

    private func grok(_ lines: [String]) async throws -> GrokUsageAggregator {
        try write(lines, to: "%2Ftmp%2FGrok%20Fixtures%2Falpha/session-uuid/updates.jsonl")
        let aggregator = GrokUsageAggregator(rootURL: root, calendar: utc)
        await aggregator.refresh()
        return aggregator
    }

    /// Without the fix: `input + output` stops the host in `rawUsage(model:from:)`.
    func testAGrokTurnOfTwoHugeCountersAndNoTotalIsCounted() async throws {
        let aggregator = try await grok([
            grokLine("huge", secondsAgo: 60, usage: #""inputTokens":1e308,"outputTokens":1e308"#),
        ])
        let b = await aggregator.breakdown(now: clock)
        XCTAssertEqual(b.todayTurns, 1)
        XCTAssertEqual(b.todayTokens, Int.max)
    }

    /// Without the fix: the turn's sum of its models stops the host in `parseLine`.
    func testAGrokTurnsModelsAddUpToAHugeCount() async throws {
        let models = #""modelUsage":{"grok-4.6-build":{"totalTokens":1e308},"grok-4.6-mini":{"totalTokens":1e308}}"#
        let aggregator = try await grok([grokLine("models", secondsAgo: 60, usage: models)])
        let b = await aggregator.breakdown(now: clock)
        XCTAssertEqual(b.todayTokens, Int.max)
    }

    /// Without the fix: the unpriced rows' sum stops the host in `resolveCosts`.
    func testAGrokTurnsDollarsAreSplitAmongModelsOfHugeCounts() async throws {
        let models = #""costUsdTicks":20000000000,"totalTokens":5,"#
            + #""modelUsage":{"grok-4.6-build":{"totalTokens":1e308},"grok-4.6-mini":{"totalTokens":1e308}}"#
        let aggregator = try await grok([grokLine("split", secondsAgo: 60, usage: models)])
        let b = await aggregator.breakdown(now: clock)
        XCTAssertEqual(b.todayTurns, 1)
        XCTAssertEqual(b.todayCost, 2, accuracy: 1e-9, "the rows' shares add up to the turn's own dollars")
    }

    /// Without the fix: `breakdown(now:)` stops the host at the second turn.
    func testTwoGrokTurnsOfTheLargestCountSaturateEverySum() async throws {
        let counters = #""inputTokens":9223372036854775807,"outputTokens":0,"totalTokens":9223372036854775807"#
        let usage = counters + #","modelUsage":{"grok-4.6-build":{\#(counters)}}"#
        let aggregator = try await grok([
            grokLine("one", secondsAgo: 120, usage: usage), grokLine("two", secondsAgo: 60, usage: usage),
        ])
        assertBothTurnsSaturate(
            await aggregator.breakdown(now: clock),
            await aggregator.usage(from: clock.addingTimeInterval(-3_600), to: clock)
        )
    }

    /// Without the fix: the day a turn folds into stops the host in `fold`.
    func testTwoOldGrokTurnsOfTheLargestCountFoldIntoOneDay() async throws {
        let usage = #""inputTokens":9223372036854775807,"outputTokens":0,"totalTokens":9223372036854775807"#
        let aggregator = try await grok([
            grokLine("one", secondsAgo: 40 * 86_400 + 120, usage: usage),
            grokLine("two", secondsAgo: 40 * 86_400 + 60, usage: usage),
        ])
        let b = await aggregator.breakdown(now: clock)
        XCTAssertEqual(b.daily.map(\.turns), [2])
        XCTAssertEqual(b.daily.map(\.totalTokens), [Int.max])
    }

    // MARK: - Claude

    /// One assistant line, as Claude Code writes it, `input` tokens of fresh input.
    private func claudeLine(_ id: String, at date: Date, input: Int) -> String {
        """
        {"type":"assistant","timestamp":"\(CodexRollout.stamp(date))","sessionId":"chat-1",\
        "message":{"id":"\(id)","model":"claude-sonnet-4-5",\
        "usage":{"input_tokens":\(input),"output_tokens":0,"cache_read_input_tokens":0,\
        "cache_creation":{"ephemeral_5m_input_tokens":0,"ephemeral_1h_input_tokens":0}}}}
        """
    }

    private func claude(_ lines: [String]) async throws -> JSONLAggregator {
        try write(lines, to: "-Users-tester-Projects-alpha/session.jsonl")
        let aggregator = JSONLAggregator(rootURL: root, cacheURL: nil, calendar: utc)
        await aggregator.refresh(now: fixed)
        return aggregator
    }

    /// Without the fix: `breakdown(now:)` stops the host at the second turn.
    func testTwoClaudeTurnsOfTheLargestCountSaturateEverySum() async throws {
        let aggregator = try await claude([
            claudeLine("msg_1", at: fixed.addingTimeInterval(-120), input: .max),
            claudeLine("msg_2", at: fixed.addingTimeInterval(-60), input: .max),
        ])
        assertBothTurnsSaturate(
            await aggregator.breakdown(now: fixed),
            await aggregator.usage(from: fixed.addingTimeInterval(-3_600), to: fixed)
        )
        let chats = await aggregator.sessions(from: fixed.addingTimeInterval(-3_600), to: fixed)
        XCTAssertEqual(chats.map(\.tokens.total), [Int.max])
    }

    /// Without the fix: the day a turn folds into stops the host in `fold`.
    func testTwoOldClaudeTurnsOfTheLargestCountFoldIntoOneDay() async throws {
        let old = fixed.addingTimeInterval(-40 * 86_400)
        let aggregator = try await claude([
            claudeLine("msg_1", at: old, input: .max),
            claudeLine("msg_2", at: old.addingTimeInterval(60), input: .max),
        ])
        let b = await aggregator.breakdown(now: fixed)
        XCTAssertEqual(b.daily.map(\.turns), [2])
        XCTAssertEqual(b.daily.map(\.totalTokens), [Int.max])
    }

    /// Without the fix: two saved entries of one date stop the host in `dayTotals(from:calendar:)`.
    func testTwoSavedEntriesOfOneClaudeDaySaturate() throws {
        let day = utc.startOfDay(for: fixed)
        let entry = JSONLAggregator.DayEntry(
            day: day, cost: 1, tokens: .max, breakdown: TokenBreakdown(input: .max), turns: 1, byFamily: [:]
        )
        let days = JSONLAggregator.dayTotals(from: [entry, entry], calendar: utc)
        XCTAssertEqual(try XCTUnwrap(days[day]).tokens, Int.max)
    }

    // MARK: - Codex

    private let codexThread = "01a0771c-8238-75f0-bb53-0191ef8f612e"

    private func codex(_ lines: [String], openedSecondsAgo opened: Double = 900) async throws -> CodexUsageAggregator {
        let tree = try CodexTree(under: root)
        let at = clock.addingTimeInterval(-opened)
        try tree.writeRollout([
            CodexRollout.sessionMeta(sessionID: codexThread, cwd: "/tmp/Codex Fixtures/alpha", at: at),
            CodexRollout.turnContext(model: "gpt-5.6-terra", cwd: "/tmp/Codex Fixtures/alpha", at: at),
        ] + lines, named: "rollout-a-\(codexThread).jsonl")
        let aggregator = tree.aggregator(calendar: utc)
        await aggregator.refresh()
        return aggregator
    }

    /// One response's record. Written out rather than through `CodexRollout.record`, which adds
    /// the counters up.
    private func codexRecord(_ id: String, secondsAgo: Double, usage: String) -> String {
        """
        {"timestamp":"\(CodexRollout.stamp(clock.addingTimeInterval(-secondsAgo)))","ordinal":13,\
        "type":"token_usage_record","payload":{"thread_id":"\(codexThread)","session_id":"\(codexThread)",\
        "response_id":"\(id)","usage":{\(usage)}}}
        """
    }

    /// One reading of the cumulative counter, written out for the same reason.
    private func codexCount(secondsAgo: Double, total: String) -> String {
        """
        {"timestamp":"\(CodexRollout.stamp(clock.addingTimeInterval(-secondsAgo)))","ordinal":18,\
        "type":"event_msg","payload":{"type":"token_count","info":{"total_token_usage":{\(total)}}}}
        """
    }

    /// Without the fix: `breakdown(now:)` stops the host at the second response.
    func testTwoCodexTurnsOfTheLargestCountSaturateEverySum() async throws {
        let usage = #""input_tokens":9223372036854775807,"cached_input_tokens":0,"output_tokens":0"#
        let aggregator = try await codex([
            codexRecord("resp_1", secondsAgo: 120, usage: usage), codexRecord("resp_2", secondsAgo: 60, usage: usage),
        ])
        assertBothTurnsSaturate(
            await aggregator.breakdown(now: clock),
            await aggregator.usage(from: clock.addingTimeInterval(-3_600), to: clock)
        )
        let chats = await aggregator.sessions(from: clock.addingTimeInterval(-3_600), to: clock)
        XCTAssertEqual(chats.map(\.tokens.total), [Int.max])
    }

    /// Without the fix: the day a turn folds into stops the host in `fold`.
    func testTwoOldCodexTurnsOfTheLargestCountFoldIntoOneDay() async throws {
        let usage = #""input_tokens":9223372036854775807,"cached_input_tokens":0,"output_tokens":0"#
        let old: Double = 40 * 86_400
        let aggregator = try await codex([
            codexRecord("resp_1", secondsAgo: old + 120, usage: usage),
            codexRecord("resp_2", secondsAgo: old + 60, usage: usage),
        ], openedSecondsAgo: old + 180)
        let b = await aggregator.breakdown(now: clock)
        XCTAssertEqual(b.daily.map(\.turns), [2])
        XCTAssertEqual(b.daily.map(\.totalTokens), [Int.max])
    }

    /// Fresh input is the input less two counters, each as large as an `Int` holds. Without the
    /// fix the second subtraction stops the host, in `recordTurn` and in the counter's path alike.
    func testACodexTurnWhoseCachedAndWrittenCountersAreHugeHasNoFreshInput() async throws {
        let counters = #""input_tokens":5,"cached_input_tokens":1e308,"cache_write_input_tokens":1e308,"output_tokens":7"#
        for line in [
            codexRecord("resp_1", secondsAgo: 60, usage: counters), codexCount(secondsAgo: 60, total: counters),
        ] {
            let aggregator = try await codex([line])
            let b = await aggregator.breakdown(now: clock)
            XCTAssertEqual(b.todayTurns, 1)
            XCTAssertEqual(b.todayTokenBreakdown.input, 0)
            XCTAssertEqual(b.todayTokenBreakdown.output, 7)
            XCTAssertEqual(b.todayTokens, Int.max)
        }
    }

    /// Without the fix: the difference to a reading far below zero stops the host in `parseLine`.
    func testACodexCounterFarBelowZeroReadsAsZeroAndTheNextReadingCountsWhole() async throws {
        let aggregator = try await codex([
            codexCount(secondsAgo: 120, total: #""input_tokens":-1e308,"cached_input_tokens":0,"output_tokens":3"#),
            codexCount(secondsAgo: 60, total: #""input_tokens":100,"cached_input_tokens":0,"output_tokens":10"#),
        ])
        let b = await aggregator.breakdown(now: clock)
        XCTAssertEqual(b.todayTokenBreakdown.input, 100)
        XCTAssertEqual(b.todayTokenBreakdown.output, 10)
        XCTAssertEqual(b.todayTokens, 110)
    }

    // MARK: - vibe

    /// Green before the fix too: vibe's sums have saturated since they were written.
    func testTwoVibeStepsOfTheLargestCountSaturateEverySum() async throws {
        for (id, secondsAgo) in [("00000000-0000-4000-8000-000000000911", 120.0), ("00000000-0000-4000-8000-000000000912", 60)] {
            let ms = Int64(fixed.addingTimeInterval(-secondsAgo).timeIntervalSince1970 * 1_000)
            var session = VibeFixture.Session(
                id: id, createdMs: ms, currentGeneration: 1, generations: [1: (nil, ms)], journals: [:]
            )
            session.journals = [1: [VibeFixture.envelope(
                session, sequence: 3, usage: VibeFixture.Usage(input: .max, cached: 0, output: 0), ms: ms
            )]]
            try VibeFixture.write(session, under: root)
        }
        let aggregator = VibeUsageAggregator(rootURL: root, ledgerURL: nil, calendar: utc)
        await aggregator.refresh(now: fixed)
        assertBothTurnsSaturate(
            await aggregator.breakdown(now: fixed),
            await aggregator.usage(from: fixed.addingTimeInterval(-3_600), to: fixed)
        )
        let chats = await aggregator.sessions(from: fixed.addingTimeInterval(-3_600), to: fixed)
        XCTAssertEqual(chats.map(\.tokens.total), [Int.max, Int.max])
    }

    // MARK: - What the aggregators hand on

    /// Without the fix: the context's sum stops the host in `cacheHitShare`.
    func testTheCacheShareOfAHugeContextIsAShare() throws {
        let share = try XCTUnwrap(TokenBreakdown(input: .max, cacheRead: .max, cacheWrite5m: .max).cacheHitShare)
        XCTAssertEqual(share, 1, accuracy: 1e-9, "Int.max of a sum that stopped at Int.max")
    }

    /// Without the fix: two rows landing on one date stop the host in `dailiesByDay`.
    func testTwoRowsOfOneDateSaturateInTheActivityGrid() {
        let row = CLIDailySummary(
            day: utc.startOfDay(for: fixed), totalCost: 1, totalTokens: .max,
            tokens: TokenBreakdown(input: .max), turns: 1, byFamily: [:]
        )
        XCTAssertEqual(GridCache.dailiesByDay([row, row], calendar: utc).map(\.totalTokens), [Int.max])
    }

    /// The Limits tab splits a half hour with no dollars by tokens. Without the fix the host stops
    /// where a chat's tokens add up, and again where the chats' do.
    func testAHalfHourOfHugeCountsIsSplitBetweenItsChats() {
        let window = LimitWindow(start: fixed, end: fixed.addingTimeInterval(3 * 3_600))
        let turns = [("chat-a", 60.0), ("chat-a", 120), ("chat-b", 180), ("chat-b", 240)].map { chat, seconds in
            Fixture.turnCost(at: fixed.addingTimeInterval(seconds), chat: chat, cost: 0, tokens: .max)
        }
        let share = LimitShareRules.share(
            window: window, series: [LimitReading(time: fixed.addingTimeInterval(600), percent: 8)],
            log: TurnCostLog(turns: turns)
        )
        XCTAssertEqual(share.tokens, Int.max)
        XCTAssertEqual(share.chats.map(\.tokens), [Int.max, Int.max])
        XCTAssertEqual(share.bins.first?.chats, ["chat-a": 4, "chat-b": 4], "equal counts, equal parts of the 8 points")
    }

    /// Without the fix: a prompt's sum stops the host in `isColdStart`, and two stretches' tokens
    /// in the split of their half hour.
    func testAChatOfHugeCountsIsCutIntoItsStretches() throws {
        let window = LimitWindow(start: fixed, end: fixed.addingTimeInterval(3 * 3_600))
        func turn(_ minute: Double) -> TurnCost {
            TurnCost(
                timestamp: fixed.addingTimeInterval(minute * 60), chatID: "chat-a", projectSlug: "alpha",
                model: "claude-sonnet-4-5", tokens: TokenBreakdown(input: .max, cacheRead: .max, cacheWrite1h: .max),
                cost: 0, isMainThread: true
            )
        }
        XCTAssertFalse(LimitShareRules.isColdStart(turn(0), serviceID: "claude"), "all of its prompt was read from cache")

        let log = TurnCostLog(
            turns: [turn(1), turn(20)], compactions: ["chat-a": [fixed.addingTimeInterval(15 * 60)]]
        )
        let share = LimitShareRules.share(
            window: window, series: [LimitReading(time: fixed.addingTimeInterval(25 * 60), percent: 6)], log: log
        )
        let stretches = try XCTUnwrap(LimitShareRules.stretches(of: share, log: log, serviceID: "claude")["chat-a"])
        XCTAssertEqual(stretches.map(\.opening), [.firstTurn, .compaction])
        XCTAssertEqual(stretches.map(\.points), [3, 3], "equal counts, equal parts of the 6 points")
    }
}
