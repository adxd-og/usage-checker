import XCTest
@testable import Omelette

/// Spec 2026-12-23 backlog closure § P5, item 8: Claude's log is read, pruned and summed as of one
/// moment, the caller's. Every horizon is pinned by a turn that a real clock would put on its other
/// side: the day, the week, the month, the 31 days of single turns, the 92 days of chats, the year
/// of days and of transcripts, and the two of the read-back. Only the save throttle keeps real time.
/// Lines are shaped as Claude Code writes them, ids and paths scrubbed; dollars are the offline
/// table's $3 per million of Sonnet 4.5's input.
final class JSONLAggregatorClockTests: XCTestCase {
    private var root: URL!
    /// 2026-09-06 12:00 UTC, a Sunday.
    private let now = Date(timeIntervalSince1970: 1_788_696_000)
    /// 2024-09-08 12:00 UTC, a Sunday too. More than a year before any run of this suite, so each
    /// horizon counted from the real clock lies after everything these fixtures hold.
    private let longAgo = Date(timeIntervalSince1970: 1_725_796_800)

    private let slug = "-Users-tester-Projects-alpha"
    private let chatA = "d5dff4f0-3038-4ed6-81d6-ddccee879027"
    private let chatB = "4c1f7e2a-9b3d-4e8f-a6c5-2d7b9e0f1a34"

    /// Beside the log root, never inside it.
    private var cacheURL: URL {
        root.deletingLastPathComponent().appendingPathComponent("\(root.lastPathComponent)-cost-cache.json")
    }

