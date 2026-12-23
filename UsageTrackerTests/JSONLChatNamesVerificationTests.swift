import XCTest
@testable import Omelette

/// Spec 2026-12-23 features 4.5 § F4, what the builder's `JSONLChatNamesTests` leave out: a chat
/// that only you named, and the names of the older cache version whose chats are carried over
/// ("Names are cleaned where they enter").
final class JSONLChatNamesVerificationTests: XCTestCase {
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
            .appendingPathComponent("JSONLChatNamesVerificationTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: projects, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private var transcript: URL {
        projects.appendingPathComponent("-Users-tester-Projects-alpha", isDirectory: true)
            .appendingPathComponent("\(chat).jsonl")
    }

    private var turn: String {
        """
        {"type":"assistant","isSidechain":false,"sessionId":"\(chat)",\
        "timestamp":"\(CodexRollout.stamp(noon.addingTimeInterval(-3_600)))",\
        "message":{"id":"msg_a","model":"claude-sonnet-4-5",\
        "usage":{"input_tokens":1000,"output_tokens":0,"cache_read_input_tokens":0,\
        "cache_creation":{"ephemeral_5m_input_tokens":0,"ephemeral_1h_input_tokens":0}}}}
        """
    }

    private func customTitle(_ title: String) -> String {
        #"{"type":"custom-title","customTitle":"\#(title)","sessionId":"\#(chat)"}"#
    }

    private func write(_ lines: [String]) throws {
        try FileManager.default.createDirectory(
            at: transcript.deletingLastPathComponent(), withIntermediateDirectories: true
        )
        try Data((lines.joined(separator: "\n") + "\n").utf8).write(to: transcript)
    }

    private func log() -> JSONLAggregator {
        JSONLAggregator(rootURL: projects, cacheURL: cacheURL, saveInterval: 0, calendar: utc)
    }

    /// Claude Code writes an `ai-title` in its own time; a chat renamed before that has none.
    func testAChatOnlyYouNamedHasThatNameForItsLiveRow() async throws {
        try write([turn, customTitle("auth refactor")])
        let gathered = await StatusCosts.gather(serviceIDs: ["claude"], now: noon, claude: log())
        XCTAssertEqual(
            gathered.names[AgentSession.makeID(source: .claude, sessionID: chat)],
            ChatName(custom: "auth refactor")
        )
    }

    /// A version 6 cache keeps its chats while the transcripts are read again. A chat whose
    /// transcript is gone has no other source for its name than that file.
    func testANameCarriedOverFromAVersionSixCacheIsCleaned() async throws {
        let stamp = ISO8601DateFormatter().string(from: noon.addingTimeInterval(-40 * 86_400))
        let day = ISO8601DateFormatter().string(from: utc.startOfDay(for: noon.addingTimeInterval(-40 * 86_400)))
        let tokens: [String: Any] = [
            "input": 100, "output": 0, "cacheRead": 0, "cacheWrite5m": 0, "cacheWrite1h": 0, "thinking": 0,
        ]
        let snapshot: [String: Any] = [
            "version": 6,
            "root": projects.path,
            "savedAt": ISO8601DateFormatter().string(from: noon),
            "fileMarks": [String: Any](),
            "recentTurns": [Any](),
            "oldDays": [Any](),
            "seenMessageIDs": [Any](),
            "sessions": [chat: [
                "projectSlug": "-Users-tester-Projects-alpha",
                "firstAt": stamp,
                "lastAt": stamp,
                "days": [["day": day, "turns": 1, "tokens": tokens, "mainTokens": tokens]],
                "agents": [String: Any](),
                "byModel": [String: Any](),
            ]],
            "titles": [chat: "Fix\u{202E} the\n ring"],
            "firstPrompts": [String: Any](),
        ]
        try JSONSerialization.data(withJSONObject: snapshot).write(to: cacheURL)

        let log = log()
        await log.refresh(now: noon)
        let found = await log.sessions(from: noon.addingTimeInterval(-90 * 86_400), to: noon)
        XCTAssertEqual(found.map(\.title), ["Fix the ring"])
    }
}
