import XCTest
@testable import Omelette

/// Spec 2026-12-23 backlog closure § P9, a vibe journal segment is read in bounded pieces: the
/// steps and the cursor of a read in pieces are those of one read of the whole tail, a line longer
/// than a piece is passed over, and an unfinished last line is left for the next read. Records are
/// `VibeFixture`'s under per-test temp roots.
final class VibeSegmentPiecesTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("VibeSegmentPiecesTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    // MARK: - Helpers

    /// A session whose only generation has no total, so every point comes from the journal.
    private var bare: VibeFixture.Session {
        VibeFixture.Session(
            id: "00000000-0000-4000-8000-000000000941", createdMs: 1_793_980_000_000,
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

    /// Writes `text` as the bare session's one segment and returns the session's directory.
    private func write(_ text: String) throws -> URL {
        let directory = try VibeFixture.write(bare, under: root)
        try Data(text.utf8).write(to: segment(directory))
        return directory
    }

    private func segment(_ directory: URL) -> URL {
        directory.appendingPathComponent("journal/\(segmentName)")
    }

    private let segmentName = VibeFixture.sequenceName(1) + ".jsonl"

    private func append(_ text: String, to url: URL) throws {
        let handle = try FileHandle(forWritingTo: url)
        defer { try? handle.close() }
        try handle.seekToEnd()
        try handle.write(contentsOf: Data(text.utf8))
    }

    private func totals(_ reading: VibeSessionStore.Reading) -> [Int] {
        guard case .session(_, let points) = reading.contents else { return [] }
        return points.map(\.total)
    }

    private static let sessions = [
        ("whole", VibeFixture.whole()), ("pruned", VibeFixture.pruned()), ("repeated", VibeFixture.repeated()),
        ("noTotal", VibeFixture.noTotal()), ("glm", VibeFixture.glm()), ("medium", VibeFixture.medium()),
        ("midnight", VibeFixture.midnight()), ("midnightPruned", VibeFixture.midnightPruned()),
    ]

    /// The bytes of the session's longest journal line, its newline not counted.
    private func longestLine(of session: VibeFixture.Session) -> Int {
        session.journals.values.joined().map(\.utf8.count).max() ?? 0
    }

    // MARK: - The same read

    func testPiecesOfAnySizePastTheLongestLineReadWhatOneReadDoes() throws {
        for (label, session) in Self.sessions {
            let directory = try VibeFixture.write(session, under: root.appendingPathComponent(label))
            let longest = longestLine(of: session)
            let bytes = session.journals.values.joined().reduce(0) { $0 + $1.utf8.count + 1 }
            let whole = VibeSessionStore.read(directory, after: [:], pieceSize: bytes + 1)
            XCTAssertEqual(whole.bytesRead, bytes, label)
            for pieceSize in [longest + 1, longest + 64, VibeSessionStore.largestPiece] {
                XCTAssertEqual(
                    VibeSessionStore.read(directory, after: [:], pieceSize: pieceSize), whole, "\(label), \(pieceSize)"
                )
            }
            XCTAssertEqual(VibeSessionStore.read(directory, after: [:]), whole, "\(label), as the app reads it")
        }
    }

    /// No step's line fits in 64 bytes, so every one of them is passed over; the read still ends
    /// where one read of the whole does, with the generations' points alone.
    func testPiecesShorterThanEveryLineEndWhereOneReadDoes() throws {
        for (label, session) in Self.sessions {
            let directory = try VibeFixture.write(session, under: root.appendingPathComponent(label))
            let pieces = VibeSessionStore.read(directory, after: [:], pieceSize: 64)
            XCTAssertEqual(pieces.cursors, VibeSessionStore.read(directory, after: [:]).cursors, label)

            var bare = session
            bare.journals = [:]
            let generations = try VibeFixture.write(bare, under: root.appendingPathComponent("\(label)-bare"))
            XCTAssertEqual(pieces.contents, VibeSessionStore.read(generations), label)
        }
    }

    /// Every size from the longest line to past the whole file, so that a piece ends at every
    /// place there is: in a line, at its newline, just past it, and in the unfinished last one.
    func testAHalfWrittenLastLineIsLeftForTheNextReadWhereverAPieceEnds() throws {
        let lines = [step(3_000, 3), step(4_000, 4)].map { $0 + "\n" }.joined()
        let last = step(5_000, 5)
        let half = String(last.prefix(last.count / 2)), rest = String(last.dropFirst(last.count / 2)) + "\n"
        let directory = try write("")
        for pieceSize in (last.utf8.count + 1)...(lines.utf8.count + half.utf8.count + 1) {
            try Data((lines + half).utf8).write(to: segment(directory))
            let first = VibeSessionStore.read(directory, after: [:], pieceSize: pieceSize)
            guard totals(first) == [3_000, 4_000], first.cursors[segmentName]?.offset == UInt64(lines.utf8.count),
                  first.cursors[segmentName]?.size == UInt64(lines.utf8.count + half.utf8.count)
            else { return XCTFail("pieces of \(pieceSize): \(first)") }

            try append(rest, to: segment(directory))
            let second = VibeSessionStore.read(directory, after: first.cursors, pieceSize: pieceSize)
            guard totals(second) == [5_000], second.bytesRead == last.utf8.count + 1
            else { return XCTFail("pieces of \(pieceSize), the rest: \(second)") }
        }
    }

    // MARK: - A line longer than a piece

    func testALineLongerThanAPieceIsPassedOverAndTheStepsAroundItAreRead() throws {
        let long = VibeFixture.actionResult(sequence: 4, input: 1, cached: 0, output: 1, reasoning: 0)
            .replacingOccurrences(of: "Fixture output", with: String(repeating: "word ", count: 2_000))
        let text = [step(3_000, 3), long, step(4_000, 5)].map { $0 + "\n" }.joined()
        let directory = try write(text)
        let pieceSize = step(4_000, 5).utf8.count + 1
        XCTAssertGreaterThan(long.utf8.count, 5 * pieceSize)

        let read = VibeSessionStore.read(directory, after: [:], pieceSize: pieceSize)
        XCTAssertEqual(totals(read), [3_000, 4_000])
        XCTAssertEqual(read.cursors[segmentName]?.offset, UInt64(text.utf8.count), "the cursor is at the end")
        XCTAssertEqual(read, VibeSessionStore.read(directory, after: [:]))
    }

    /// A damaged line: a piece's worth of filler, then the bytes of a step. What the next piece
    /// starts with would parse, and it is still the rest of a line that was passed over.
    func testTheRestOfAPassedOverLineIsNotAStep() throws {
        let pieceSize = step(99_000, 5).utf8.count + 1
        let filler = String(repeating: "x", count: pieceSize)
        let start = step(3_000, 3) + "\n"
        let directory = try write(start + filler + step(99_000, 5) + "\n" + step(4_000, 6) + "\n")
        XCTAssertEqual(totals(VibeSessionStore.read(directory, after: [:], pieceSize: pieceSize)), [3_000, 4_000])

        // The same line, read while vibe has written only its first part.
        _ = try write(start + filler)
        let first = VibeSessionStore.read(directory, after: [:], pieceSize: pieceSize)
        XCTAssertEqual(totals(first), [3_000])
        try append(step(99_000, 5) + "\n" + step(4_000, 6) + "\n", to: segment(directory))
        let second = VibeSessionStore.read(directory, after: first.cursors, pieceSize: pieceSize)
        XCTAssertEqual(totals(second), [4_000])
    }
}
