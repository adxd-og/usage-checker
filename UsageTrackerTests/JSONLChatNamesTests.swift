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
    private let otherChat = "90a2e89b-86f7-438b-bbb1-d0b5735809e3"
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

    private func customTitle(_ title: String, chat: String) -> String {
        #"{"type":"custom-title","customTitle":"\#(title)","sessionId":"\#(chat)"}"#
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

    /// The Hangul fillers, the blank Braille pattern, the object replacement character and a code point
    /// reserved for more of the kind: they draw nothing, and stand where a letter would.
    func testWhatDrawsABlankInANameIsASpace() {
        for blank in ["\u{3164}", "\u{FFA0}", "\u{115F}", "\u{1160}", "\u{2800}", "\u{FFFC}", "\u{2065}"] {
            let what = "U+" + String(blank.unicodeScalars.first!.value, radix: 16, uppercase: true)
            for (raw, name) in [
                (String(repeating: blank, count: 80) + "ring", "ring"),
                (String(repeating: blank, count: 40) + "Fix the ring", "Fix the ring"),
                ("Fix\(blank)the \(blank)\(blank) ring \(blank)", "Fix the ring"),
                (String(repeating: blank, count: 80), nil),
            ] {
                XCTAssertEqual(SessionTitle.clean(raw), name, what)
                XCTAssertEqual(SessionTitle.clean(name), name, "a cleaned name comes back as it is")
            }
        }
    }

    /// The joiners, the variation selectors and the combining grapheme joiner draw nothing either, but
    /// they belong to the letter or the emoji beside them.
    func testAJoinerInsideAWordStaysWhereItIs() {
        for name in ["Fix the 👩\u{200D}💻 ring ❤\u{FE0F}", "می\u{200C}خواهم", "c\u{034F}h"] {
            XCTAssertEqual(SessionTitle.clean(name), name)
        }
        XCTAssertEqual(
            SessionTitle.clean("\u{2800}👩\u{200D}💻\u{3164}❤\u{FE0F}\u{3164}"), "👩\u{200D}💻 ❤\u{FE0F}"
        )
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

    /// The names you gave go through the same rule on the way back, and one with nothing to see is no
    /// name: the chat goes by its generated title again.
    func testANameYouGaveIsCleanedOnTheNextLaunchToo() async throws {
        try write([turn(in: chat), customTitle("auth", chat: chat)], chat: chat)
        try write([turn(in: otherChat), aiTitle("Fix the ring", chat: otherChat)], chat: otherChat)
        let (id, otherID) = (chat, otherChat)
        let found = try await titlesAfterARelaunch {
            $0["customTitles"] = [id: "auth\u{07} \u{200B} refactor", otherID: "\u{3164}\u{200B} \u{2800}"]
        }
        XCTAssertEqual(found, [chat: "auth refactor", otherChat: "Fix the ring"])
    }

    // MARK: - The name you gave it

    /// By kind, not by order: in the one transcript of this Mac that holds both, the generated
    /// title comes last.
    func testTheNameYouGaveAChatWinsWhicheverCameLast() async throws {
        try write([
            turn(in: chat), customTitle("auth refactor", chat: chat), aiTitle("Refactor the sign-in", chat: chat),
        ], chat: chat)
        try write([
            turn(in: otherChat), aiTitle("Refactor the ring", chat: otherChat), customTitle("ring", chat: otherChat),
        ], chat: otherChat)
        let log = log()
        await log.refresh(now: noon)
        let found = await titles(log)
        XCTAssertEqual(found, [chat: "auth refactor", otherChat: "ring"])
    }

    func testTheLastNameYouGaveWinsAndAnEmptyOneIsNoName() async throws {
        try write([
            turn(in: chat), customTitle("auth", chat: chat), customTitle("auth refactor", chat: chat),
            customTitle("", chat: chat),
        ], chat: chat)
        let log = log()
        await log.refresh(now: noon)
        let found = await titles(log)
        XCTAssertEqual(found[chat], "auth refactor")
    }

    func testLimitsCallsTheChatByThatNameToo() async throws {
        try write([
            turn(in: chat), customTitle("auth refactor", chat: chat), aiTitle("Refactor the sign-in", chat: chat),
        ], chat: chat)
        let log = log()
        await log.refresh(now: noon)
        let turns = await log.turnCosts(from: noon.addingTimeInterval(-86_400), to: noon)
        XCTAssertEqual(turns.titles, [chat: "auth refactor"])
    }

    func testTheNameYouGaveSurvivesARelaunch() async throws {
        try write([
            turn(in: chat), customTitle("auth refactor", chat: chat), aiTitle("Refactor the sign-in", chat: chat),
        ], chat: chat)
        let found = try await titlesAfterARelaunch()
        XCTAssertEqual(found[chat], "auth refactor")
    }

    /// 4.4.0's cache has no such key and the same version: it is kept, not read again.
    func testACacheFromBeforeTheKeyIsStillGood() async throws {
        try write([
            turn(in: chat), customTitle("auth refactor", chat: chat), aiTitle("Refactor the sign-in", chat: chat),
        ], chat: chat)
        let found = try await titlesAfterARelaunch { cache in
            let kept = cache.removeValue(forKey: "customTitles")
            XCTAssertNotNil(kept, "the key the cache keeps them under")
        }
        XCTAssertEqual(found[chat], "Refactor the sign-in", "until the chat is written to again")
    }
}