    nonisolated(unsafe) private static let iso: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        f.timeZone = TimeZone(identifier: "UTC")
        return f
    }()

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("JSONLAggregatorClockTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
        try? FileManager.default.removeItem(at: cacheURL)
    }

    // MARK: - Helpers

    private func calendar(_ zone: String = "UTC") -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: zone)!
        calendar.locale = Locale(identifier: "en_US_POSIX")
        return calendar
    }

    /// Midnight UTC of a date.
    private func day(_ year: Int, _ month: Int, _ day: Int) -> Date {
        calendar().date(from: DateComponents(year: year, month: month, day: day))!
    }

    private func days(_ count: Double, before date: Date) -> Date {
        date.addingTimeInterval(-count * 86_400)
    }

    private func aggregator(
        zone: String = "UTC", cached: Bool = false, saveInterval: TimeInterval = 0
    ) -> JSONLAggregator {
        JSONLAggregator(
            rootURL: root, cacheURL: cached ? cacheURL : nil, saveInterval: saveInterval, calendar: calendar(zone)
        )
    }

    private func turn(_ id: String, at date: Date, input: Int, chat: String) -> String {
        """
        {"type":"assistant","isSidechain":false,"sessionId":"\(chat)",\
        "timestamp":"\(Self.iso.string(from: date))",\
        "message":{"id":"\(id)","model":"claude-sonnet-4-5","role":"assistant",\
        "usage":{"input_tokens":\(input),"output_tokens":0,"cache_read_input_tokens":0,\
        "cache_creation":{"ephemeral_5m_input_tokens":0,"ephemeral_1h_input_tokens":0}}}}
        """
    }

    private func prompt(_ text: String, at date: Date, chat: String) -> String {
        """
        {"type":"user","isSidechain":false,"sessionId":"\(chat)",\
        "timestamp":"\(Self.iso.string(from: date))",\
        "message":{"role":"user","content":"\(text)"},"origin":{"kind":"human"},"promptSource":"typed"}
        """
    }

    private func compaction(at date: Date, chat: String) -> String {
        """
        {"type":"system","subtype":"compact_boundary","isSidechain":false,"sessionId":"\(chat)",\
        "timestamp":"\(Self.iso.string(from: date))","content":"Conversation compacted",\
        "compactMetadata":{"trigger":"manual","preTokens":926842,"postTokens":25865}}
        """
    }

    /// Writes one transcript; `modified` is when Claude Code last wrote to it.
    private func write(_ lines: [String], file: String = "session.jsonl", modified: Date? = nil) throws {
        let folder = root.appendingPathComponent(slug, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent(file)
        try Data(lines.map { $0 + "\n" }.joined().utf8).write(to: url)
        if let modified {
            try FileManager.default.setAttributes([.modificationDate: modified], ofItemAtPath: url.path)
        }
    }

    // MARK: - Today, the week, the month

    func testTodayTheWeekAndTheMonthAreCutAtTheMomentAsked() async throws {
        try write([
            turn("msg_40d", at: days(40, before: now), input: 8_000_000, chat: chatA),
            turn("msg_8d", at: days(8, before: now), input: 4_000_000, chat: chatA),
            turn("msg_3d", at: days(3, before: now), input: 2_000_000, chat: chatA),
            turn("msg_today", at: now.addingTimeInterval(-3_600), input: 1_000_000, chat: chatA),
        ])
        let claude = aggregator()
        await claude.refresh(now: now)
        let b = await claude.breakdown(now: now)

        XCTAssertEqual(b.todayCost, 3, accuracy: 1e-9)
        XCTAssertEqual(b.todayTokens, 1_000_000)
        XCTAssertEqual(b.todayTurns, 1)
        XCTAssertEqual(b.weekCost, 9, accuracy: 1e-9, "today and 3 days ago")
        XCTAssertEqual(b.monthCost, 21, accuracy: 1e-9, "and 8 days ago")
        XCTAssertEqual(b.projectsWeek.map(\.turns), [2])
        XCTAssertEqual(b.projectsMonth.map(\.turns), [3])
        XCTAssertEqual(b.daily.map(\.day), [day(2026, 7, 28), day(2026, 8, 29), day(2026, 9, 3), day(2026, 9, 6)])
        XCTAssertEqual(b.daily.map(\.totalTokens), [8_000_000, 4_000_000, 2_000_000, 1_000_000])
        XCTAssertEqual(b.updatedAt, now)
    }

    func testTheDayStartsAtTheCalendarsMidnightNotUTCs() async throws {
        // 00:00 on 6 September in New York, four hours into the day in UTC.
        let midnight = now.addingTimeInterval(-8 * 3_600)
        try write([
            turn("msg_before", at: midnight.addingTimeInterval(-1), input: 2_000_000, chat: chatA),
            turn("msg_at", at: midnight, input: 1_000_000, chat: chatA),
        ])
        let newYork = aggregator(zone: "America/New_York")
        await newYork.refresh(now: now)
        let there = await newYork.breakdown(now: now)
        XCTAssertEqual(there.todayCost, 3, accuracy: 1e-9, "a second before midnight is yesterday")
        XCTAssertEqual(there.daily.map(\.day), [midnight.addingTimeInterval(-86_400), midnight])
        XCTAssertEqual(there.daily.map(\.totalTokens), [2_000_000, 1_000_000])
        let onTheStroke = await newYork.breakdown(now: midnight)
        XCTAssertEqual(onTheStroke.todayCost, 3, accuracy: 1e-9)

        let utc = aggregator()
        await utc.refresh(now: now)
        let here = await utc.breakdown(now: now)
        XCTAssertEqual(here.todayCost, 9, accuracy: 1e-9, "both on 6 September in UTC")
        XCTAssertEqual(here.daily.count, 1)
    }

    // MARK: - What a refresh keeps

    func testAMonthLaterTheTurnIsFoldedAndItsDayAndChatStay() async throws {
        try write([turn("msg_one", at: now.addingTimeInterval(-3_600), input: 1_000_000, chat: chatA)])
        let claude = aggregator()
        await claude.refresh(now: now)
        let single = await claude.usage(from: now.addingTimeInterval(-7_200), to: now)
        XCTAssertEqual(single.turns, 1)

        let later = now.addingTimeInterval(32 * 86_400)
        await claude.refresh(now: later)
        let folded = await claude.usage(from: now.addingTimeInterval(-7_200), to: now)
        XCTAssertEqual(folded.turns, 0, "older than 31 days: no longer a turn of its own")
        let b = await claude.breakdown(now: later)
        XCTAssertEqual(b.monthCost, 0)
        XCTAssertEqual(b.daily.map(\.day), [day(2026, 9, 6)])
        XCTAssertEqual(b.daily.first?.totalCost ?? 0, 3, accuracy: 1e-9)
        let chats = await claude.sessions(from: now, to: now)
        XCTAssertEqual(chats.map(\.id), [chatA])
    }

    func testTheYearOfTranscriptsAndDaysIsCountedBackFromTheRefresh() async throws {
        let inTheYear = days(200, before: longAgo)
        try write([turn("msg_200d", at: inTheYear, input: 1_000_000, chat: chatA)], file: "old.jsonl", modified: inTheYear)
        try write([
            turn("msg_400d", at: days(400, before: longAgo), input: 4_000_000, chat: chatB),
            turn("msg_today", at: longAgo.addingTimeInterval(-3_600), input: 2_000_000, chat: chatB),
        ], file: "new.jsonl", modified: longAgo)

        let claude = aggregator()
        await claude.refresh(now: longAgo)
        let opened = await claude.filesParsedInLastScan
        XCTAssertEqual(opened, 2, "200 days untouched is inside the year")
        let b = await claude.breakdown(now: longAgo)
        XCTAssertEqual(b.daily.map(\.day), [day(2024, 2, 21), day(2024, 9, 8)], "400 days ago is outside it")
        XCTAssertEqual(b.daily.map(\.totalTokens), [1_000_000, 2_000_000])
        XCTAssertEqual(b.todayCost, 6, accuracy: 1e-9)
    }

    func testAChatIsListedForNinetyTwoDaysBeforeTheRefresh() async throws {
        try write([turn("msg_60d", at: days(60, before: longAgo), input: 1_000_000, chat: chatA)], file: "a.jsonl")
        try write([turn("msg_100d", at: days(100, before: longAgo), input: 1_000_000, chat: chatB)], file: "b.jsonl")
        let claude = aggregator()
        await claude.refresh(now: longAgo)
        let chats = await claude.sessions(from: days(120, before: longAgo), to: longAgo)
        XCTAssertEqual(chats.map(\.id), [chatA])
    }

    // MARK: - Compactions and prompts

    /// A chat of the last two hours before `longAgo`, compacted once.
    private var compactedChat: [String] {
        [
            prompt("Fix the flaky reset test", at: longAgo.addingTimeInterval(-7_200), chat: chatA),
            turn("msg_a1", at: longAgo.addingTimeInterval(-7_000), input: 1_000, chat: chatA),
            compaction(at: longAgo.addingTimeInterval(-3_600), chat: chatA),
            turn("msg_a2", at: longAgo.addingTimeInterval(-1_800), input: 1_000, chat: chatA),
        ]
    }

    private func assertTheChatsEvents(
        of claude: JSONLAggregator, file: StaticString = #filePath, line: UInt = #line
    ) async {
        let log = await claude.turnCosts(from: longAgo.addingTimeInterval(-10_800), to: longAgo)
        XCTAssertEqual(log.turns.count, 2, file: file, line: line)
        XCTAssertEqual(log.compactions, [chatA: [longAgo.addingTimeInterval(-3_600)]], file: file, line: line)
        XCTAssertEqual(
            log.prompts[chatA],
            [ChatPrompt(at: longAgo.addingTimeInterval(-7_200), text: "Fix the flaky reset test")],
            file: file, line: line
        )
    }

    func testAChatsEventsAreKeptForTheMonthBeforeTheRefresh() async throws {
        try write(compactedChat, modified: longAgo)
        let claude = aggregator()
        await claude.refresh(now: longAgo)
        await assertTheChatsEvents(of: claude)
    }

    func testACacheWithoutEventsIsReadBackForTheMonthBeforeTheRefresh() async throws {
        try write(compactedChat, modified: longAgo)
        await aggregator(cached: true).refresh(now: longAgo)
        // The cache as a build from before chats' events were kept left it: the two under keys
        // this build does not read. Edited as text, since the cached ids are 64-bit.
        let text = try String(contentsOf: cacheURL, encoding: .utf8)
        XCTAssertTrue(text.contains(#""compactions":"#) && text.contains(#""prompts":"#))
        try Data(text
            .replacingOccurrences(of: #""compactions":"#, with: #""compactionsBefore":"#)
            .replacingOccurrences(of: #""prompts":"#, with: #""promptsBefore":"#).utf8
        ).write(to: cacheURL)

        let relaunched = aggregator(cached: true)
        await relaunched.refresh(now: longAgo)
        let readBack = await relaunched.chatEventsReadBack
        XCTAssertNotNil(readBack, "the transcript was written inside the month before the refresh")
        await readBack?.value
        let opened = await relaunched.filesParsedInLastScan
        XCTAssertEqual(opened, 0)
        await assertTheChatsEvents(of: relaunched)
    }

    // MARK: - The save

    func testTheSaveThrottleKeepsTheRealClock() async throws {
        let first = turn("msg_1", at: now.addingTimeInterval(-3_600), input: 1_000, chat: chatA)
        try write([first])
        let claude = aggregator(cached: true, saveInterval: 300)
        await claude.refresh(now: now)
        let saved = try Data(contentsOf: cacheURL)
        try write([first, turn("msg_2", at: now, input: 1_000, chat: chatA)])
        await claude.refresh(now: now.addingTimeInterval(3_600))
        let usage = await claude.usage(from: now.addingTimeInterval(-7_200), to: now)
        XCTAssertEqual(usage.turns, 2)
        XCTAssertEqual(
            try Data(contentsOf: cacheURL), saved,
            "an hour of the log's time, a moment of real time: not written again"
        )
    }
}
