import XCTest
@testable import Omelette

/// Spec 2026-12-23 backlog closure § P5, item 9, the aggregator: a vibe session that grows is read
/// from where the last read stopped, and gives every figure one whole read of it gives. What counts
/// stays the high-water mark's rule: a journal cut, replaced or pruned moves nothing already
/// counted and adds only what rises. Records are `VibeFixture`'s under per-test temp roots.
final class VibeTailReadingTests: XCTestCase {
    private var directory: URL!
    private var root: URL { directory.appendingPathComponent("unified", isDirectory: true) }
    /// 2026-11-06 18:00 UTC, a Friday: the fixture sessions ran that afternoon.
    private let now = Date(timeIntervalSince1970: 1_793_988_000)

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("VibeTailReadingTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        MistralModelPricing.update(
            ModelsDevPricing.parseFamily(ModelsDevMistralFixture.root, provider: ModelsDevPricing.vibeFamily)
        )
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
        MistralModelPricing.update([:])
    }

    // MARK: - Helpers

    private func calendar(_ zone: String = "UTC") -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: zone)!
        calendar.locale = Locale(identifier: "en_US_POSIX")
        return calendar
    }

    private func vibe() -> VibeUsageAggregator {
        VibeUsageAggregator(rootURL: root, ledgerURL: nil, calendar: calendar())
    }

    /// A session whose only generation has no total, so every step comes from the journal.
    private var bare: VibeFixture.Session {
        VibeFixture.Session(
            id: "00000000-0000-4000-8000-000000000908", createdMs: 1_793_980_000_000,
            currentGeneration: 1, generations: [1: (nil, 1_793_980_000_000)], journals: [:]
        )
    }

    /// One step's line, without its newline, `sequence` seconds after 15:46:40 UTC.
    private func step(_ total: Int, _ sequence: Int) -> String {
        step(total, sequence, at: Date(timeIntervalSince1970: 1_793_980_000 + Double(sequence)))
    }

    private func step(_ total: Int, _ sequence: Int, at date: Date) -> String {
        VibeFixture.envelope(
            bare, sequence: sequence, usage: VibeFixture.Usage(input: total, cached: 0, output: 0),
            ms: Int64(date.timeIntervalSince1970 * 1_000)
        )
    }

    private func write(_ segments: [Int: [String]]) throws {
        var session = bare
        session.journals = segments
        try VibeFixture.write(session, under: root)
    }

    private func segment(_ first: Int = 1) -> URL {
        root.appendingPathComponent("\(bare.id)/journal/\(VibeFixture.sequenceName(first)).jsonl")
    }

    private func append(_ bytes: Data, to url: URL) throws {
        let handle = try FileHandle(forWritingTo: url)
        defer { try? handle.close() }
        try handle.seekToEnd()
        try handle.write(contentsOf: bytes)
    }

    private func append(_ text: String, to url: URL) throws {
        try append(Data(text.utf8), to: url)
    }

    private func after(_ seconds: Double) -> Date { now.addingTimeInterval(seconds) }

    /// Today's tokens and turns, as of `now`.
    private func today(_ vibe: VibeUsageAggregator) async -> [Int] {
        let b = await vibe.breakdown(now: now)
        return [b.todayTokens, b.todayTurns]
    }

    // MARK: - The gate: grown or whole, the same figures

    /// Everything the views and `status.json` read of a store that holds one session.
    private struct Figures: Equatable {
        struct Day: Equatable {
            let day: Date
            let tokens: TokenBreakdown
            let cost: Double
            let turns: Int
        }

        let days: [Day]
        let chats: [SessionSummary]
        let today: TokenBreakdown
        let todayTurns: Int
        let week: Double
        let month: Double
    }

    private func figures(_ vibe: VibeUsageAggregator) async -> Figures {
        let b = await vibe.breakdown(now: now)
        return Figures(
            days: b.daily.map { Figures.Day(day: $0.day, tokens: $0.tokens, cost: $0.totalCost, turns: $0.turns) },
            chats: await vibe.sessions(from: now.addingTimeInterval(-2 * 86_400), to: now),
            today: b.todayTokenBreakdown, todayTurns: b.todayTurns, week: b.weekCost, month: b.monthCost
        )
    }

    /// SplitMix64: the same chunks at every run, named by the seed a failure prints.
    private struct Seeded: RandomNumberGenerator {
        var state: UInt64

        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
    }

    /// `session` as vibe writes it while Brioche polls every 30 seconds: its journal in chunks of
    /// 1 to 1 500 bytes that end anywhere, then the snapshot and the empty segment that follow a
    /// finished one. `relaunches`: the app restarts halfway, with the ledger on disk and no cursor.
    private func readWhileGrowing(
        _ session: VibeFixture.Session, zone: String, seed: UInt64, relaunches: Bool
    ) async throws -> Figures {
        let folder = directory.appendingPathComponent("grown-\(session.currentGeneration)-\(seed)-\(relaunches)", isDirectory: true)
        let store = folder.appendingPathComponent("unified", isDirectory: true)
        let ledger = folder.appendingPathComponent("ledger.json")
        try FileManager.default.createDirectory(at: store, withIntermediateDirectories: true)
        func launch() -> VibeUsageAggregator {
            VibeUsageAggregator(rootURL: store, ledgerURL: ledger, calendar: calendar(zone))
        }

        var opened = session
        opened.generations = session.generations.filter { $0.key == 1 }
        opened.journals = [1: []]
        let journal = try VibeFixture.write(opened, under: store)
            .appendingPathComponent("journal/\(VibeFixture.sequenceName(1)).jsonl")
        let bytes = Data((session.journals[1] ?? []).map { $0 + "\n" }.joined().utf8)

        var random = Seeded(state: seed)
        var running = launch()
        var hasRelaunched = false
        var moment = now
        var written = 0
        while written < bytes.count {
            let end = min(bytes.count, written + Int.random(in: 1...1_500, using: &random))
            try append(bytes.subdata(in: written..<end), to: journal)
            written = end
            if relaunches, !hasRelaunched, written > bytes.count / 2 {
                running = launch()
                hasRelaunched = true
            }
            moment = moment.addingTimeInterval(30)
            await running.refresh(now: moment)
        }

        var closed = session
        closed.generations = session.generations.filter { $0.key != 1 }
        closed.journals = session.journals.filter { $0.key != 1 }
        try VibeFixture.write(closed, under: store)
        await running.refresh(now: moment.addingTimeInterval(30))
        return await figures(running)
    }

    func testASessionReadAsItGrowsGivesTheFiguresOfOneWholeRead() async throws {
        let cases: [(session: VibeFixture.Session, zone: String, tokens: [Int], turns: [Int])] = [
            (VibeFixture.whole(), "UTC", [66_132], [6]),
            // Midnight in Eucla falls between its second and third step.
            (VibeFixture.midnight(), "Australia/Eucla", [1_623_625, 6_822_727], [2, 2]),
        ]
        for (session, zone, tokens, turns) in cases {
            let store = directory.appendingPathComponent("whole-\(session.currentGeneration)", isDirectory: true)
            try FileManager.default.createDirectory(at: store, withIntermediateDirectories: true)
            try VibeFixture.write(session, under: store)
            let once = VibeUsageAggregator(rootURL: store, ledgerURL: nil, calendar: calendar(zone))
            await once.refresh(now: now)
            let whole = await figures(once)
            XCTAssertEqual(whole.days.map(\.tokens.total), tokens, zone)
            XCTAssertEqual(whole.days.map(\.turns), turns, zone)
            XCTAssertGreaterThan(whole.week, 0, "priced, so the dollars are compared too")

            for seed in UInt64(1)...6 {
                for relaunches in [false, true] {
                    let grown = try await readWhileGrowing(session, zone: zone, seed: seed, relaunches: relaunches)
                    XCTAssertEqual(grown, whole, "\(zone), seed \(seed), relaunched halfway: \(relaunches)")
                }
            }
        }
    }

    // MARK: - What is read

    func testOnlyWhatWasAppendedIsReadAgain() async throws {
        try write([1: [step(3_000, 3), step(4_000, 4)]])
        let vibe = vibe()
        await vibe.refresh(now: now)
        let first = await vibe.lastBytesRead
        XCTAssertEqual(first, try Data(contentsOf: segment()).count)

        let line = step(5_000, 5)
        try append(line + "\n", to: segment())
        await vibe.refresh(now: after(30))
        let second = await vibe.lastBytesRead
        XCTAssertEqual(second, line.utf8.count + 1, "the new line, not the journal")
        let counted = await today(vibe)
        XCTAssertEqual(counted, [5_000, 3])

        await vibe.refresh(now: after(60))
        let quiet = await vibe.lastBytesRead
        XCTAssertEqual(quiet, 0, "nothing moved, nothing is opened")
    }

    func testAStepWrittenInTwoPartsCountsOnceWhenItsNewlineArrives() async throws {
        try write([1: [step(3_000, 3)]])
        let vibe = vibe()
        await vibe.refresh(now: now)
        let line = step(5_000, 5)
        try append(String(line.prefix(700)), to: segment())
        await vibe.refresh(now: after(30))
        let half = await today(vibe)
        XCTAssertEqual(half, [3_000, 1])
        try append(String(line.dropFirst(700)) + "\n", to: segment())
        await vibe.refresh(now: after(60))
        let finished = await today(vibe)
        XCTAssertEqual(finished, [5_000, 2])
        let bytes = await vibe.lastBytesRead
        XCTAssertEqual(bytes, line.utf8.count + 1, "from the start of the line, not of the journal")
    }

    func testTwoRefreshesWithinTheIntervalLeaveTheTailForTheNextOne() async throws {
        let first = step(3_000, 3), second = step(4_000, 4), third = step(5_000, 5)
        try write([1: [first]])
        let vibe = vibe()
        await vibe.refresh(now: now)
        try append(second + "\n", to: segment())
        await vibe.refresh(now: after(5))
        let soon = await today(vibe)
        XCTAssertEqual(soon, [3_000, 1], "five seconds later the read is shared")
        let shared = await vibe.lastBytesRead
        XCTAssertEqual(shared, first.utf8.count + 1, "a refresh that reads nothing says nothing new")
        try append(third + "\n", to: segment())
        await vibe.refresh(now: after(25))
        let later = await today(vibe)
        XCTAssertEqual(later, [5_000, 3])
        let bytes = await vibe.lastBytesRead
        XCTAssertEqual(bytes, second.utf8.count + third.utf8.count + 2)
    }

    // MARK: - A journal that is not the one read before

    func testATruncatedJournalCountsOnlyWhatRisesAboveTheMark() async throws {
        try write([1: [step(3_000, 3), step(4_000, 4)]])
        let vibe = vibe()
        await vibe.refresh(now: now)
        let handle = try FileHandle(forWritingTo: segment())
        try handle.truncate(atOffset: 0)
        try handle.write(contentsOf: Data((step(2_000, 5) + "\n").utf8))
        try handle.close()
        await vibe.refresh(now: after(30))
        let lower = await today(vibe)
        XCTAssertEqual(lower, [4_000, 2], "a total below the mark counts nothing and does not lower it")
        try append(step(4_500, 6) + "\n", to: segment())
        await vibe.refresh(now: after(60))
        let risen = await today(vibe)
        XCTAssertEqual(risen, [4_500, 3])
    }

    func testAJournalReplacedAtTheSameSizeCountsOnlyWhatRises() async throws {
        try write([1: [step(3_000, 3), step(4_000, 4)]])
        let vibe = vibe()
        await vibe.refresh(now: now)
        let before = await vibe.lastBytesRead
        try Data((step(3_000, 3) + "\n" + step(5_000, 4) + "\n").utf8).write(to: segment(), options: .atomic)
        await vibe.refresh(now: after(30))
        let bytes = await vibe.lastBytesRead
        XCTAssertEqual(bytes, before, "another file of the same size: read whole")
        let counted = await today(vibe)
        XCTAssertEqual(counted, [5_000, 3], "3 000 and 4 000 are not counted again; 1 000 rose")
    }

    func testAPrunedSegmentMovesNothingAndTheNextOneIsReadFromItsPlace() async throws {
        try write([1: [step(3_000, 3)], 4: [step(4_000, 4)]])
        let vibe = vibe()
        await vibe.refresh(now: now)
        try FileManager.default.removeItem(at: segment(1))
        let line = step(5_000, 5)
        try append(line + "\n", to: segment(4))
        await vibe.refresh(now: after(30))
        let counted = await today(vibe)
        XCTAssertEqual(counted, [5_000, 3])
        let bytes = await vibe.lastBytesRead
        XCTAssertEqual(bytes, line.utf8.count + 1)
    }

    /// The one session a tail cannot continue: the ledger dropped it, mark and all, after a year,
    /// so its cumulative total would count from zero. It is read whole, and only the rise is new.
    func testASessionForgottenAfterAYearCountsOnlyItsRiseWhenItComesBack() async throws {
        let lastYear = now.addingTimeInterval(-367 * 86_400)
        try write([1: [step(5_000, 3, at: lastYear)]])
        let session = root.appendingPathComponent(bare.id)
        let files = FileManager.default.enumerator(at: session, includingPropertiesForKeys: nil)?.allObjects as? [URL] ?? []
        for file in files {
            try FileManager.default.setAttributes([.modificationDate: lastYear], ofItemAtPath: file.path)
        }
        let vibe = vibe()
        await vibe.refresh(now: lastYear.addingTimeInterval(3_600))
        let then = await vibe.breakdown(now: lastYear.addingTimeInterval(3_600))
        XCTAssertEqual(then.todayTokens, 5_000)

        await vibe.refresh(now: now.addingTimeInterval(-3_600))
        let forgotten = await vibe.breakdown(now: now)
        XCTAssertTrue(forgotten.daily.isEmpty)

        try append(step(5_700, 4, at: now.addingTimeInterval(-60)) + "\n", to: segment())
        try FileManager.default.setAttributes([.modificationDate: now], ofItemAtPath: segment().path)
        await vibe.refresh(now: now)
        let back = await today(vibe)
        XCTAssertEqual(back, [700, 1])
    }
}
