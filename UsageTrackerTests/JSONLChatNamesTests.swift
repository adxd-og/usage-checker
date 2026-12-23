import XCTest
@testable import Omelette

/// Spec 2026-12-23 features 4.5 § F4, the names Claude Code's log gives a chat: cleaned where they
/// enter and cut at 80 characters, and the one you gave the chat before the one Claude Code made
/// up. The lines are the shapes `~/.claude/projects` holds on this Mac, ids and names scrubbed.
final class JSONLChatNamesTests: XCTestCase {
    private var directory: URL!
    private var projects: URL { directory.appendingPathComponent("projects", isDirectory: true) }
    private var cacheURL: URL { directory.appendingPathComponent("cost-cache.json") }
    /// 2026-09-06 12:00 UTC, a Sunday.
    private let noon = Date(timeIntervalSince1970: 1_788_696_000)
    private let chat = "d5dff4f0-3038-4ed6-81d6-ddccee879027"
    private let utc: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        calendar.locale = Locale(identifier: "en_US_POSIX")
        return calendar
    }()

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("JSONLChatNamesTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private func turn(in chat: String) -> String {
        """
        {"type":"assistant","isSidechain":false,"sessionId":"\(chat)",\
        "timestamp":"\(CodexRollout.stamp(noon.addingTimeInterval(-3_600)))",\
        "message":{"id":"msg_\(chat.prefix(8))","model":"claude-sonnet-4-5",\
        "usage":{"input_tokens":1000,"output_tokens":0,"cache_read_input_tokens":0,\
        "cache_creation":{"ephemeral_5m_input_tokens":0,"ephemeral_1h_input_tokens":0}}}}
        """
    }

    private func aiTitle(_ title: String, chat: String) -> String {
        #"{"type":"ai-title","aiTitle":"\#(title)","sessionId":"\#(chat)"}"#
    }

    private func write(_ lines: [String], chat: String) throws {
        let folder = projects.appendingPathComponent("-Users-tester-Projects-alpha", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data((lines.joined(separator: "\n") + "\n").utf8)
            .write(to: folder.appendingPathComponent("\(chat).jsonl"))
    }

    private func log() -> JSONLAggregator {
        JSONLAggregator(rootURL: projects, cacheURL: cacheURL, saveInterval: 0, calendar: utc)
    }

    /// What History calls each chat, by session id.
    private func titles(_ log: JSONLAggregator) async -> [String: String] {
        let chats = await log.sessions(from: noon.addingTimeInterval(-86_400), to: noon)
        return Dictionary(uniqueKeysWithValues: chats.compactMap { chat in chat.title.map { (chat.id, $0) } })
    }

    /// The cache as a first run saved it, changed by `edit`, and what a second run calls the chats.
    /// The second run opens no transcript.
    private func titlesAfterARelaunch(
        edit: (inout [String: Any]) throws -> Void = { _ in }
    ) async throws -> [String: String] {
        let first = log()
        await first.refresh(now: noon)
        await first.flushCache()
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: cacheURL)) as? [String: Any])
        try edit(&json)
        try JSONSerialization.data(withJSONObject: json).write(to: cacheURL)
        let second = log()
        await second.refresh(now: noon)
        let parsed = await second.filesParsedInLastScan
        XCTAssertEqual(parsed, 0, "the cache answers, no transcript is opened")
        return await titles(second)
    }

    // MARK: - Cleaned where they enter

    func testANameLosesWhatDoesNotShowAndItsLineBreaks() {
        XCTAssertEqual(SessionTitle.clean("fix\u{1B}]52;c;eA==\u{07}\u{202E}auth"), "fix]52;c;eA==auth")
        XCTAssertEqual(SessionTitle.clean("  Fix\n the\tring "), "Fix the ring")
        XCTAssertEqual(SessionTitle.clean("a \u{200B} b"), "a b", "what went leaves no double space")
        XCTAssertEqual(SessionTitle.clean("Ответить на приветствие"), "Ответить на приветствие")
        // The last three are the Hangul filler, the blank Braille pattern and the object replacement
        // character: a letter and two symbols by category, and none of them draws anything.
        for nothing in ["", "  \n", "\u{200B}\u{202E}", "\u{200D} ", "\u{3164}", "\u{2800} \u{2800}", "\u{FFFC}\n"] {
            XCTAssertNil(SessionTitle.clean(nothing), "a name nobody can see is no name")
        }
        XCTAssertNil(SessionTitle.clean(nil))
    }

    func testALongNameIsCutAtEightyCharactersAndSaysSo() throws {
        let long = try XCTUnwrap(SessionTitle.clean(String(repeating: "a", count: 200)))
        XCTAssertEqual(long, String(repeating: "a", count: 79) + "…")
        XCTAssertEqual(SessionTitle.clean(String(repeating: "a", count: 80))?.count, 80, "eighty fit")
        XCTAssertEqual(SessionTitle.clean(long), long, "a cleaned name comes back as it is")
        // One letter can carry any number of marks, so characters alone bound nothing.
        XCTAssertEqual(SessionTitle.clean("fix a" + String(repeating: "\u{0301}", count: 5_000)), "fix…")
    }

    func testATitleInTheLogIsCleaned() async throws {
        try write([turn(in: chat), aiTitle("Fix\\u202e the\\u001b[31m ring", chat: chat)], chat: chat)
        let log = log()
        await log.refresh(now: noon)
        let found = await titles(log)
        XCTAssertEqual(found[chat], "Fix the[31m ring")
    }

    /// The names of an older version's cache are what the log wrote, and nothing reads them again.
    func testANameCachedAsTheLogWroteItIsCleanedOnTheNextLaunch() async throws {
        try write([turn(in: chat), aiTitle("Fix the ring", chat: chat)], chat: chat)
        let id = chat
        let found = try await titlesAfterARelaunch { $0["titles"] = [id: "Fix\u{202E} the\n ring"] }
        XCTAssertEqual(found[chat], "Fix the ring")
    }
}
