import XCTest
@testable import Omelette

/// Spec 2026-12-23 backlog closure § P5, item 8: one gather, one moment. The chats it lists and
/// the sums it writes for Claude, Codex and Grok are taken at `now`, as Mistral's are. Each log is
/// a fixture under a temp folder; no `services` are passed, so no share is cut and the app's own
/// logs are never asked.
final class StatusCostsClockTests: XCTestCase {
    private var directory: URL!
    /// 2026-09-06 12:00 UTC, a Sunday.
    private let sunday = Date(timeIntervalSince1970: 1_788_696_000)
    private let utc: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        calendar.locale = Locale(identifier: "en_US_POSIX")
        return calendar
    }()

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("StatusCostsClockTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        ModelPricing.updateDynamic([
            "gpt-5.6": ModelPrice(
                inputPerM: 1.25, outputPerM: 10, cacheReadPerM: 0.125, cacheCreate5mPerM: 1.5625, cacheCreate1hPerM: 2.5
            ),
        ])
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
        ModelPricing.updateDynamic([:])
    }

    /// Writes `lines` at `path` under the temp folder and returns the folder its first part names.
    private func write(_ lines: [String], at path: String) throws -> URL {
        let url = directory.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(lines.map { $0 + "\n" }.joined().utf8).write(to: url)
        return directory.appendingPathComponent(String(path.split(separator: "/")[0]), isDirectory: true)
    }

    private func claudeTurn(_ id: String, at date: Date, input: Int) -> String {
        """
        {"type":"assistant","isSidechain":false,"sessionId":"d5dff4f0-3038-4ed6-81d6-ddccee879027",\
        "timestamp":"\(CodexRollout.stamp(date))","message":{"id":"\(id)","model":"claude-sonnet-4-5",\
        "usage":{"input_tokens":\(input),"output_tokens":0,"cache_read_input_tokens":0,\
        "cache_creation":{"ephemeral_5m_input_tokens":0,"ephemeral_1h_input_tokens":0}}}}
        """
    }

    func testClaudesSumsAreTakenAtTheGathersMoment() async throws {
        let root = try write([
            claudeTurn("msg_8d", at: sunday.addingTimeInterval(-8 * 86_400), input: 4_000_000),
            claudeTurn("msg_3d", at: sunday.addingTimeInterval(-3 * 86_400), input: 2_000_000),
            claudeTurn("msg_today", at: sunday.addingTimeInterval(-3_600), input: 1_000_000),
        ], at: "claude/-Users-tester-Projects-alpha/session.jsonl")
        let claude = JSONLAggregator(rootURL: root, cacheURL: nil, calendar: utc)
        let gathered = await StatusCosts.gather(serviceIDs: ["claude"], now: sunday, claude: claude)
        let entry = try XCTUnwrap(gathered.costs["claude"])
        XCTAssertEqual(entry.todayCost, 3, accuracy: 1e-9)
        XCTAssertEqual(entry.todayTokens, 1_000_000)
        XCTAssertEqual(entry.weekCost, 9, accuracy: 1e-9)
        XCTAssertEqual(gathered.sessions["claude"]?.count, 1)
    }

    // Codex's and Grok's own refresh folds by the real clock, so their turn is stamped with it and
    // the gather asks two days later: a turn of the week, and in every time zone not of today.

    func testCodexsSumsAreTakenAtTheGathersMoment() async throws {
        let ran = Date().addingTimeInterval(-60)
        let id = "01a07092-9e5d-7470-b491-400968478d33"
        let root = try write([
            CodexRollout.sessionMeta(sessionID: id, cwd: "/tmp/Codex Fixtures/alpha app", at: ran),
            CodexRollout.turnContext(model: "gpt-5.6-terra", cwd: "/tmp/Codex Fixtures/alpha app", at: ran),
            CodexRollout.tokenCount(at: ran, input: 1_000, cached: 400, output: 100, reasoning: 30),
        ], at: "codex/2026/09/05/rollout-a.jsonl")
        let codex = CodexUsageAggregator(rootURL: root, calendar: utc)
        let gathered = await StatusCosts.gather(
            serviceIDs: ["codex"], now: ran.addingTimeInterval(2 * 86_400), codex: codex
        )
        let entry = try XCTUnwrap(gathered.costs["codex"])
        XCTAssertEqual(entry.todayTokens, 0, "two days ago is not today")
        XCTAssertEqual(entry.todayCost, 0)
        XCTAssertEqual(entry.weekCost, 0.0018, accuracy: 1e-9, "600 at $1.25, 400 at $0.125, 100 at $10 per million")
        XCTAssertEqual(gathered.sessions["codex"]?.map(\.id), [id])
    }

    func testGroksSumsAreTakenAtTheGathersMoment() async throws {
        let ran = Date().addingTimeInterval(-60)
        let seconds = Int(ran.timeIntervalSince1970)
        let counters = #""inputTokens":8790,"outputTokens":37,"totalTokens":8827,"cachedReadTokens":0,"cacheCreationTokens":0,"reasoningTokens":0,"modelCalls":1,"apiDurationMs":100,"costUsdTicks":178020000"#
        let root = try write([
            #"{"timestamp":\#(seconds),"method":"_x.ai/session/update","params":{"sessionId":"s1","update":{"sessionUpdate":"turn_completed","prompt_id":"p","stop_reason":"end_turn","usage":{\#(counters),"modelUsage":{"grok-4.6-build":{\#(counters)}},"numTurns":1}},"_meta":{"eventId":"e1","agentTimestampMs":\#(seconds * 1000)}}}"#,
        ], at: "grok/%2Ftmp%2FGrok%20Fixtures%2Falpha%20app/session-uuid/updates.jsonl")
        let grok = GrokUsageAggregator(rootURL: root, calendar: utc)
        let gathered = await StatusCosts.gather(
            serviceIDs: ["grok"], now: ran.addingTimeInterval(2 * 86_400), grok: grok
        )
        let entry = try XCTUnwrap(gathered.costs["grok"])
        XCTAssertEqual(entry.todayTokens, 0, "two days ago is not today")
        XCTAssertEqual(entry.todayCost, 0)
        XCTAssertEqual(entry.weekCost, 0.017802, accuracy: 1e-9)
        XCTAssertNil(gathered.sessions["grok"], "Grok's log names no chat")
    }
}
