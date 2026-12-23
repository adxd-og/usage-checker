import XCTest
@testable import Omelette

/// Spec 2026-12-23 features 4.5 § F4: the poll takes the live sessions' names from the logs it has
/// just refreshed, under the ids the hooks send, and never takes a first prompt for a name. Each
/// log is a fixture under a temp folder; no `services` are passed, so no share is cut.
final class ChatNamesGatherTests: XCTestCase {
    private var directory: URL!
    /// 2026-09-06 12:00 UTC, a Sunday.
    private let noon = Date(timeIntervalSince1970: 1_788_696_000)
    private let claudeChat = "d5dff4f0-3038-4ed6-81d6-ddccee879027"
    private let codexChat = "01a066cb-03db-7df0-b2da-077f9731adfd"
    private let utc: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        calendar.locale = Locale(identifier: "en_US_POSIX")
        return calendar
    }()

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("ChatNamesGatherTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    /// A chat of one prompt and one turn an hour before `noon`, then `titles`.
    private func claudeLog(titles: [String] = []) throws -> JSONLAggregator {
        let root = directory.appendingPathComponent("claude", isDirectory: true)
        let folder = root.appendingPathComponent("-Users-tester-Projects-alpha", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let time = CodexRollout.stamp(noon.addingTimeInterval(-3_600))
        let prompt = """
        {"type":"user","isSidechain":false,"origin":{"kind":"human"},"sessionId":"\(claudeChat)",\
        "timestamp":"\(time)","message":{"role":"user","content":"read the ledger"}}
        """
        let turn = """
        {"type":"assistant","isSidechain":false,"sessionId":"\(claudeChat)","timestamp":"\(time)",\
        "message":{"id":"msg_a","model":"claude-sonnet-4-5",\
        "usage":{"input_tokens":1000,"output_tokens":0,"cache_read_input_tokens":0,\
        "cache_creation":{"ephemeral_5m_input_tokens":0,"ephemeral_1h_input_tokens":0}}}}
        """
        try Data(([prompt, turn] + titles).map { $0 + "\n" }.joined().utf8)
            .write(to: folder.appendingPathComponent("\(claudeChat).jsonl"))
        return JSONLAggregator(rootURL: root, cacheURL: nil, calendar: utc)
    }

    private var titleLines: [String] {
        [
            #"{"type":"custom-title","customTitle":"auth refactor","sessionId":"\#(claudeChat)"}"#,
            #"{"type":"ai-title","aiTitle":"Refactor the sign-in","sessionId":"\#(claudeChat)"}"#,
        ]
    }

    private func codexTree(index: [String]) throws -> CodexTree {
        let tree = try CodexTree(under: directory)
        try tree.writeIndex(index)
        return tree
    }

    func testBothLogsNameTheSessionsByTheIDsOfTheRows() async throws {
        let claude = try claudeLog(titles: titleLines)
        let tree = try codexTree(index: [
            CodexRollout.indexLine(id: codexChat, name: "Weekly market recap", updatedAt: "2026-09-03T10:23:19.280344Z"),
        ])
        // Codex's name waits for the first prompt (`CodexUsageAggregator.chatNames`).
        let asked = Date().addingTimeInterval(-600)
        try tree.writeRollout([
            CodexRollout.sessionMeta(sessionID: codexChat, cwd: "/tmp/Codex Fixtures/alpha app", at: asked),
            CodexRollout.userMessage(at: asked, text: "what moved this week", kinds: ["user.text"]),
        ], named: "rollout-2026-09-03T13-23-00-\(codexChat).jsonl")
        let gathered = await StatusCosts.gather(
            serviceIDs: ["claude", "codex"], now: noon, claude: claude, codex: tree.aggregator()
        )
        XCTAssertEqual(gathered.names, [
            AgentSession.makeID(source: .claude, sessionID: claudeChat):
                ChatName(custom: "auth refactor", generated: "Refactor the sign-in"),
            AgentSession.makeID(source: .codex, sessionID: codexChat):
                ChatName(generated: "Weekly market recap"),
        ])
    }

    func testAProviderNobodyAskedNamesNothing() async throws {
        let claude = try claudeLog(titles: titleLines)
        let gathered = await StatusCosts.gather(serviceIDs: [], now: noon, claude: claude)
        XCTAssertTrue(gathered.names.isEmpty)
    }

    /// History calls a chat by its first prompt when it has no title. A live row does not.
    func testAFirstPromptIsNoName() async throws {
        let claude = try claudeLog()
        let gathered = await StatusCosts.gather(serviceIDs: ["claude"], now: noon, claude: claude)
        XCTAssertEqual(gathered.sessions["claude"]?.first?.title, "read the ledger")
        XCTAssertTrue(gathered.names.isEmpty)

        let asked = Date().addingTimeInterval(-600)
        let tree = try codexTree(index: [])
        try tree.writeRollout([
            CodexRollout.sessionMeta(sessionID: codexChat, cwd: "/tmp/Codex Fixtures/alpha app", at: asked),
            CodexRollout.turnContext(model: "gpt-5.6-terra", cwd: "/tmp/Codex Fixtures/alpha app", at: asked),
            CodexRollout.userMessage(at: asked, text: "read the ledger", kinds: ["user.text"]),
            CodexRollout.record(at: asked, threadID: codexChat, responseID: "resp_a",
                                input: 1_000, cached: 400, output: 100, reasoning: 30),
        ], named: "rollout-2026-09-03T13-23-00-\(codexChat).jsonl")
        let codex = tree.aggregator()
        await codex.refresh()
        let chats = await codex.sessions(from: asked.addingTimeInterval(-86_400), to: Date())
        XCTAssertEqual(chats.first?.title, "read the ledger")
        let names = await codex.chatNames()
        XCTAssertTrue(names.isEmpty)
    }

    /// A chat leaves the log's memory 92 days after its last turn, and both its names go with it.
    func testAChatTheLogHasForgottenHasNoName() async throws {
        let claude = try claudeLog(titles: titleLines)
        await claude.refresh(now: noon)
        let before = await claude.chatNames()
        XCTAssertEqual(before[claudeChat]?.custom, "auth refactor")
        await claude.refresh(now: noon.addingTimeInterval(100 * 86_400))
        let after = await claude.chatNames()
        XCTAssertTrue(after.isEmpty)
    }

    /// For seconds after a thread opens, Codex can call it by the words just typed in it.
    func testACodexThreadCalledByItsFirstPromptHasNoNameUntilCodexRenamesIt() async throws {
        let prompt = "read the ledger and say what is left"
        for opening in [prompt, "read the ledger and…", "read the led..."] {
            XCTAssertTrue(CodexUsageAggregator.opensThePrompt(opening, prompt: prompt), opening)
        }
        for name in ["Ledger review", "the ledger"] {
            XCTAssertFalse(CodexUsageAggregator.opensThePrompt(name, prompt: prompt), name)
        }

        let asked = Date().addingTimeInterval(-600)
        let first = CodexRollout.indexLine(id: codexChat, name: "read the ledger and…", updatedAt: "2026-09-03T10:23:19.280344Z")
        let second = CodexRollout.indexLine(id: codexChat, name: "Ledger review", updatedAt: "2026-09-03T10:23:24.280344Z")
        let tree = try codexTree(index: [first])
        try tree.writeRollout([
            CodexRollout.sessionMeta(sessionID: codexChat, cwd: "/tmp/Codex Fixtures/alpha app", at: asked),
            CodexRollout.turnContext(model: "gpt-5.6-terra", cwd: "/tmp/Codex Fixtures/alpha app", at: asked),
            CodexRollout.userMessage(at: asked, text: prompt, kinds: ["user.text"]),
        ], named: "rollout-2026-09-03T13-23-00-\(codexChat).jsonl")
        let codex = tree.aggregator()
        await codex.refresh()
        let opened = await codex.chatNames()
        XCTAssertTrue(opened.isEmpty)

        try tree.writeIndex([first, second])
        await codex.refresh()
        let renamed = await codex.chatNames()
        XCTAssertEqual(renamed, [codexChat: ChatName(generated: "Ledger review")])
    }
}
