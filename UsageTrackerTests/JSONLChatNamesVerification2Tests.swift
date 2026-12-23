import XCTest
@testable import Omelette

/// Spec 2026-12-23 features 4.5 § F4, "Names are cleaned where they enter … and cut at 80
/// characters", after the fix round: what draws a blank is collapsed and trimmed first and the cut
/// comes after, and a cleaned name comes back as it is.
final class JSONLChatNamesVerification2Tests: XCTestCase {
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
            .appendingPathComponent("JSONLChatNamesVerification2Tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: projects, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    func testABlankAtTheCutIsGoneBeforeTheNameIsMeasured() {
        let a = { String(repeating: "a", count: $0) }
        for blank in ["\u{3164}", "\u{2800}"] {
            for (raw, name) in [
                (a(79) + blank, a(79)),
                (a(80) + blank, a(80)),
                (a(80) + blank + blank + " " + blank, a(80)),
                (blank + a(80), a(80)),
                (a(77) + blank + blank + "bb", a(77) + " bb"),
                (a(78) + blank + "bbbb", a(78) + "…"),
                (a(79) + blank + "b", a(79) + "…"),
                (a(81) + blank, a(79) + "…"),
            ] {
                XCTAssertEqual(SessionTitle.clean(raw), name, "\(raw.count) scalars in")
                XCTAssertEqual(SessionTitle.clean(name), name)
            }
        }
    }

    /// "A name made only of characters that draw nothing is no name." The marks and the variation
    /// selectors are not made spaces, so a name of them alone is still there after the cleaning.
    func testANameOfMarksThatDrawNothingAloneIsNoName() {
        for nothing in ["\u{FE0F}", "\u{034F}", "\u{17B4}\u{17B5}", "\u{FE0F} \u{034F}", "\u{180B}", "\u{E0100}"] {
            let what = nothing.unicodeScalars.map { String($0.value, radix: 16) }.joined(separator: " ")
            XCTAssertNil(SessionTitle.clean(nothing), what)
        }
    }

    /// Names made of everything the rule treats differently, long enough to be cut, from a fixed
    /// seed: whatever comes out is within the caps and comes back unchanged.
    func testACleanedNameOfAnyMixtureComesBackAsItIs() {
        let pieces = [
            "a", "ring", "é", "e", "\u{0301}", " ", "  ", "\t", "\r\n", "\u{00A0}", "\u{3000}",
            "\u{200B}", "\u{200C}", "\u{200D}", "\u{FE0F}", "\u{034F}", "\u{17B4}", "\u{3164}",
            "\u{FFA0}", "\u{115F}", "\u{2800}", "\u{FFFC}", "\u{2065}", "\u{0D4E}", "\u{1100}",
            "👩", "💻", "🇱", "…", ".", "?", "\u{1B}", "\u{202E}",
        ]
        var seed: UInt64 = 0x2026_1223
        func next(_ bound: Int) -> Int {
            seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Int((seed >> 33) % UInt64(bound))
        }
        var broken: [[String]] = []
        for _ in 0..<4_000 {
            let raw = (0..<next(140)).map { _ in pieces[next(pieces.count)] }.joined()
            guard let name = SessionTitle.clean(raw) else { continue }
            let again = SessionTitle.clean(name)
            if again?.unicodeScalars.elementsEqual(name.unicodeScalars) != true
                || name.count > SessionTitle.limit
                || name.unicodeScalars.count > SessionTitle.limit * 4 {
                broken.append(raw.unicodeScalars.map { String($0.value, radix: 16) })
            }
        }
        XCTAssertEqual(broken.count, 0, "first: \(broken.first ?? [])")
    }

    /// A cache can hold any length: the name you gave is cut on the way back as it is in the log.
    func testAVeryLongNameYouGaveIsCutWhenTheCacheIsReadBack() async throws {
        let folder = projects.appendingPathComponent("-Users-tester-Projects-alpha", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let turn = """
        {"type":"assistant","isSidechain":false,"sessionId":"\(chat)",\
        "timestamp":"\(CodexRollout.stamp(noon.addingTimeInterval(-3_600)))",\
        "message":{"id":"msg_a","model":"claude-sonnet-4-5",\
        "usage":{"input_tokens":1000,"output_tokens":0,"cache_read_input_tokens":0,\
        "cache_creation":{"ephemeral_5m_input_tokens":0,"ephemeral_1h_input_tokens":0}}}}
        """
        let custom = #"{"type":"custom-title","customTitle":"auth","sessionId":"\#(chat)"}"#
        try Data((turn + "\n" + custom + "\n").utf8).write(to: folder.appendingPathComponent("\(chat).jsonl"))
        let first = JSONLAggregator(rootURL: projects, cacheURL: cacheURL, saveInterval: 0, calendar: utc)
        await first.refresh(now: noon)
        await first.flushCache()
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: cacheURL)) as? [String: Any])
        json["customTitles"] = [chat: String(repeating: "a", count: 2_000)]
        try JSONSerialization.data(withJSONObject: json).write(to: cacheURL)

        let second = JSONLAggregator(rootURL: projects, cacheURL: cacheURL, saveInterval: 0, calendar: utc)
        await second.refresh(now: noon)
        let names = await second.chatNames()
        XCTAssertEqual(names[chat]?.custom, String(repeating: "a", count: 79) + "…")
    }
}
