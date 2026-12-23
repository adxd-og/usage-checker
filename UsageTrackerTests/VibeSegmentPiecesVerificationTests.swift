import XCTest
@testable import Omelette

/// Spec 2026-12-23 backlog closure § P9, "A vibe journal segment is read in pieces of at most
/// 32 MiB": never more than one piece is held, and a full piece without a newline is passed over.
/// The points and the cursor after a read in pieces are held against a model of the file, at every
/// piece size there is. Records are `VibeFixture`'s under per-test temp roots.
final class VibeSegmentPiecesVerificationTests: XCTestCase {
    private var root: URL!
    /// 2026-11-06 18:00 UTC, a Friday.
    private let now = Date(timeIntervalSince1970: 1_793_988_000)
    private let utc: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        calendar.locale = Locale(identifier: "en_US_POSIX")
        return calendar
    }()

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("VibeSegmentPiecesVerificationTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    // MARK: - Helpers

    /// A session whose only generation has no total, so every point comes from the journal.
    private var bare: VibeFixture.Session {
        VibeFixture.Session(
            id: "00000000-0000-4000-8000-000000000951", createdMs: 1_793_980_000_000,
            currentGeneration: 1, generations: [1: (nil, 1_793_980_000_000)], journals: [:]
        )
    }

    /// One step's line, without its newline, `sequence` seconds after 15:46:40 UTC.
    private func step(_ total: Int, _ sequence: Int) -> String {
        VibeFixture.envelope(
            bare, sequence: sequence, usage: VibeFixture.Usage(input: total, cached: 0, output: 0),
            ms: 1_793_980_000_000 + Int64(sequence) * 1_000
        )
    }

    private let segmentName = VibeFixture.sequenceName(1) + ".jsonl"

    private func segment(_ directory: URL) -> URL {
        directory.appendingPathComponent("journal/\(segmentName)")
    }

    private func append(_ data: Data, to url: URL) throws {
        let handle = try FileHandle(forWritingTo: url)
        defer { try? handle.close() }
        try handle.seekToEnd()
        try handle.write(contentsOf: data)
    }

    private func totals(_ reading: VibeSessionStore.Reading) -> [Int] {
        guard case .session(_, let points) = reading.contents else { return [] }
        return points.map(\.total)
    }

    /// A line of the model: its bytes before the newline, and the total a reader that holds it
    /// finds in it.
    private struct Line {
        let bytes: Int
        let total: Int?

        init(_ text: String, _ total: Int? = nil) {
            bytes = text.utf8.count
            self.total = total
        }
    }

    // MARK: - Every size

    /// A piece holds a line and its newline, so a line of as many bytes as a piece, or more, is
    /// passed over and every shorter one is read, wherever the pieces fall: CRLF endings, blank
    /// lines, a line that is no record, one that is a record and longer than the others, and an
    /// unfinished last line that is finished between two reads.
    func testAtEveryPieceSizeExactlyTheLinesShorterThanAPieceAreRead() throws {
        let long = step(9_000, 6).replacingOccurrences(of: "Fixture reasoning", with: String(repeating: "r", count: 1_500))
        let texts: [(text: String, total: Int?)] = [
            (step(3_000, 3) + "\r", 3_000),
            ("", nil),
            ("\r", nil),
            (String(repeating: "x", count: 1_300), nil),
            (step(4_000, 4), 4_000),
            (long, 9_000),
            (step(10_000, 7) + "\r", 10_000),
        ]
        let lines = texts.map { Line($0.text, $0.total) }
        let complete = Data(texts.map { $0.text + "\n" }.joined().utf8)
        let last = Data(step(11_000, 8).utf8)
        let half = last.prefix(600), rest = last.dropFirst(600) + Data("\n".utf8)
        let next = step(12_000, 9)
        let written = complete + half

        let directory = try VibeFixture.write(bare, under: root)
        let url = segment(directory)
        for pieceSize in 1...(written.count + 2) {
            // Written in place, so the inode stays: every read below starts with no cursor.
            try written.write(to: url)
            let first = VibeSessionStore.read(directory, after: [:], pieceSize: pieceSize)
            let expected = lines.filter { $0.bytes < pieceSize }.compactMap(\.total)
            let tail = half.count
            let passedOver = tail >= pieceSize
            let offset = complete.count + (passedOver ? tail / pieceSize * pieceSize : 0)
            guard totals(first) == expected,
                  first.cursors[segmentName]?.offset == UInt64(offset),
                  first.cursors[segmentName]?.size == UInt64(written.count),
                  first.bytesRead == written.count
            else {
                return XCTFail("pieces of \(pieceSize): \(totals(first)) not \(expected), "
                    + "\(String(describing: first.cursors[segmentName])) not at \(offset), \(first.bytesRead) bytes")
            }

            try append(rest + Data((next + "\n").utf8), to: url)
            let second = VibeSessionStore.read(directory, after: first.cursors, pieceSize: pieceSize)
            var later: [Int] = []
            if !passedOver, last.count < pieceSize { later.append(11_000) }
            if next.utf8.count < pieceSize { later.append(12_000) }
            let end = written.count + rest.count + next.utf8.count + 1
            guard totals(second) == later,
                  second.cursors[segmentName]?.offset == UInt64(end),
                  second.cursors[segmentName]?.size == UInt64(end)
            else {
                return XCTFail("pieces of \(pieceSize), the rest: \(totals(second)) not \(later), "
                    + "\(String(describing: second.cursors[segmentName])) not at \(end)")
            }
        }
    }

    // MARK: - A cursor inside a long line

    /// The cursor remembers being inside a line. A file that was cut, or another under its name, is
    /// read from its start, and its first line is a line, not the rest of the old one.
    func testACutOrReplacedSegmentIsNotReadAsTheRestOfALongLine() throws {
        let line = step(3_000, 3)
        let pieceSize = line.utf8.count + 1
        let directory = try VibeFixture.write(bare, under: root)
        let url = segment(directory)
        let unfinished = Data(String(repeating: "x", count: 3 * pieceSize).utf8)

        try unfinished.write(to: url)
        let inside = VibeSessionStore.read(directory, after: [:], pieceSize: pieceSize)
        XCTAssertEqual(inside.cursors[segmentName]?.offset, UInt64(unfinished.count))

        try Data((line + "\n").utf8).write(to: url)
        let cut = VibeSessionStore.read(directory, after: inside.cursors, pieceSize: pieceSize)
        XCTAssertEqual(totals(cut), [3_000], "cut in place")

        try unfinished.write(to: url)
        let again = VibeSessionStore.read(directory, after: [:], pieceSize: pieceSize)
        try Data((line + "\n" + String(repeating: "\n", count: unfinished.count)).utf8).write(to: url, options: .atomic)
        let replaced = VibeSessionStore.read(directory, after: again.cursors, pieceSize: pieceSize)
        XCTAssertNotEqual(replaced.cursors[segmentName]?.inode, again.cursors[segmentName]?.inode)
        XCTAssertEqual(totals(replaced), [3_000], "another file, longer than the old one")
    }

    // MARK: - The bound the app reads with

    /// A record of 33 MiB is more than the app holds at once: its total of 9 000 is passed over,
    /// the steps around it count, a relaunch (which reads from the start, its cursors gone) counts
    /// nothing twice, and a later step counts from the mark.
    func testARecordOverThirtyTwoMiBIsPassedOverAndNothingIsCountedTwice() async throws {
        let store = root.appendingPathComponent("store", isDirectory: true)
        let directory = try VibeFixture.write(bare, under: store)
        let url = segment(directory)
        let huge = step(9_000, 4).replacingOccurrences(
            of: "Fixture reasoning", with: String(repeating: "r", count: 33 * 1_024 * 1_024)
        )
        try Data([step(3_000, 3), huge, step(4_000, 5)].map { $0 + "\n" }.joined().utf8).write(to: url)
        let size = try XCTUnwrap(FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int)
        let ledger = root.appendingPathComponent("ledger.json")

        let first = VibeUsageAggregator(rootURL: store, ledgerURL: ledger, calendar: utc)
        await first.refresh(now: now)
        let shown = await first.breakdown(now: now)
        XCTAssertEqual(shown.todayTokens, 4_000)
        XCTAssertEqual(shown.todayTurns, 2)
        let read = await first.lastBytesRead
        XCTAssertEqual(read, size)

        try append(Data((step(5_000, 6) + "\n").utf8), to: url)
        let relaunched = VibeUsageAggregator(rootURL: store, ledgerURL: ledger, calendar: utc)
        await relaunched.refresh(now: now.addingTimeInterval(30))
        let after = await relaunched.breakdown(now: now)
        XCTAssertEqual(after.todayTokens, 5_000)
        XCTAssertEqual(after.todayTurns, 3)
    }
}
