import XCTest
@testable import Omelette

/// Independent verification of the hop from Claude Code's transcripts to the figures of "Where
/// the tokens went": spec `docs/superpowers/specs/2026-12-23-features-4.5.md` § F3 (a compaction
/// is no rebuild; the period is thirty calendar days, today included, while the turn before a
/// break may be older, since the log reaches back 31 days). The lines have the shapes Claude Code
/// 2.1.257 to 2.1.263 writes, ids and paths scrubbed. Dates are relative to the real clock
/// because the aggregator decides "recent" by `Date()`.
final class TokenUseFromLogsVerificationTests: XCTestCase {
    private var root: URL!
    /// Whole seconds, so a timestamp survives the fixture's format/parse round trip.
    private let now = Date(timeIntervalSince1970: Date().timeIntervalSince1970.rounded(.down))
    private let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        c.locale = Locale(identifier: "en_US_POSIX")
        return c
    }()

    nonisolated(unsafe) static let iso: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        f.timeZone = TimeZone(identifier: "UTC")
        return f
    }()

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("TokenUseFromLogsVerificationTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    private func stamp(minutesAgo: Double) -> String {
        Self.iso.string(from: now.addingTimeInterval(-minutesAgo * 60))
    }

    private func turn(_ id: String, minutesAgo: Double, chat: String, write1h: Int) -> String {
        """
        {"parentUuid":"a52e981d-5284-41fc-980c-1ebad5d261d6","isSidechain":false,\
        "message":{"model":"claude-sonnet-4-5","id":"\(id)","type":"message","role":"assistant",\
        "content":[{"type":"text","text":"…"}],"stop_reason":"tool_use","stop_sequence":null,\
        "usage":{"input_tokens":0,"cache_creation_input_tokens":\(write1h),\
        "cache_read_input_tokens":0,"output_tokens":0,\
        "cache_creation":{"ephemeral_5m_input_tokens":0,"ephemeral_1h_input_tokens":\(write1h)},\
        "service_tier":"standard"}},"apiBlockIndex":0,\
        "requestId":"req_011CenRuxq86v1VeS6TBkZqi","type":"assistant",\
        "uuid":"06c89072-80fe-4536-969d-70eeaafb33ca",\
        "timestamp":"\(stamp(minutesAgo: minutesAgo))","effort":"high",\
        "userType":"external","entrypoint":"cli","cwd":"~/Projects/alpha",\
        "sessionId":"\(chat)","version":"2.1.263","gitBranch":"main","slug":"lovely-questing-crown"}
        """
    }

    private func compaction(minutesAgo: Double, chat: String) -> String {
        """
        {"parentUuid":null,"logicalParentUuid":"d1b77e27-5917-462f-8c04-4163d9c86dd9",\
        "isSidechain":false,"type":"system","subtype":"compact_boundary",\
        "content":"Conversation compacted","level":"info",\
        "compactMetadata":{"trigger":"manual","preTokens":926842,"postTokens":25865},\
        "uuid":"250ddee4-8119-47db-a7a0-ad2d86929b99","timestamp":"\(stamp(minutesAgo: minutesAgo))",\
        "userType":"external","entrypoint":"cli","cwd":"~/Projects/alpha",\
        "sessionId":"\(chat)","version":"2.1.257","gitBranch":"main","slug":"keen-meandering-nest"}
        """
    }

    private func tokenUse(_ chats: [String: [String]]) async throws -> TokenUse? {
        let project = root.appendingPathComponent("-Users-tester-Projects-alpha", isDirectory: true)
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        for (chat, lines) in chats {
            try (lines.joined(separator: "\n") + "\n")
                .write(to: project.appendingPathComponent("\(chat).jsonl"), atomically: true, encoding: .utf8)
        }
        let log: any CostLogAggregating = JSONLAggregator(rootURL: root, cacheURL: nil, saveInterval: 0, calendar: calendar)
        await log.refresh()
        return await log.tokenUse(now: now, calendar: calendar)
    }

    func testACompactionInATranscriptsBreakIsNoRebuildInInsights() async throws {
        let compacted = "d5dff4f0-3038-4ed6-81d6-ddccee879027"
        let idle = "0b1c2d3e-4f50-4617-8899-aabbccddeeff"
        // The two chats differ by the boundary line alone: the same turns, 200 minutes apart.
        let answer = try await tokenUse([
            compacted: [
                turn("msg_1", minutesAgo: 300, chat: compacted, write1h: 60_000),
                compaction(minutesAgo: 250, chat: compacted),
                turn("msg_2", minutesAgo: 100, chat: compacted, write1h: 70_000),
            ],
            idle: [
                turn("msg_3", minutesAgo: 300, chat: idle, write1h: 60_000),
                turn("msg_4", minutesAgo: 100, chat: idle, write1h: 70_000),
            ],
        ])

        let use = try XCTUnwrap(answer)
        XCTAssertEqual(use.total, 1.56, accuracy: 1e-9, "$6 per million tokens written")
        XCTAssertEqual(use.rebuilds?.count, 1, "the idle chat's second turn alone")
        XCTAssertEqual(use.rebuilds?.cost ?? -1, 0.42, accuracy: 1e-9)
    }

    func testARebuildInThePeriodIsToldByATurnOlderThanThePeriod() async throws {
        let chat = "d5dff4f0-3038-4ed6-81d6-ddccee879027"
        let day = 24.0 * 60
        // 30.5 days ago is before the thirty days and inside the log's 31; 28.9 days ago is
        // inside the period at any time of day.
        let answer = try await tokenUse([
            chat: [
                turn("msg_1", minutesAgo: 30.5 * day, chat: chat, write1h: 100_000),
                turn("msg_2", minutesAgo: 28.9 * day, chat: chat, write1h: 100_000),
            ],
        ])

        let use = try XCTUnwrap(answer)
        XCTAssertEqual(use.total, 0.6, accuracy: 1e-9, "only the later turn's dollars are in the period")
        XCTAssertEqual(use.rebuilds?.count, 1)
        XCTAssertEqual(use.rebuilds?.cost ?? -1, 0.6, accuracy: 1e-9)
    }
}
