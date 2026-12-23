import XCTest
@testable import Omelette

/// Spec 2026-12-23 backlog closure § P9, a Claude or a Codex turn dated outside real time is
/// skipped like a line that cannot be read: no tokens and no dollars, no day, no chat, no project
/// and no model's row. The bounds are `LogTimeRules`', the ones a Grok turn and a vibe step have.
/// Each log is written under a per-test temp root, in the shape its CLI writes.
final class LogTurnTimeTests: XCTestCase {
    private var root: URL!
    /// 2026-09-06 12:00 UTC, a Sunday: the moment Claude's refresh is given.
    private let fixed = Date(timeIntervalSince1970: 1_788_696_000)
    /// For Codex, whose refresh reads the clock itself: at least an hour into the UTC day, so a
    /// turn a few minutes back is today's.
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
            .appendingPathComponent("LogTurnTimeTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        // `CodexUsageAggregatorTests`' row, so that a Codex turn has dollars to leave out.
        ModelPricing.updateDynamic([
            "gpt-5.6": ModelPrice(
                inputPerM: 1.25, outputPerM: 10, cacheReadPerM: 0.125,
                cacheCreate5mPerM: 1.5625, cacheCreate1hPerM: 2.5
            ),
        ])
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
        ModelPricing.updateDynamic([:])
    }

    // MARK: - Helpers

    /// The dates no turn has, as of `now`.
    private func outsideRealTime(_ now: Date) -> [(name: String, date: Date)] {
        [
            ("the year 506713", Date(timeIntervalSince1970: 15_928_153_848_000)),
            ("1999", Date(timeIntervalSince1970: 946_684_799)),
            ("two days ahead", now.addingTimeInterval(2 * 86_400)),
        ]
    }

    /// Every figure a log gives: today, the week and the month, the days, the projects, the
    /// models, the chats and the turns, the last four over all time.
    private struct Figures: Equatable {
        let todayTurns: Int
        let todayTokens: Int
        let dollars: [Double]
        let modelsToday: [String: Int]
        let days: [Date: Int]
        let projects: [[String: Int]]
        let everTokens: Int
        let everModels: [String: Int]
        let chats: [SessionSummary]
        let turns: [TurnCost]

        /// From 1990 to past the year 506713.
        static let ever = (start: Date(timeIntervalSince1970: 631_152_000), end: Date(timeIntervalSince1970: 2e13))

        init(_ b: CLIBreakdown, _ window: WindowUsage, chats: [SessionSummary], log: TurnCostLog) {
            func tokens(_ projects: [ProjectSummary]) -> [String: Int] {
                Dictionary(uniqueKeysWithValues: projects.map { ($0.slug, $0.totalTokens) })
            }
            todayTurns = b.todayTurns
            todayTokens = b.todayTokens
            dollars = [b.todayCost, b.weekCost, b.monthCost, window.cost]
            modelsToday = Dictionary(uniqueKeysWithValues: b.byModelToday.map { ($0.model, $0.tokens) })
            days = Dictionary(uniqueKeysWithValues: b.daily.map { ($0.day, $0.totalTokens) })
            projects = [tokens(b.projectsWeek), tokens(b.projectsMonth), tokens(window.projects)]
            everTokens = window.tokens
            everModels = Dictionary(uniqueKeysWithValues: window.models.map { ($0.model, $0.tokens) })
            self.chats = chats
            turns = log.turns
        }
    }

    // MARK: - Claude

    private func claudeLine(_ id: String, at date: Date, input: Int, output: Int = 0, chat: String = "chat-1") -> String {
        """
        {"type":"assistant","timestamp":"\(CodexRollout.stamp(date))","sessionId":"\(chat)",\
        "message":{"id":"\(id)","model":"claude-sonnet-4-5",\
        "usage":{"input_tokens":\(input),"output_tokens":\(output),"cache_read_input_tokens":0,\
        "cache_creation":{"ephemeral_5m_input_tokens":0,"ephemeral_1h_input_tokens":0}}}}
        """
    }

    private func claude(_ lines: [String]) async throws -> Figures {
        let logs = root.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let project = logs.appendingPathComponent("-Users-tester-Projects-alpha", isDirectory: true)
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        try lines.map { $0 + "\n" }.joined()
            .write(to: project.appendingPathComponent("session.jsonl"), atomically: true, encoding: .utf8)
        let aggregator = JSONLAggregator(rootURL: logs, cacheURL: nil, calendar: utc)
        await aggregator.refresh(now: fixed)
        return Figures(
            await aggregator.breakdown(now: fixed),
            await aggregator.usage(from: Figures.ever.start, to: Figures.ever.end),
            chats: await aggregator.sessions(from: Figures.ever.start, to: Figures.ever.end),
            log: await aggregator.turnCosts(from: Figures.ever.start, to: Figures.ever.end)
        )
    }

