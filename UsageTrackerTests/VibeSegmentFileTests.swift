import XCTest
@testable import Omelette

/// Spec 2026-12-23 backlog closure § P9, only a regular file is read as a vibe journal segment:
/// whatever else has a segment's name is passed by, and the segments beside it are still read.
/// Records are `VibeFixture`'s under per-test temp roots.
final class VibeSegmentFileTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("VibeSegmentFileTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    // MARK: - Helpers

    private static let first = VibeFixture.sequenceName(1) + ".jsonl"
    private static let second = VibeFixture.sequenceName(9) + ".jsonl"

    /// A session with one real segment of one step, 3 000 tokens, and its journal's folder.
    private func session() throws -> (directory: URL, journal: URL) {
        var session = VibeFixture.Session(
            id: "00000000-0000-4000-8000-000000000931", createdMs: 1_793_980_000_000,
            currentGeneration: 1, generations: [1: (nil, 1_793_980_000_000)], journals: [:]
        )
        session.journals = [1: [step(3_000, 3, of: session)]]
        let directory = try VibeFixture.write(session, under: root)
        return (directory, directory.appendingPathComponent("journal", isDirectory: true))
    }

    private func step(_ total: Int, _ sequence: Int, of session: VibeFixture.Session) -> String {
        VibeFixture.envelope(
            session, sequence: sequence, usage: VibeFixture.Usage(input: total, cached: 0, output: 0),
            ms: 1_793_980_000_000 + Int64(sequence) * 1_000
        )
    }

    private func totals(_ reading: VibeSessionStore.Reading) -> [Int] {
        guard case .session(_, let points) = reading.contents else { return [] }
        return points.map(\.total)
    }

    // MARK: - Tests

    /// Without the fix `open` waits for a writer that never comes, so the read has a thread and a
    /// deadline of its own, and a writer opened after the deadline lets it go.
    func testAFIFOUnderASegmentsNameDoesNotHoldTheRead() async throws {
        let (directory, journal) = try session()
        let fifo = journal.appendingPathComponent(Self.second)
        guard mkfifo(fifo.path, 0o600) == 0 else { return XCTFail("mkfifo failed: errno \(errno)") }

        let returned = expectation(description: "the session is read")
        let reading = Task.detached {
            let reading = VibeSessionStore.read(directory, after: [:])
            returned.fulfill()
            return reading
        }
        await fulfillment(of: [returned], timeout: 10)
        let writer = open(fifo.path, O_WRONLY | O_NONBLOCK)
        if writer >= 0 { close(writer) }

        let read = await reading.value
        XCTAssertEqual(totals(read), [3_000])
        XCTAssertEqual(Array(read.cursors.keys), [Self.first], "a FIFO is no segment")
    }

    func testADirectoryUnderASegmentsNameIsNotRead() throws {
        let (directory, journal) = try session()
        try FileManager.default.createDirectory(
            at: journal.appendingPathComponent(Self.second), withIntermediateDirectories: true
        )
        let read = VibeSessionStore.read(directory, after: [:])
        XCTAssertEqual(totals(read), [3_000])
        XCTAssertEqual(Array(read.cursors.keys), [Self.first])
    }

    /// `/dev/null`, which ends at once; a device that never ends would take the memory of a read
    /// that opened it.
    func testALinkToADeviceIsNotRead() throws {
        let (directory, journal) = try session()
        try FileManager.default.createSymbolicLink(
            atPath: journal.appendingPathComponent(Self.second).path, withDestinationPath: "/dev/null"
        )
        let read = VibeSessionStore.read(directory, after: [:])
        XCTAssertEqual(totals(read), [3_000])
        XCTAssertEqual(Array(read.cursors.keys), [Self.first], "a device is no segment")
    }

    func testALinkToARegularFileIsRead() throws {
        let (directory, journal) = try session()
        let elsewhere = root.appendingPathComponent("moved.jsonl")
        try FileManager.default.moveItem(at: journal.appendingPathComponent(Self.first), to: elsewhere)
        try FileManager.default.createSymbolicLink(
            at: journal.appendingPathComponent(Self.first), withDestinationURL: elsewhere
        )
        XCTAssertEqual(totals(VibeSessionStore.read(directory, after: [:])), [3_000])
    }
}
