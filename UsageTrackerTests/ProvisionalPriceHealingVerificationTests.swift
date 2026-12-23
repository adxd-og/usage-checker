import XCTest
@testable import Omelette

/// Spec 2026-12-23 backlog closure § P5, item 11, and the amendments' A1 and A2, through the
/// whole path: the previous version's file on disk, the refresher, the Claude log and its cost
/// cache, across two relaunches. A turn the provisional table priced is priced again, once, by
/// the answer; every sum moves by exactly the difference; a turn the built-in table priced keeps
/// its dollars. Lines are shaped as Claude Code writes them.
final class ProvisionalPriceHealingVerificationTests: XCTestCase {
    private var directory: URL!
    private var root: URL { directory.appendingPathComponent("projects", isDirectory: true) }
    private var costCache: URL { directory.appendingPathComponent("cost-cache.json") }
    private var older: URL { directory.appendingPathComponent("models-dev-pricing-v3.json") }
    private var current: URL { directory.appendingPathComponent("models-dev-pricing-v4.json") }
    /// 2026-09-06 12:00 UTC, a Sunday.
    private let now = Date(timeIntervalSince1970: 1_788_696_000)
    private let utc: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        calendar.locale = Locale(identifier: "en_US_POSIX")
        return calendar
    }()

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("ProvisionalPriceHealingVerificationTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        forgetTheLiveTables()
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
        forgetTheLiveTables()
    }

    /// What a new process starts with.
    private func forgetTheLiveTables() {
        ModelPricing.updateDynamic([:])
        MistralModelPricing.update([:])
    }

    private func rate(input: Double, output: Double) -> ModelPrice {
        ModelPrice(inputPerM: input, outputPerM: output, cacheReadPerM: 0.2, cacheCreate5mPerM: 2.5, cacheCreate1hPerM: 4)
    }

    private func turn(_ id: String, model: String, ago: TimeInterval, input: Int, output: Int = 0) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return """
        {"type":"assistant","isSidechain":false,"sessionId":"d5dff4f0-3038-4ed6-81d6-ddccee879027",\
        "timestamp":"\(formatter.string(from: now.addingTimeInterval(-ago)))",\
        "message":{"id":"\(id)","model":"\(model)","role":"assistant",\
        "usage":{"input_tokens":\(input),"output_tokens":\(output),"cache_read_input_tokens":0,\
        "cache_creation":{"ephemeral_5m_input_tokens":0,"ephemeral_1h_input_tokens":0}}}}
        """
    }

    private struct Sums: Equatable {
        let today: Double
        let week: Double
        let month: Double
        let days: [Double]
        let byModelToday: [String: Double]
        let projectWeek: Double
        let chat: Double
        let shareTurns: Double
    }

    private func sums(_ claude: JSONLAggregator) async -> Sums {
        let b = await claude.breakdown(now: now)
        let chats = await claude.sessions(from: now.addingTimeInterval(-30 * 86_400), to: now)
        let log = await claude.turnCosts(from: now.addingTimeInterval(-30 * 86_400), to: now)
        return Sums(
            today: rounded(b.todayCost), week: rounded(b.weekCost), month: rounded(b.monthCost),
            days: b.daily.map { rounded($0.totalCost) },
            byModelToday: Dictionary(uniqueKeysWithValues: b.byModelToday.map { ($0.model, rounded($0.cost)) }),
            projectWeek: rounded(b.projectsWeek.reduce(0) { $0 + $1.totalCost }),
            chat: rounded(chats.reduce(0) { $0 + ($1.tokens.cost?.total ?? 0) }),
            shareTurns: rounded(log.turns.reduce(0) { $0 + $1.cost })
        )
    }

    private func rounded(_ dollars: Double) -> Double { (dollars * 1e6).rounded() / 1e6 }

    private func aggregator() -> JSONLAggregator {
        JSONLAggregator(rootURL: root, cacheURL: costCache, saveInterval: 0, calendar: utc)
    }

    func testAPriceHealedWhileTheAppRunsIsSavedSoARelaunchDoesNotPriceItAgain() async throws {
        let project = root.appendingPathComponent("-Users-tester-Projects-alpha", isDirectory: true)
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        try Data(
            (turn("msg_today", model: "claude-sonnet-5", ago: 3_600, input: 1_000_000, output: 1_000_000) + "\n").utf8
        ).write(to: project.appendingPathComponent("session.jsonl"))

        ModelPricing.updateDynamic(["claude-sonnet-5": rate(input: 3, output: 15)], provisional: true)
        let running = aggregator()
        await running.refresh(now: now)
        // The answer arrives; nothing new has been logged since.
        ModelPricing.updateDynamic(["claude-sonnet-5": rate(input: 2, output: 10)])
        await running.refresh(now: now)
        await running.flushCache()

        forgetTheLiveTables()
        ModelPricing.updateDynamic(["claude-sonnet-5": rate(input: 999, output: 999)])
        let relaunched = aggregator()
        await relaunched.refresh(now: now)
        let month = await relaunched.breakdown(now: now).monthCost
        XCTAssertEqual(month, 12, accuracy: 1e-9)
    }

    func testAfterAnUpdateOfflineThenOnlineEverySumMovesByTheDifferenceOnce() async throws {
        let project = root.appendingPathComponent("-Users-tester-Projects-alpha", isDirectory: true)
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        try Data([
            turn("msg_10d", model: "claude-sonnet-5", ago: 10 * 86_400, input: 1_000_000),
            turn("msg_3d", model: "claude-sonnet-5", ago: 3 * 86_400, input: 1_000_000),
            turn("msg_today", model: "claude-sonnet-5", ago: 3_600, input: 1_000_000, output: 1_000_000),
            // The previous version's file does not name it: the built-in $1 / $5 prices it.
            turn("msg_builtin", model: "claude-haiku-4-5", ago: 3_600, input: 1_000_000, output: 1_000_000),
        ].map { $0 + "\n" }.joined().utf8).write(to: project.appendingPathComponent("session.jsonl"))
        try Data(
            (#"{"fetchedAt":"2026-09-06T11:00:00Z","prices":{"claude-sonnet-5":{"inputPerM":3,"outputPerM":15,"#
                + #""cacheReadPerM":0.3,"cacheCreate5mPerM":3.75,"cacheCreate1hPerM":6}}}"#).utf8
        ).write(to: older)

        // The first run of the new version, offline.
        let offline = ModelsDevRefresher(cacheURL: current, fetch: { throw URLError(.notConnectedToInternet) })
        await offline.refreshIfStale(now: now)
        let first = aggregator()
        await first.refresh(now: now)
        await first.flushCache()
        let provisional = await sums(first)
        XCTAssertEqual(provisional, Sums(
            today: 24, week: 27, month: 30, days: [3, 3, 24],
            byModelToday: ["Sonnet 5": 18, "Haiku 4.5": 6], projectWeek: 27, chat: 30, shareTurns: 30
        ))

        // A relaunch, online.
        forgetTheLiveTables()
        let answer = [
            "claude-sonnet-5": rate(input: 2, output: 10),
            "claude-haiku-4-5": rate(input: 100, output: 100),
        ]
        let online = ModelsDevRefresher(cacheURL: current, fetch: { answer })
        await online.refreshIfStale(now: now.addingTimeInterval(60))
        let second = aggregator()
        await second.refresh(now: now)
        let parsed = await second.filesParsedInLastScan
        XCTAssertEqual(parsed, 0, "priced again from the cost cache, not from the log")
        let expected = Sums(
            today: 18, week: 20, month: 22, days: [2, 2, 18],
            byModelToday: ["Sonnet 5": 12, "Haiku 4.5": 6], projectWeek: 20, chat: 22, shareTurns: 22
        )
        let healed = await sums(second)
        XCTAssertEqual(healed, expected, "Sonnet's three turns at the answer's rate, Haiku's as the built-in table had it")
        await second.refresh(now: now)
        let again = await sums(second)
        XCTAssertEqual(again, expected)
        XCTAssertFalse(FileManager.default.fileExists(atPath: older.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: current.path))
        await second.flushCache()

        // Another relaunch, another table: what the answer priced is settled.
        forgetTheLiveTables()
        ModelPricing.updateDynamic(["claude-sonnet-5": rate(input: 999, output: 999)])
        let third = aggregator()
        await third.refresh(now: now)
        let settled = await sums(third)
        XCTAssertEqual(settled, expected)
    }
}
