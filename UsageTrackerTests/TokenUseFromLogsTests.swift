import XCTest
@testable import Omelette

/// Where the tokens went, from the logs to the figures the Insights card shows: spec
/// `docs/superpowers/specs/2026-12-23-features-4.5.md` § F3. Each cost log answers on its own
/// actor. The lines have the shapes Claude Code 2.1.263, Codex and the Grok CLI write, with
/// ids, names and paths scrubbed.
///
/// Dates are relative to the real clock, because the aggregators decide "recent" by `Date()`.
final class TokenUseFromLogsTests: XCTestCase {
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
            .appendingPathComponent("TokenUseFromLogsTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
        ModelPricing.updateDynamic([:])
    }

    private func minutesAgo(_ minutes: Double) -> Date { now.addingTimeInterval(-minutes * 60) }

    private func claudeTurn(
        _ id: String, _ minutes: Double, chat: String, agent: String? = nil,
        read: Int = 0, write5m: Int = 0, write1h: Int = 0
    ) -> String {
        let agentField = agent.map { "\"agentId\":\"\($0)\"," } ?? ""
        return """
        {"parentUuid":"a52e981d-5284-41fc-980c-1ebad5d261d6","isSidechain":\(agent != nil),\(agentField)\
        "message":{"model":"claude-sonnet-4-5","id":"\(id)","type":"message","role":"assistant",\
        "content":[{"type":"text","text":"…"}],"stop_reason":"tool_use","stop_sequence":null,\
        "usage":{"input_tokens":0,"cache_creation_input_tokens":\(write5m + write1h),\
        "cache_read_input_tokens":\(read),"output_tokens":0,\
        "cache_creation":{"ephemeral_5m_input_tokens":\(write5m),"ephemeral_1h_input_tokens":\(write1h)},\
        "service_tier":"standard"}},"apiBlockIndex":0,\
        "requestId":"req_011CenRuxq86v1VeS6TBkZqi","type":"assistant",\
        "uuid":"06c89072-80fe-4536-969d-70eeaafb33ca",\
        "timestamp":"\(Self.iso.string(from: minutesAgo(minutes)))","effort":"high",\
        "userType":"external","entrypoint":"cli","cwd":"~/Projects/alpha",\
        "sessionId":"\(chat)","version":"2.1.263","gitBranch":"main","slug":"lovely-questing-crown"}
        """
    }