    func testAClaudeTurnOutsideRealTimeCountsNothing() async throws {
        let nothing = try await claude([])
        XCTAssertEqual(nothing.days, [:])
        XCTAssertEqual(nothing.chats, [])
        for (name, date) in outsideRealTime(fixed) {
            let shown = try await claude([claudeLine("msg_1", at: date, input: 5_000)])
            XCTAssertEqual(shown, nothing, name)
        }
    }

    /// The damaged lines stand between the real ones, in their chat and in one of their own.
    func testClaudesFiguresAreThoseOfTheLogWithoutSuchTurns() async throws {
        let first = claudeLine("msg_1", at: fixed.addingTimeInterval(-600), input: 1_000)
        let last = claudeLine("msg_2", at: fixed.addingTimeInterval(-300), input: 2_000, output: 10)
        let without = try await claude([first, last])
        XCTAssertEqual(without.todayTokens, 3_010)
        XCTAssertEqual(without.days, [utc.startOfDay(for: fixed): 3_010])
        XCTAssertGreaterThan(without.dollars[0], 0)
        for (name, date) in outsideRealTime(fixed) {
            let with = try await claude([
                first,
                claudeLine("msg_a", at: date, input: 5_000),
                claudeLine("msg_b", at: date, input: 7_000, chat: "chat-2"),
                last,
            ])
            XCTAssertEqual(with, without, name)
        }
    }

    /// Tomorrow at midnight: a clock set wrong, not a damaged line.
    func testAClaudeTurnTwelveHoursAheadIsKept() async throws {
        let ahead = fixed.addingTimeInterval(12 * 3_600)
        let shown = try await claude([claudeLine("msg_1", at: ahead, input: 5_000)])
        XCTAssertEqual(shown.days, [utc.startOfDay(for: ahead): 5_000])
        XCTAssertEqual(shown.chats.map(\.lastAt), [ahead])
    }

    /// Claude Code writes a response 2 to 4 times under one id. A record that is skipped is no
    /// reading of it: the last one in real time is the one that counts, and one that comes after
    /// a skipped one is counted whole.
    func testASkippedRecordOfAClaudeResponseLeavesTheOthersAsTheyAre() async throws {
        let provisional = claudeLine("msg_1", at: fixed.addingTimeInterval(-600), input: 1_000, output: 2)
        let final = claudeLine("msg_1", at: fixed.addingTimeInterval(-599), input: 1_000, output: 300)
        let onlyProvisional = try await claude([provisional])
        let whole = try await claude([final])
        XCTAssertEqual(whole.todayTokens, 1_300)
        for (name, date) in outsideRealTime(fixed) {
            let damaged = claudeLine("msg_1", at: date, input: 1_000, output: 300)
            let damagedLast = try await claude([provisional, damaged])
            XCTAssertEqual(damagedLast, onlyProvisional, "last: \(name)")
            let damagedFirst = try await claude([damaged, final])
            XCTAssertEqual(damagedFirst, whole, "first: \(name)")
        }
    }

    // MARK: - Codex

    private let thread = "01a0771c-8238-75f0-bb53-0191ef8f612e"

    private var opening: [String] {
        let at = clock.addingTimeInterval(-900)
        return [
            CodexRollout.sessionMeta(sessionID: thread, cwd: "/tmp/Codex Fixtures/alpha", at: at),
            CodexRollout.turnContext(model: "gpt-5.6-terra", cwd: "/tmp/Codex Fixtures/alpha", at: at),
        ]
    }

    /// A reading of the cumulative counter that stands at `input`.
    private func reading(_ input: Int, at date: Date) -> String {
        CodexRollout.tokenCount(at: date, input: input, cached: 0, output: 0, reasoning: 0)
    }

    private func reading(_ input: Int, secondsAgo: Double) -> String {
        reading(input, at: clock.addingTimeInterval(-secondsAgo))
    }

    /// One response's own usage.
    private func response(_ id: String, _ input: Int, at date: Date) -> String {
        CodexRollout.record(at: date, threadID: thread, responseID: id, input: input, cached: 0, output: 0, reasoning: 0)
    }

    private func response(_ id: String, _ input: Int, secondsAgo: Double) -> String {
        response(id, input, at: clock.addingTimeInterval(-secondsAgo))
    }

    /// The figures of a rollout of `lines`, then of `later` once it has been appended and read.
    private func codex(_ lines: [String], later: [String] = []) async throws -> Figures {
        let tree = try CodexTree(under: root.appendingPathComponent(UUID().uuidString, isDirectory: true))
        let rollout = try tree.writeRollout(lines, named: "rollout-a-\(thread).jsonl")
        let aggregator = tree.aggregator(calendar: utc)
        await aggregator.refresh()
        if !later.isEmpty {
            let handle = try FileHandle(forWritingTo: rollout)
            try handle.seekToEnd()
            try handle.write(contentsOf: Data(later.map { $0 + "\n" }.joined().utf8))
            try handle.close()
            await aggregator.refresh()
        }
        return Figures(
            await aggregator.breakdown(now: clock),
            await aggregator.usage(from: Figures.ever.start, to: Figures.ever.end),
            chats: await aggregator.sessions(from: Figures.ever.start, to: Figures.ever.end),
            log: await aggregator.turnCosts(from: Figures.ever.start, to: Figures.ever.end)
        )
    }

