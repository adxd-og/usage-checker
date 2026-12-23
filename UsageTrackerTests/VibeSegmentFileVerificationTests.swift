import XCTest
import Darwin
@testable import Omelette

/// Spec 2026-12-23 backlog closure § P9, "only a regular file is read … A FIFO or a device under
/// `journal/` is not opened for reading (`O_NONBLOCK`, then `S_ISREG` on the descriptor)": the
/// links that lead to such things, one that leads nowhere, and no descriptor left behind by any.
/// Records are `VibeFixture`'s under per-test temp roots.
final class VibeSegmentFileVerificationTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("VibeSegmentFileVerificationTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    // MARK: - Helpers

    private struct FileID: Hashable {
        let device: Int32
        let inode: UInt64
    }

    private func id(of path: String) -> FileID? {
        var info = stat()
        guard stat(path, &info) == 0 else { return nil }
        return FileID(device: info.st_dev, inode: UInt64(info.st_ino))
    }

    /// How many of this process's descriptors lead to each of `files`.
    private func open(of files: Set<FileID>) -> [FileID: Int] {
        var found: [FileID: Int] = [:]
        for descriptor in 0..<min(getdtablesize(), 10_240) {
            var info = stat()
            guard fstat(descriptor, &info) == 0 else { continue }
            let id = FileID(device: info.st_dev, inode: UInt64(info.st_ino))
            if files.contains(id) { found[id, default: 0] += 1 }
        }
        return found
    }

    // MARK: - Tests

    /// `/dev/zero` never ends, so the reads have a thread and a deadline of their own.
    func testLinksToWhatIsNoRegularFileAreNotReadAndNothingStaysOpen() async throws {
        var session = VibeFixture.Session(
            id: "00000000-0000-4000-8000-000000000961", createdMs: 1_793_980_000_000,
            currentGeneration: 1, generations: [1: (nil, 1_793_980_000_000)], journals: [:]
        )
        session.journals = [1: [VibeFixture.envelope(
            session, sequence: 3, usage: VibeFixture.Usage(input: 3_000, cached: 0, output: 0), ms: 1_793_980_003_000
        )]]
        let directory = try VibeFixture.write(session, under: root)
        let journal = directory.appendingPathComponent("journal", isDirectory: true)
        let fifo = root.appendingPathComponent("fifo")
        guard mkfifo(fifo.path, 0o600) == 0 else { return XCTFail("mkfifo failed: errno \(errno)") }
        let folder = journal.appendingPathComponent(VibeFixture.sequenceName(20) + ".jsonl", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let targets = [fifo.path, "/dev/zero", root.appendingPathComponent("nowhere").path, folder.path]
        for (index, target) in targets.enumerated() {
            try FileManager.default.createSymbolicLink(
                atPath: journal.appendingPathComponent(VibeFixture.sequenceName(30 + index) + ".jsonl").path,
                withDestinationPath: target
            )
        }

        let good = VibeFixture.sequenceName(1) + ".jsonl"
        let watched = Set([
            id(of: journal.appendingPathComponent(good).path), id(of: fifo.path), id(of: "/dev/zero"), id(of: folder.path),
        ].compactMap { $0 })
        XCTAssertEqual(watched.count, 4)
        let before = open(of: watched)

        let returned = expectation(description: "the session is read")
        let reading = Task.detached {
            var readings: [VibeSessionStore.Reading] = []
            for _ in 0..<25 { readings.append(VibeSessionStore.read(directory, after: [:])) }
            returned.fulfill()
            return readings
        }
        await fulfillment(of: [returned], timeout: 20)
        let readings = await reading.value

        for read in readings {
            guard case .session(_, let points) = read.contents else { return XCTFail("\(read)") }
            XCTAssertEqual(points.map(\.total), [3_000])
            XCTAssertEqual(Array(read.cursors.keys), [good])
        }
        XCTAssertEqual(open(of: watched), before, "no descriptor is left open")
    }
}
