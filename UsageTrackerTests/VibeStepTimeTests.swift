import XCTest
@testable import Omelette

/// Spec 2026-12-23 backlog closure § P9, A vibe step dated outside real time is skipped: it counts
/// nothing, adds no day and no last activity, and does not move the high-water mark, so the next
/// real step carries its totals. The bounds are `LogTimeRules`', the ones a Grok turn has. Records
/// are `VibeFixture`'s under per-test temp roots.
final class VibeStepTimeTests: XCTestCase {
    private var directory: URL!
    /// 2026-11-06 18:00 UTC, a Friday.
    private let now = Date(timeIntervalSince1970: 1_793_988_000)
    private let utc: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        calendar.locale = Locale(identifier: "en_US_POSIX")
        return calendar
    }()

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("VibeStepTimeTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    // MARK: - Helpers

    /// A session whose only generation has no total, so every step comes from the journal.
    private var bare: VibeFixture.Session {
        VibeFixture.Session(
            id: "00000000-0000-4000-8000-000000000921", createdMs: 1_793_980_000_000,
            currentGeneration: 1, generations: [1: (nil, 1_793_980_000_000)], journals: [:]
        )
    }

    /// One step's line, its `updatedAt` written as given: no `Int64` holds 1e19.
    private func step(_ total: Int, _ sequence: Int, updatedAt: String) -> String {
        VibeFixture.envelope(bare, sequence: sequence, usage: VibeFixture.Usage(input: total, cached: 0, output: 0), ms: 0)
            .replacingOccurrences(of: #""updatedAt":0"#, with: #""updatedAt":\#(updatedAt)"#)
    }

    private func step(_ total: Int, _ sequence: Int, at date: Date) -> String {
        step(total, sequence, updatedAt: "\(Int64(date.timeIntervalSince1970 * 1_000))")
    }

    /// A step `minutes` before now.
    private func step(_ total: Int, _ sequence: Int, minutesAgo minutes: Double) -> String {
        step(total, sequence, at: now.addingTimeInterval(-minutes * 60))
    }

    /// A store of one session whose journal holds `lines`.
    private func store(_ name: String, _ lines: [String]) throws -> URL {
        let root = directory.appendingPathComponent(name, isDirectory: true)
        var session = bare
        session.journals = [1: lines]
        try VibeFixture.write(session, under: root)
        return root
    }

    private func vibe(_ root: URL) async -> VibeUsageAggregator {
        let vibe = VibeUsageAggregator(rootURL: root, ledgerURL: nil, calendar: utc)
        await vibe.refresh(now: now)
        return vibe
    }

    /// What a store of one session shows: today, the days, and the chat with its last activity.
    private struct Figures: Equatable {
        let todayTokens: Int
        let todayTurns: Int
        let days: [Date: Int]
        let chats: [SessionSummary]
    }

    private func figures(_ vibe: VibeUsageAggregator) async -> Figures {
        let b = await vibe.breakdown(now: now)
        return Figures(
            todayTokens: b.todayTokens, todayTurns: b.todayTurns,
            days: Dictionary(uniqueKeysWithValues: b.daily.map { ($0.day, $0.totalTokens) }),
            chats: await vibe.sessions(from: now.addingTimeInterval(-2 * 86_400), to: now.addingTimeInterval(2 * 86_400))
        )
    }

    // MARK: - Tests

    func testAStepDatedFarAheadLeavesEveryFigureWhereItWas() async throws {
        let real = [step(3_000, 3, minutesAgo: 20), step(4_000, 4, minutesAgo: 10)]
        let without = await figures(vibe(try store("without", real)))
        XCTAssertEqual(without.todayTokens, 4_000)
        XCTAssertEqual(without.chats.map(\.lastAt), [now.addingTimeInterval(-600)])

        let with = await figures(vibe(try store("with", real + [step(9_000, 5, updatedAt: "1e19")])))
        XCTAssertEqual(with, without)
    }

    func testTheNextRealStepCarriesTheTotalsOfTheOneSkipped() async throws {
        let first = step(3_000, 3, minutesAgo: 20), damaged = step(5_000, 4, updatedAt: "1e19")
        let next = step(6_000, 5, minutesAgo: 5)
        let once = await figures(vibe(try store("once", [first, damaged, next])))
        XCTAssertEqual(once.todayTokens, 6_000)
        XCTAssertEqual(once.todayTurns, 2)
        XCTAssertEqual(once.days, [utc.startOfDay(for: now): 6_000])

        // The same journal, the next step written after the damaged one was read.
        let root = try store("grown", [first, damaged])
        let vibe = await vibe(root)
        let journal = root.appendingPathComponent("\(bare.id)/journal/\(VibeFixture.sequenceName(1)).jsonl")
        let handle = try FileHandle(forWritingTo: journal)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data((next + "\n").utf8))
        try handle.close()
        await vibe.refresh(now: now.addingTimeInterval(30))
        let grown = await figures(vibe)
        XCTAssertEqual(grown, once)
    }

    /// The damaged step's total is under the next real one's, so a mark it had moved would show as
    /// tokens missing from the day.
    func testAStepCountsFromTheYear2000ToADayAhead() async throws {
        let real = step(6_000, 4, minutesAgo: 5)
        let in1999 = Date(timeIntervalSince1970: 946_684_799)
        for (name, skipped) in [("1999", in1999), ("two days ahead", now.addingTimeInterval(2 * 86_400))] {
            let shown = await figures(vibe(try store(name, [step(5_000, 3, at: skipped), real])))
            XCTAssertEqual(shown.days, [utc.startOfDay(for: now): 6_000], name)
            XCTAssertEqual(shown.todayTurns, 1, name)
            XCTAssertEqual(shown.chats.map(\.lastAt), [now.addingTimeInterval(-300)], name)
        }

        // Twelve hours ahead is tomorrow at 06:00: a clock set wrong, not a damaged line.
        let ahead = now.addingTimeInterval(12 * 3_600)
        let kept = await figures(vibe(try store("twelve hours", [real, step(9_000, 5, at: ahead)])))
        XCTAssertEqual(kept.days, [utc.startOfDay(for: now): 6_000, utc.startOfDay(for: ahead): 3_000])
        XCTAssertEqual(kept.chats.map(\.lastAt), [ahead])
    }

    /// No calendar and no `Int` sees such a moment: the check comes first.
    func testAMomentNoCalendarHoldsIsSkippedWithoutATrap() async throws {
        let real = step(4_000, 9, minutesAgo: 10)
        let damaged = ["1e300", "-1e300", "1e308", "-1e19", "0"].enumerated().map { index, updatedAt in
            step(1_000 + index, 3 + index, updatedAt: updatedAt)
        }
        let shown = await figures(vibe(try store("damaged", damaged + [real])))
        XCTAssertEqual(shown.days, [utc.startOfDay(for: now): 4_000])
        XCTAssertEqual(shown.chats.map(\.firstAt), [now.addingTimeInterval(-600)])
    }

    func testASnapshotDatedFarAheadIsSkippedToo() async throws {
        var session = bare
        session.generations[9] = (VibeFixture.Usage(input: 9_000, cached: 0, output: 0), 9_000_000_000_000_000)
        session.journals = [1: [step(4_000, 3, minutesAgo: 10)]]
        let root = directory.appendingPathComponent("snapshot", isDirectory: true)
        try VibeFixture.write(session, under: root)
        let shown = await figures(vibe(root))
        XCTAssertEqual(shown.days, [utc.startOfDay(for: now): 4_000])
        XCTAssertEqual(shown.chats.map(\.lastAt), [now.addingTimeInterval(-600)])
    }
}
