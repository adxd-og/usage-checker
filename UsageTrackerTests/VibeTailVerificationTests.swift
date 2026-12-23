import XCTest
@testable import Omelette

/// Spec 2026-12-23 backlog closure § P5, item 9: each segment of each session keeps its own place,
/// a segment that did not grow is not read again, and a journal written with CRLF, rotated,
/// rewritten under a new inode and repaired after a torn line gives the figures one whole read of
/// the final files gives. Records are `VibeFixture`'s under per-test temp roots.
final class VibeTailVerificationTests: XCTestCase {
    private var directory: URL!
    private var root: URL { directory.appendingPathComponent("unified", isDirectory: true) }
    /// 2026-11-06 18:00 UTC.
    private let now = Date(timeIntervalSince1970: 1_793_988_000)

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("VibeTailVerificationTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        MistralModelPricing.update(
            ModelsDevPricing.parseFamily(ModelsDevMistralFixture.root, provider: ModelsDevPricing.vibeFamily)
        )
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
        MistralModelPricing.update([:])
    }

    private func calendar(_ zone: String = "UTC") -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: zone)!
        calendar.locale = Locale(identifier: "en_US_POSIX")
        return calendar
    }

    /// A session whose only generation has no total, so every step comes from the journal.
    private func bare(_ id: String = "00000000-0000-4000-8000-000000000909") -> VibeFixture.Session {
        VibeFixture.Session(
            id: id, createdMs: 1_793_970_000_000,
            currentGeneration: 1, generations: [1: (nil, 1_793_970_000_000)], journals: [:]
        )
    }

    /// One step, `sequence` seconds after 15:14:40 UTC: the twentieth is midnight in Eucla.
    private func step(_ session: VibeFixture.Session, _ total: Int, _ sequence: Int) -> String {
        VibeFixture.envelope(
            session, sequence: sequence, usage: VibeFixture.Usage(input: total, cached: total / 2, output: 0),
            ms: 1_793_978_080_000 + Int64(sequence) * 1_000
        )
    }

    private func segment(_ first: Int, of session: VibeFixture.Session, under store: URL) -> URL {
        store.appendingPathComponent("\(session.id)/journal/\(VibeFixture.sequenceName(first)).jsonl")
    }

    private func append(_ bytes: Data, to url: URL) throws {
        let handle = try FileHandle(forWritingTo: url)
        defer { try? handle.close() }
        try handle.seekToEnd()
        try handle.write(contentsOf: bytes)
    }

    private func today(_ vibe: VibeUsageAggregator) async -> [Int] {
        let b = await vibe.breakdown(now: now)
        return [b.todayTokens, b.todayTurns]
    }

    func testASegmentThatDidNotGrowIsNotReadAgain() async throws {
        var session = bare()
        session.journals = [1: [step(session, 3_000, 1)], 4: [step(session, 4_000, 4)]]
        try VibeFixture.write(session, under: root)
        let vibe = VibeUsageAggregator(rootURL: root, ledgerURL: nil, calendar: calendar())
        await vibe.refresh(now: now)

        let line = step(session, 5_000, 5) + "\n"
        try append(Data(line.utf8), to: segment(4, of: session, under: root))
        await vibe.refresh(now: now.addingTimeInterval(30))
        let grown = await vibe.lastBytesRead
        XCTAssertEqual(grown, line.utf8.count, "the older segment, unchanged, gives no byte")

        // Touched and not written: the directory's mark moves, no journal byte is new.
        try FileManager.default.setAttributes(
            [.modificationDate: now], ofItemAtPath: segment(1, of: session, under: root).path
        )
        await vibe.refresh(now: now.addingTimeInterval(60))
        let touched = await vibe.lastBytesRead
        XCTAssertEqual(touched, 0)
        let counted = await today(vibe)
        XCTAssertEqual(counted, [5_000, 3])
    }

    func testTwoSessionsWithTheSameSegmentNameEachKeepTheirOwnPlace() async throws {
        var one = bare("00000000-0000-4000-8000-00000000090a")
        var two = bare("00000000-0000-4000-8000-00000000090b")
        one.journals = [1: [step(one, 3_000, 1)]]
        two.journals = [1: [step(two, 70_000, 1), step(two, 80_000, 2)]]
        try VibeFixture.write(one, under: root)
        try VibeFixture.write(two, under: root)
        let vibe = VibeUsageAggregator(rootURL: root, ledgerURL: nil, calendar: calendar())
        await vibe.refresh(now: now)

        let first = step(one, 4_000, 3) + "\n"
        let second = step(two, 90_000, 4) + "\n"
        try append(Data(first.utf8), to: segment(1, of: one, under: root))
        try append(Data(second.utf8), to: segment(1, of: two, under: root))
        await vibe.refresh(now: now.addingTimeInterval(30))
        let bytes = await vibe.lastBytesRead
        XCTAssertEqual(bytes, first.utf8.count + second.utf8.count)
        let counted = await today(vibe)
        XCTAssertEqual(counted, [94_000, 5])
    }

    private struct Figures: Equatable {
        let days: [Date]
        let dayTokens: [Int]
        let dayTurns: [Int]
        let dayCosts: [Double]
        let chats: [SessionSummary]
        let month: Double
    }

    private func figures(_ vibe: VibeUsageAggregator) async -> Figures {
        let b = await vibe.breakdown(now: now)
        return Figures(
            days: b.daily.map(\.day), dayTokens: b.daily.map(\.totalTokens), dayTurns: b.daily.map(\.turns),
            dayCosts: b.daily.map(\.totalCost),
            chats: await vibe.sessions(from: now.addingTimeInterval(-2 * 86_400), to: now),
            month: b.monthCost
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

    func testAJournalRotatedRewrittenAndRepairedGivesTheFiguresOfOneWholeRead() async throws {
        for seed in UInt64(1)...5 {
            var random = Seeded(state: seed)
            let store = directory.appendingPathComponent("grown-\(seed)", isDirectory: true)
            try FileManager.default.createDirectory(at: store, withIntermediateDirectories: true)
            var session = bare()
            session.journals = [1: []]
            try VibeFixture.write(session, under: store)
            let running = VibeUsageAggregator(rootURL: store, ledgerURL: nil, calendar: calendar("Australia/Eucla"))
            var moment = now
            func poll() async {
                moment = moment.addingTimeInterval(30)
                await running.refresh(now: moment)
            }
            var sequence = 0
            var total = 0
            func lines(_ count: Int) -> Data {
                var text = ""
                for _ in 0..<count {
                    sequence += 1
                    total += Int.random(in: 1...900, using: &random)
                    text += step(session, total, sequence) + "\r\n"
                }
                return Data(text.utf8)
            }
            func drip(_ bytes: Data, into url: URL) async throws {
                var written = 0
                while written < bytes.count {
                    let end = min(bytes.count, written + Int.random(in: 1...2_000, using: &random))
                    try append(bytes.subdata(in: written..<end), to: url)
                    written = end
                    await poll()
                }
            }

            let first = segment(1, of: session, under: store)
            try await drip(lines(9), into: first)

            // A torn line: vibe cuts it off and writes it again, shorter than a whole read's.
            let whole = lines(1)
            try append(whole.prefix(Int.random(in: 1..<whole.count, using: &random)), to: first)
            await poll()
            let kept = try Data(contentsOf: first)
            let cut = kept.lastIndex(of: 0x0A)! + 1
            let handle = try FileHandle(forWritingTo: first)
            try handle.truncate(atOffset: UInt64(cut))
            try handle.close()
            if seed.isMultiple(of: 2) { await poll() }
            try append(whole, to: first)
            await poll()

            // The next segment starts while the first is written out again under a new inode.
            let next = segment(20, of: session, under: store)
            try Data().write(to: next)
            try await drip(lines(8), into: next)
            try (try Data(contentsOf: first) + lines(1)).write(to: first, options: .atomic)
            await poll()
            try await drip(lines(10), into: next)

            let once = VibeUsageAggregator(rootURL: store, ledgerURL: nil, calendar: calendar("Australia/Eucla"))
            await once.refresh(now: now)
            let expected = await figures(once)
            XCTAssertEqual(expected.dayTokens.count, 2, "the steps cross a midnight, seed \(seed)")
            XCTAssertEqual(expected.dayTokens.reduce(0, +), total, "seed \(seed)")
            let grown = await figures(running)
            XCTAssertEqual(grown, expected, "seed \(seed)")
        }
    }
}
