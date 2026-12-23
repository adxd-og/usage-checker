import XCTest
@testable import Omelette

/// Spec 2026-12-23 backlog closure § P5, item 8: the horizons of one asked moment, to the
/// second, and a moment that falls between the two records of one response. Dollars are the
/// built-in $3 input / $15 output per million of Sonnet 4.5.
final class JSONLAggregatorClockVerificationTests: XCTestCase {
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
            .appendingPathComponent("JSONLAggregatorClockVerificationTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        ModelPricing.updateDynamic([:])
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    private func turn(_ id: String, at date: Date, input: Int, output: Int = 0) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return """
        {"type":"assistant","isSidechain":false,"sessionId":"d5dff4f0-3038-4ed6-81d6-ddccee879027",\
        "timestamp":"\(formatter.string(from: date))",\
        "message":{"id":"\(id)","model":"claude-sonnet-4-5","role":"assistant",\
        "usage":{"input_tokens":\(input),"output_tokens":\(output),"cache_read_input_tokens":0,\
        "cache_creation":{"ephemeral_5m_input_tokens":0,"ephemeral_1h_input_tokens":0}}}}
        """
    }

    private func write(_ lines: [String]) throws {
        let folder = root.appendingPathComponent("-Users-tester-Projects-alpha", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data(lines.map { $0 + "\n" }.joined().utf8).write(to: folder.appendingPathComponent("session.jsonl"))
    }

    private func aggregator() -> JSONLAggregator {
        JSONLAggregator(rootURL: root, cacheURL: nil, calendar: utc)
    }

    /// The single turns around `date`: a turn folded into its day is not among them.
    private func single(_ claude: JSONLAggregator, at date: Date) async -> Int {
        await claude.usage(from: date.addingTimeInterval(-0.5), to: date.addingTimeInterval(0.5)).turns
    }

    func testATurnIsASingleTurnAtThirtyOneDaysToTheSecondAndOnlyInItsDayASecondLater() async throws {
        let ran = now.addingTimeInterval(-31 * 86_400)
        try write([turn("msg_edge", at: ran, input: 1_000_000)])

        let onTheEdge = aggregator()
        await onTheEdge.refresh(now: now)
        let atTheEdge = await single(onTheEdge, at: ran)
        XCTAssertEqual(atTheEdge, 1, "exactly 31 days old, read for the first time")
        await onTheEdge.refresh(now: now.addingTimeInterval(1))
        let after = await single(onTheEdge, at: ran)
        XCTAssertEqual(after, 0, "a second later it is its day's")

        let late = aggregator()
        await late.refresh(now: now.addingTimeInterval(1))
        let firstReadLate = await single(late, at: ran)
        XCTAssertEqual(firstReadLate, 0)

        for claude in [onTheEdge, late] {
            let b = await claude.breakdown(now: now.addingTimeInterval(1))
            XCTAssertEqual(b.daily.map(\.turns), [1])
            XCTAssertEqual(b.daily.first?.totalCost ?? 0, 3, accuracy: 1e-9, "the dollars do not move with the fold")
        }
    }

    func testAFoldTakesTheOlderTurnAndLeavesTheOneExactlyThirtyOneDaysOld() async throws {
        let ran = now.addingTimeInterval(-31 * 86_400)
        try write([
            turn("msg_older", at: ran.addingTimeInterval(-1), input: 2_000_000),
            turn("msg_edge", at: ran, input: 1_000_000),
        ])
        let claude = aggregator()
        await claude.refresh(now: now.addingTimeInterval(-60))
        await claude.refresh(now: now)
        let left = await claude.usage(from: ran.addingTimeInterval(-5), to: ran.addingTimeInterval(5))
        XCTAssertEqual(left.turns, 1, "a second older, and only that one, has gone into its day")
        XCTAssertEqual(left.cost, 3, accuracy: 1e-9)
    }

    func testTheWeekAndTheMonthHoldATurnExactlyOnTheirEdge() async throws {
        try write([
            turn("msg_7d", at: now.addingTimeInterval(-7 * 86_400), input: 1_000_000),
            turn("msg_7d1s", at: now.addingTimeInterval(-7 * 86_400 - 1), input: 2_000_000),
            turn("msg_30d", at: now.addingTimeInterval(-30 * 86_400), input: 4_000_000),
            turn("msg_30d1s", at: now.addingTimeInterval(-30 * 86_400 - 1), input: 8_000_000),
        ])
        let claude = aggregator()
        await claude.refresh(now: now)
        let b = await claude.breakdown(now: now)
        XCTAssertEqual(b.weekCost, 3, accuracy: 1e-9)
        XCTAssertEqual(b.monthCost, 21, accuracy: 1e-9)
    }

    func testAResponseWhoseLaterRecordIsStampedAfterTheMomentAskedIsPricedOnceByThatRecord() async throws {
        let first = turn("msg_two", at: now.addingTimeInterval(-10), input: 1_000_000, output: 2)
        let last = turn("msg_two", at: now.addingTimeInterval(10), input: 1_000_000, output: 1_000_000)

        try write([first])
        let growing = aggregator()
        await growing.refresh(now: now)
        let provisional = await growing.breakdown(now: now)
        XCTAssertEqual(provisional.todayCost, 3.00003, accuracy: 1e-9)

        try write([first, last])
        await growing.refresh(now: now)
        let whole = aggregator()
        await whole.refresh(now: now)
        for claude in [growing, whole] {
            let b = await claude.breakdown(now: now)
            XCTAssertEqual(b.todayTurns, 1)
            XCTAssertEqual(b.todayTokens, 2_000_000)
            XCTAssertEqual(b.todayCost, 18, accuracy: 1e-9)
        }
    }
}
