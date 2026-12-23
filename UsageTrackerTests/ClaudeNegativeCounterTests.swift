import XCTest
@testable import Omelette

/// Spec 2026-12-23 backlog closure § P9, Claude's counters are clamped at zero: a negative count
/// in a transcript reads as 0, as Grok's, Codex's and vibe's do, so it prices no negative dollars
/// and takes nothing off the day. A line of ordinary counters is priced as before.
final class ClaudeNegativeCounterTests: XCTestCase {
    private var root: URL!
    /// 2026-09-06 12:00 UTC, a Sunday.
    private let now = Date(timeIntervalSince1970: 1_788_696_000)
    private let utc: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        calendar.locale = Locale(identifier: "en_US_POSIX")
        return calendar
    }()

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("ClaudeNegativeCounterTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    // MARK: - Helpers

    /// The counters of an ordinary turn. Every negative one below replaces one of these.
    private static let ordinary = [
        "input_tokens": 1_000, "output_tokens": 200, "cache_read_input_tokens": 30_000,
        "ephemeral_5m_input_tokens": 4_000, "ephemeral_1h_input_tokens": 500, "thinking_tokens": 50,
    ]

    /// An assistant line as Claude Code writes it, `changed` over the ordinary counters.
    private func line(_ id: String, minutesAgo: Double, _ changed: [String: Int] = [:]) -> String {
        let counter = Self.ordinary.merging(changed) { $1 }
        return """
        {"type":"assistant","timestamp":"\(CodexRollout.stamp(now.addingTimeInterval(-minutesAgo * 60)))",\
        "sessionId":"chat-1","message":{"id":"\(id)","model":"claude-sonnet-4-5","usage":{\
        "input_tokens":\(counter["input_tokens"]!),"output_tokens":\(counter["output_tokens"]!),\
        "cache_read_input_tokens":\(counter["cache_read_input_tokens"]!),"cache_creation":{\
        "ephemeral_5m_input_tokens":\(counter["ephemeral_5m_input_tokens"]!),\
        "ephemeral_1h_input_tokens":\(counter["ephemeral_1h_input_tokens"]!)},\
        "output_tokens_details":{"thinking_tokens":\(counter["thinking_tokens"]!)}}}}
        """
    }

    private func day(of lines: [String]) async throws -> CLIBreakdown {
        let project = root.appendingPathComponent("\(UUID().uuidString)/-Users-tester-Projects-alpha", isDirectory: true)
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        try (lines.joined(separator: "\n") + "\n")
            .write(to: project.appendingPathComponent("session.jsonl"), atomically: true, encoding: .utf8)
        let aggregator = JSONLAggregator(rootURL: project.deletingLastPathComponent(), cacheURL: nil, calendar: utc)
        await aggregator.refresh(now: now)
        return await aggregator.breakdown(now: now)
    }

    // MARK: - Tests

    func testANegativeInputCountTakesNothingOffTheDay() async throws {
        let alone = try await day(of: [line("msg_1", minutesAgo: 10)])
        let damaged = line("msg_2", minutesAgo: 5, [
            "input_tokens": -1_000_000, "output_tokens": 0, "cache_read_input_tokens": 0,
            "ephemeral_5m_input_tokens": 0, "ephemeral_1h_input_tokens": 0, "thinking_tokens": 0,
        ])
        let both = try await day(of: [line("msg_1", minutesAgo: 10), damaged])
        XCTAssertEqual(both.todayTurns, 2)
        XCTAssertEqual(both.todayTokens, alone.todayTokens)
        XCTAssertEqual(both.todayCost, alone.todayCost, accuracy: 1e-12)
        XCTAssertEqual(both.daily.map(\.totalTokens), alone.daily.map(\.totalTokens))
    }

    /// Each counter by itself, so that one left unclamped shows under its own name.
    func testEveryNegativeCounterReadsAsZero() async throws {
        for name in Self.ordinary.keys.sorted() {
            let negative = try await day(of: [line("msg_1", minutesAgo: 5, [name: -1_000_000])])
            let zero = try await day(of: [line("msg_1", minutesAgo: 5, [name: 0])])
            XCTAssertEqual(negative.todayTokenBreakdown, zero.todayTokenBreakdown, name)
            XCTAssertEqual(negative.todayTokens, zero.todayTokens, name)
            XCTAssertEqual(negative.todayCost, zero.todayCost, accuracy: 1e-12, name)
        }
    }

    /// The older shape: the written tokens as one figure, no TTL object beside it.
    func testANegativeCacheWriteWithoutItsTiersReadsAsZero() async throws {
        let usage = #""usage":{"input_tokens":10,"output_tokens":20,"cache_read_input_tokens":0,"#
            + #""cache_creation_input_tokens":-1000000}"#
        let shown = try await day(of: ["""
        {"type":"assistant","timestamp":"\(CodexRollout.stamp(now.addingTimeInterval(-300)))","sessionId":"chat-1",\
        "message":{"id":"msg_1","model":"claude-sonnet-4-5",\(usage)}}
        """])
        XCTAssertEqual(shown.todayTokenBreakdown.cacheWrite, 0)
        XCTAssertEqual(shown.todayTokens, 30)
    }

    /// Claude Sonnet 4.5's list prices: $3 in, $15 out, $0.30 read, $3.75 and $6 written, each
    /// per million.
    func testOrdinaryCountersArePricedAsBefore() async throws {
        let shown = try await day(of: [line("msg_1", minutesAgo: 5)])
        XCTAssertEqual(shown.todayTokens, 35_700)
        XCTAssertEqual(shown.todayTokenBreakdown.thinking, 50)
        XCTAssertEqual(shown.todayCost, 0.003 + 0.003 + 0.009 + 0.015 + 0.003, accuracy: 1e-9)
    }
}
