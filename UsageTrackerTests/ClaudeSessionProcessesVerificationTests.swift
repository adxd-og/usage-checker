import XCTest
@testable import Omelette

/// Spec 2026-12-23 backlog closure § P1, A5 ("the folder also holds key files, never opened") and
/// amendment A7 ("no link, no FIFO, type and size are read from the open file"): what the reader of
/// `~/.claude/sessions` opens, and what it takes from a thing that is no regular file. What a file
/// yields is the same whether it was opened and dropped or never opened, so a FIFO stands in for
/// each file: opening it wakes a writer that waits on it.
final class ClaudeSessionProcessesVerificationTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("ClaudeSessionProcessesVerificationTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: folder)
    }

    private let entry =
        #"{"pid":18923,"sessionId":"37384099-5d4f-423d-ae8b-0eb0c3308aae","procStart":"Tue Dec 22 16:57:07 2026"}"#

    /// A thread that waits in `open` for a reader of a FIFO; `returned` is signalled when one came.
    private final class WaitingWriter: @unchecked Sendable {
        let path: String
        let returned = DispatchSemaphore(value: 0)
        private let lock = NSLock()
        private var reached = false
        private var finished = false

        init(path: String) {
            self.path = path
        }

        var wasOpened: Bool { lock.withLock { reached } }

        func start() {
            Thread.detachNewThread { [self] in
                let descriptor = open(path, O_WRONLY)
                lock.withLock { reached = true }
                if descriptor >= 0 { close(descriptor) }
                returned.signal()
            }
        }

        func cameBack(within seconds: Double) -> Bool {
            if lock.withLock({ finished }) { return true }
            guard returned.wait(timeout: .now() + seconds) == .success else { return false }
            lock.withLock { finished = true }
            return true
        }

        /// Lets a writer nobody opened go, so no thread outlives the test.
        func release() {
            guard !lock.withLock({ finished }) else { return }
            let descriptor = open(path, O_RDONLY | O_NONBLOCK)
            _ = cameBack(within: 5)
            if descriptor >= 0 { close(descriptor) }
        }
    }

    func testAFileNotNamedForAPidIsNeverOpened() throws {
        // The names the folder holds beside entries, and the near misses of an entry's name.
        let others = ["18923.abcdef01.key", "18923.key", "18923.json.key", "18923.abcdef01.json", "keys"]
        // The control: named as an entry is, so the reader does open it.
        let control = "100.json"
        var writers: [String: WaitingWriter] = [:]
        for name in others + [control] {
            let path = folder.appendingPathComponent(name).path
            XCTAssertEqual(mkfifo(path, 0o600), 0, "mkfifo \(name): errno \(errno)")
            writers[name] = WaitingWriter(path: path)
        }
        defer { writers.values.forEach { $0.release() } }
        writers.values.forEach { $0.start() }
        // Each writer has to be inside `open` before the read, or an open of it would go unseen.
        Thread.sleep(forTimeInterval: 1)

        // A busy Mac can start the control's thread late; the folder is read again until it is met.
        var controlWasOpened = false
        for _ in 0..<20 where !controlWasOpened {
            XCTAssertEqual(ClaudeSessionProcesses.read(folder), [])
            controlWasOpened = writers[control]?.cameBack(within: 0.5) == true
        }
        XCTAssertTrue(controlWasOpened, "the reader opens an entry's name")
        Thread.sleep(forTimeInterval: 0.5)
        for name in others {
            XCTAssertEqual(writers[name]?.wasOpened, false, "\(name) was opened")
        }
    }

    /// A FIFO under an entry's name can hold an entry's text. Its type decides, not what it says.
    func testAFIFOHoldingAnEntrysTextIsNoEntry() async throws {
        let fifo = folder.appendingPathComponent("18923.json").path
        XCTAssertEqual(mkfifo(fifo, 0o600), 0, "mkfifo: errno \(errno)")
        // A reader of the test's own keeps what the writer put there until the end of the test.
        let keeper = open(fifo, O_RDONLY | O_NONBLOCK)
        XCTAssertGreaterThanOrEqual(keeper, 0)
        defer { close(keeper) }
        let writer = open(fifo, O_WRONLY | O_NONBLOCK)
        XCTAssertGreaterThanOrEqual(writer, 0)
        let bytes = Array(entry.utf8)
        XCTAssertEqual(bytes.withUnsafeBytes { write(writer, $0.baseAddress, $0.count) }, bytes.count)
        close(writer)

        // Beside the test, so a read that waits for a writer fails it here rather than hanging the run.
        let directory = try XCTUnwrap(folder)
        let returned = expectation(description: "the folder is read")
        let reading = Task.detached {
            let entries = ClaudeSessionProcesses.read(directory)
            returned.fulfill()
            return entries
        }
        await fulfillment(of: [returned], timeout: 10)
        let release = open(fifo, O_WRONLY | O_NONBLOCK)
        if release >= 0 { close(release) }
        let entries = await reading.value

        XCTAssertEqual(entries, [])

        var buffer = [UInt8](repeating: 0, count: 4096)
        XCTAssertEqual(read(keeper, &buffer, buffer.count), bytes.count, "the text was there, and nothing took it")
    }
}
