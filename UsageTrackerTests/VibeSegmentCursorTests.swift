import XCTest
@testable import Omelette

/// Spec 2026-12-23 backlog closure § P5, item 9, the reader: a journal segment is read from where
/// the last read stopped, up to its last newline; one that shrank or was replaced is read from its
/// start; one that is gone, or cannot be opened, is forgotten. Records are `VibeFixture`'s under a
/// per-test temp root.
final class VibeSegmentCursorTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("VibeSegmentCursorTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    // MARK: - Helpers

    /// A session whose only generation has no total, so every point comes from the journal.
    private var bare: VibeFixture.Session {
        VibeFixture.Session(
            id: "00000000-0000-4000-8000-000000000907", createdMs: 1_793_980_000_000,
            currentGeneration: 1, generations: [1: (nil, 1_793_980_000_000)], journals: [:]
        )
    }

    /// One step's line, without its newline. Lines with totals and sequences of as many digits are
    /// equally long.
    private func step(_ total: Int, _ sequence: Int) -> String {
        VibeFixture.envelope(
            bare, sequence: sequence, usage: VibeFixture.Usage(input: total, cached: 0, output: 0),
            ms: 1_793_980_000_000 + Int64(sequence) * 1_000
        )
    }

    private func write(_ segments: [Int: [String]]) throws -> URL {
        var session = bare
        session.journals = segments
        return try VibeFixture.write(session, under: root)
    }

    private func segmentName(_ first: Int) -> String { "\(VibeFixture.sequenceName(first)).jsonl" }

    private func segment(_ first: Int, in directory: URL) -> URL {
        directory.appendingPathComponent("journal/\(segmentName(first))")
    }

    private func append(_ text: String, to url: URL) throws {
        let handle = try FileHandle(forWritingTo: url)
        defer { try? handle.close() }
        try handle.seekToEnd()
        try handle.write(contentsOf: Data(text.utf8))
    }

    private func size(_ url: URL) throws -> Int { try Data(contentsOf: url).count }

    private func totals(_ reading: VibeSessionStore.Reading) -> [Int] {
        guard case .session(_, let points) = reading.contents else { return [] }
        return points.map(\.total)
    }

    // MARK: - Lines

    func testWholeLinesEndAtTheLastNewline() {
        let line = step(3_000, 3)
        XCTAssertEqual(VibeSessionStore.wholeLines(of: Data()).consumed, 0)

        let unfinished = VibeSessionStore.wholeLines(of: Data(line.utf8))
        XCTAssertTrue(unfinished.points.isEmpty, "a whole record, and nothing yet says it is finished")
        XCTAssertEqual(unfinished.consumed, 0)

        let oneAndAPart = VibeSessionStore.wholeLines(of: Data((line + "\n" + String(line.prefix(40))).utf8))
        XCTAssertEqual(oneAndAPart.points.map(\.total), [3_000])
        XCTAssertEqual(oneAndAPart.consumed, line.utf8.count + 1)
    }

    // MARK: - A segment that grows

    func testASecondReadGivesOnlyTheStepsAppendedSince() throws {
        let directory = try write([1: [step(3_000, 3), step(4_000, 4)]])
        let journal = segment(1, in: directory)
        let first = VibeSessionStore.read(directory, after: [:])
        XCTAssertEqual(totals(first), [3_000, 4_000])
        XCTAssertEqual(first.bytesRead, try size(journal))
        XCTAssertEqual(first.cursors[segmentName(1)]?.offset, UInt64(try size(journal)))

        let line = step(5_000, 5)
        try append(line + "\n", to: journal)
        let second = VibeSessionStore.read(directory, after: first.cursors)
        XCTAssertEqual(totals(second), [5_000])
        XCTAssertEqual(second.bytesRead, line.utf8.count + 1)
        XCTAssertEqual(second.cursors[segmentName(1)]?.offset, UInt64(try size(journal)))

        XCTAssertEqual(
            VibeSessionStore.read(directory), VibeSessionStore.read(directory, after: [:]).contents,
            "without cursors the whole directory, as ever"
        )
    }

    func testALineSplitAcrossReadsIsGivenOnceWhenItsNewlineArrives() throws {
        let whole = step(3_000, 3), line = step(4_000, 4)
        let directory = try write([1: [whole]])
        let journal = segment(1, in: directory)
        let start = whole.utf8.count + 1
        try append(String(line.prefix(500)), to: journal)

        let half = VibeSessionStore.read(directory, after: [:])
        XCTAssertEqual(totals(half), [3_000])
        XCTAssertEqual(half.cursors[segmentName(1)]?.offset, UInt64(start), "the next read starts at the unfinished line")
        XCTAssertEqual(half.cursors[segmentName(1)]?.size, UInt64(start + 500))

        try append(String(line.dropFirst(500)), to: journal)
        let unterminated = VibeSessionStore.read(directory, after: half.cursors)
        XCTAssertEqual(totals(unterminated), [], "every byte is there but the newline")
        XCTAssertEqual(unterminated.cursors[segmentName(1)]?.offset, UInt64(start))

        try append("\n", to: journal)
        let finished = VibeSessionStore.read(directory, after: unterminated.cursors)
        XCTAssertEqual(totals(finished), [4_000])
        XCTAssertEqual(finished.bytesRead, line.utf8.count + 1)
        XCTAssertEqual(finished.cursors[segmentName(1)]?.offset, UInt64(try size(journal)))
    }

    // MARK: - A segment that is not the one read before

    func testASegmentThatShrankIsReadFromItsStart() throws {
        let directory = try write([1: [step(3_000, 3), step(4_000, 4)]])
        let journal = segment(1, in: directory)
        let before = VibeSessionStore.read(directory, after: [:])
        let line = step(5_000, 5)
        let handle = try FileHandle(forWritingTo: journal)
        try handle.truncate(atOffset: 0)
        try handle.write(contentsOf: Data((line + "\n").utf8))
        try handle.close()

        let after = VibeSessionStore.read(directory, after: before.cursors)
        XCTAssertEqual(after.cursors[segmentName(1)]?.inode, before.cursors[segmentName(1)]?.inode, "the same file, shorter")
        XCTAssertEqual(totals(after), [5_000])
        XCTAssertEqual(after.bytesRead, line.utf8.count + 1)
    }

    func testASegmentReplacedAtTheSameSizeIsReadFromItsStart() throws {
        let directory = try write([1: [step(3_000, 3), step(4_000, 4)]])
        let journal = segment(1, in: directory)
        let before = VibeSessionStore.read(directory, after: [:])
        let sizeBefore = try size(journal)
        try Data((step(3_000, 3) + "\n" + step(5_000, 4) + "\n").utf8).write(to: journal, options: .atomic)
        XCTAssertEqual(try size(journal), sizeBefore)

        let after = VibeSessionStore.read(directory, after: before.cursors)
        XCTAssertNotEqual(after.cursors[segmentName(1)]?.inode, before.cursors[segmentName(1)]?.inode, "another file under the name")
        XCTAssertEqual(totals(after), [3_000, 5_000])
        XCTAssertEqual(after.bytesRead, sizeBefore)
    }

    func testAPrunedSegmentIsForgottenAndTheOthersKeepTheirPlace() throws {
        let directory = try write([1: [step(3_000, 3)], 4: [step(4_000, 4)]])
        let before = VibeSessionStore.read(directory, after: [:])
        XCTAssertEqual(Set(before.cursors.keys), [segmentName(1), segmentName(4)])
        try FileManager.default.removeItem(at: segment(1, in: directory))
        let line = step(5_000, 5)
        try append(line + "\n", to: segment(4, in: directory))

        let after = VibeSessionStore.read(directory, after: before.cursors)
        XCTAssertEqual(Set(after.cursors.keys), [segmentName(4)])
        XCTAssertEqual(totals(after), [5_000])
        XCTAssertEqual(after.bytesRead, line.utf8.count + 1)
    }

    func testASegmentThatCannotBeOpenedIsForgottenAndReadWholeLater() throws {
        let directory = try write([1: [step(3_000, 3)]])
        let journal = segment(1, in: directory)
        let before = VibeSessionStore.read(directory, after: [:])
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: journal.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: journal.path) }
        let shut = VibeSessionStore.read(directory, after: before.cursors)
        XCTAssertEqual(totals(shut), [])
        XCTAssertTrue(shut.cursors.isEmpty)
        XCTAssertEqual(shut.bytesRead, 0)

        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: journal.path)
        XCTAssertEqual(totals(VibeSessionStore.read(directory, after: shut.cursors)), [3_000])
    }

    func testAnotherStoreFormatReadsNoJournalAndKeepsNoCursor() throws {
        var session = bare
        session.journals = [1: [step(3_000, 3)]]
        let before = VibeSessionStore.read(try VibeFixture.write(session, under: root), after: [:])
        session.format = "mistral.vibe.unified-session-store/v2"
        let after = VibeSessionStore.read(try VibeFixture.write(session, under: root), after: before.cursors)
        XCTAssertEqual(after, VibeSessionStore.Reading(
            contents: .unknownStore("mistral.vibe.unified-session-store/v2"), cursors: [:], bytesRead: 0
        ))
    }
}