    func testACodexTurnOutsideRealTimeCountsNothing() async throws {
        let nothing = try await codex(opening)
        XCTAssertEqual(nothing.days, [:])
        XCTAssertEqual(nothing.chats, [])
        for (name, date) in outsideRealTime(clock) {
            let counted = try await codex(opening + [reading(5_000, at: date)])
            XCTAssertEqual(counted, nothing, "a reading in \(name)")
            let recorded = try await codex(opening + [response("resp_1", 5_000, at: date)])
            XCTAssertEqual(recorded, nothing, "a record in \(name)")
        }
    }

    func testCodexsFiguresAreThoseOfTheLogWithoutSuchRecords() async throws {
        let first = response("resp_1", 1_000, secondsAgo: 600), last = response("resp_2", 2_000, secondsAgo: 300)
        let without = try await codex(opening + [first, last])
        XCTAssertEqual(without.todayTokens, 3_000)
        XCTAssertEqual(without.days, [utc.startOfDay(for: clock): 3_000])
        XCTAssertGreaterThan(without.dollars[0], 0)
        for (name, date) in outsideRealTime(clock) {
            let with = try await codex(opening + [first, response("resp_a", 5_000, at: date), last])
            XCTAssertEqual(with, without, name)
        }
    }

    /// The counter is cumulative: 1 000, 5 000 on the damaged line, then 5 200 or, with a damaged
    /// count as well, 1 200. Either way the last reading is measured from the 1 000 that counted.
    func testTheReadingAfterASkippedOneIsMeasuredFromTheLastThatCounted() async throws {
        let first = reading(1_000, secondsAgo: 600)
        for total in [5_200, 1_200] {
            let last = reading(total, secondsAgo: 300)
            let without = try await codex(opening + [first, last])
            XCTAssertEqual(without.turns.map(\.tokens.input), [1_000, total - 1_000])
            for (name, date) in outsideRealTime(clock) {
                let skipped = reading(5_000, at: date)
                let atOnce = try await codex(opening + [first, skipped, last])
                XCTAssertEqual(atOnce, without, "\(name), then \(total)")
                let overTwoReads = try await codex(opening + [first, skipped], later: [last])
                XCTAssertEqual(overTwoReads, without, "\(name), then \(total) at the next refresh")
            }
        }
    }

    func testACodexTurnTwelveHoursAheadIsKept() async throws {
        let ahead = clock.addingTimeInterval(12 * 3_600)
        for line in [reading(5_000, at: ahead), response("resp_1", 5_000, at: ahead)] {
            let shown = try await codex(opening + [line])
            XCTAssertEqual(shown.days, [utc.startOfDay(for: ahead): 5_000])
            XCTAssertEqual(shown.turns.map(\.tokens.input), [5_000])
        }
    }

    /// A skipped record is no record of the file: its response still counts when it is written
    /// again, and a counter that restates it still bills while the file has no other record.
    func testASkippedCodexRecordTakesNothingFromTheLinesAfterIt() async throws {
        for (name, date) in outsideRealTime(clock) {
            let skipped = response("resp_1", 5_000, at: date)
            let again = response("resp_1", 5_000, secondsAgo: 300)
            let repeated = try await codex(opening + [skipped, again]), once = try await codex(opening + [again])
            XCTAssertEqual(once.todayTokens, 5_000)
            XCTAssertEqual(repeated, once, "written again: \(name)")

            let counter = reading(5_000, secondsAgo: 300)
            let restated = try await codex(opening + [skipped, counter]), counted = try await codex(opening + [counter])
            XCTAssertEqual(counted.todayTokens, 5_000)
            XCTAssertEqual(restated, counted, "the counter after it: \(name)")
        }
    }

    /// Tokens from before the file names a model wait for the first `turn_context`. A skipped line
    /// has none to leave.
    func testASkippedCodexLineBeforeTheFirstModelIsNotBilledOnceThereIsOne() async throws {
        let nothing = try await codex(opening)
        for (name, date) in outsideRealTime(clock) {
            for line in [reading(5_000, at: date), response("resp_1", 5_000, at: date)] {
                let shown = try await codex([opening[0], line, opening[1]])
                XCTAssertEqual(shown, nothing, name)
            }
        }
    }

    /// As before: a line whose date cannot be read is not one dated outside real time.
    func testACodexLineWithNoReadableDateStillCountsAsNow() async throws {
        let stamp = CodexRollout.stamp(clock)
        for line in [reading(5_000, at: clock), response("resp_1", 5_000, at: clock)] {
            let shown = try await codex(opening + [line.replacingOccurrences(of: stamp, with: "no date")])
            XCTAssertEqual(shown.turns.map(\.tokens.input), [5_000])
            XCTAssertEqual(try XCTUnwrap(shown.turns.first).timestamp.timeIntervalSince(Date()), 0, accuracy: 60)
        }
    }
}