    private func write(_ lines: [String], to folder: URL, named name: String) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try (lines.joined(separator: "\n") + "\n")
            .write(to: folder.appendingPathComponent(name), atomically: true, encoding: .utf8)
    }

    func testClaudesTranscriptsSayWhereTheTokensWent() async throws {
        let chat = "d5dff4f0-3038-4ed6-81d6-ddccee879027"
        let agent = "a06ceeae2762ca204"
        let project = root.appendingPathComponent("-Users-tester-Projects-alpha", isDirectory: true)
        try write([
            claudeTurn("msg_1", 300, chat: chat, write1h: 100_000),
            claudeTurn("msg_2", 200, chat: chat, read: 10_000, write1h: 100_000),
        ], to: project, named: "\(chat).jsonl")
        try write(
            [claudeTurn("msg_agent", 190, chat: chat, agent: agent, write5m: 80_000)],
            to: project.appendingPathComponent("\(chat)/subagents", isDirectory: true), named: "agent-\(agent).jsonl"
        )
        let log: any CostLogAggregating = JSONLAggregator(
            rootURL: root, cacheURL: nil, saveInterval: 0, calendar: calendar
        )
        await log.refresh()
        let answer = await log.tokenUse(now: now, calendar: calendar)

        // Sonnet's list prices per million: $6 and $3.75 for the two cache writes, $0.30 read.
        let use = try XCTUnwrap(answer)
        XCTAssertEqual(use.total, 1.503, accuracy: 1e-9)
        XCTAssertEqual(use.subAgents, 0.3, accuracy: 1e-9)
        XCTAssertEqual(use.rebuilds?.count, 1, "back after 100 minutes")
        XCTAssertEqual(use.rebuilds?.cost ?? -1, 0.6, accuracy: 1e-9)
        XCTAssertEqual(use.largeContext, 0, accuracy: 1e-9)
    }

    func testCodexsRolloutsSayWhatSubAgentsCostAndNothingOfRebuilds() async throws {
        ModelPricing.updateDynamic([
            "gpt-5.6": ModelPrice(
                inputPerM: 1.25, outputPerM: 10, cacheReadPerM: 0.125,
                cacheCreate5mPerM: 1.5625, cacheCreate1hPerM: 2.5
            ),
        ])
        let parent = "01a073d4-eb4a-7250-a222-e48c7b5bd8df"
        let agent = "01a073d5-72f2-7020-8904-65c6d733aca7"
        let cwd = "/tmp/Codex Fixtures/alpha app"
        let tree = try CodexTree(under: root)
        try tree.writeRollout([
            CodexRollout.sessionMeta(sessionID: parent, cwd: cwd, at: minutesAgo(310)),
            CodexRollout.turnContext(turnID: "turn-p", model: "gpt-5.6-terra", cwd: cwd, at: minutesAgo(309)),
            CodexRollout.record(at: minutesAgo(300), threadID: parent, turnID: "turn-p", responseID: "resp_1",
                                input: 40_000, cached: 0, output: 0, reasoning: 0),
            CodexRollout.record(at: minutesAgo(200), threadID: parent, turnID: "turn-p", responseID: "resp_2",
                                input: 40_000, cached: 0, output: 0, reasoning: 0),
        ], named: "rollout-2026-09-06T10-00-00-\(parent).jsonl")
        try tree.writeRollout([
            CodexRollout.subagentMeta(sessionID: parent, threadID: agent, parentThreadID: parent,
                                      nickname: nil, agentPath: nil, cwd: cwd, at: minutesAgo(196)),
            CodexRollout.turnContext(turnID: "turn-a", model: "gpt-5.6-terra", cwd: cwd, at: minutesAgo(195)),
            CodexRollout.record(at: minutesAgo(190), threadID: agent, sessionID: parent, turnID: "turn-a",
                                responseID: "resp_a", input: 80_000, cached: 0, output: 0, reasoning: 0),
        ], named: "rollout-2026-09-06T10-30-00-\(agent).jsonl")
        let log: any CostLogAggregating = tree.aggregator(calendar: calendar)
        await log.refresh()
        let answer = await log.tokenUse(now: now, calendar: calendar)

        let use = try XCTUnwrap(answer)
        XCTAssertEqual(use.total, 0.2, accuracy: 1e-9)
        XCTAssertEqual(use.subAgentShare, 50, accuracy: 1e-9)
        XCTAssertNil(use.rebuilds, "the chat came back after 100 minutes, and its log says nothing of the cache")
    }

    func testALogThatNamesNoChatHasNoFigures() async throws {
        let at = Int(minutesAgo(30).timeIntervalSince1970)
        let counters = #""inputTokens":1000,"outputTokens":10,"totalTokens":1010,"cachedReadTokens":0,"cacheCreationTokens":0,"reasoningTokens":0,"costUsdTicks":500000000"#
        try write(["""
        {"timestamp":\(at),"method":"_x.ai/session/update","params":{"sessionId":"s",\
        "update":{"sessionUpdate":"turn_completed","prompt_id":"p","stop_reason":"end_turn",\
        "usage":{\(counters),"modelUsage":{"grok-4.6-build":{\(counters)}},"numTurns":1}},\
        "_meta":{"eventId":"turn-1","agentTimestampMs":\(at * 1000)}}}
        """], to: root.appendingPathComponent("alpha/session-uuid", isDirectory: true), named: "updates.jsonl")
        let log: any CostLogAggregating = GrokUsageAggregator(rootURL: root, calendar: calendar)
        await log.refresh()
        let window = await log.usage(from: minutesAgo(60), to: now)
        let answer = await log.tokenUse(now: now, calendar: calendar)

        XCTAssertEqual(window.turns, 1, "Grok's turn was read")
        XCTAssertNil(answer)
    }
}
