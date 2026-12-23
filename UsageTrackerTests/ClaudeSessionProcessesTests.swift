import XCTest
@testable import Omelette

/// Spec 2026-12-23 backlog closure § P1, A5: which running process a Claude Code session belongs
/// to, from Claude Code's own `~/.claude/sessions/<digits>.json`. The format is Claude Code's and
/// undocumented, so anything unexpected is no entry; the folder also holds key files, which are
/// never opened. The fixture has the shape 2.1.356 writes, ids and paths replaced.
final class ClaudeSessionProcessesTests: XCTestCase {
    private typealias Entry = ClaudeSessionProcesses.Entry

    private let sessionID = "37384099-5d4f-423d-ae8b-0eb0c3308aae"
    /// `Tue Dec 22 16:57:07 2026`, UTC.
    private let started = Date(timeIntervalSince1970: 1_797_958_627)
    private var root: URL!
    private var folder: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("ClaudeSessionProcessesTests-\(UUID().uuidString)", isDirectory: true)
        folder = root.appendingPathComponent("sessions", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    private func json(
        pid: String = "18923",
        sessionID: String = #""37384099-5d4f-423d-ae8b-0eb0c3308aae""#,
        procStart: String = #""Tue Dec 22 16:57:07 2026""#
    ) -> String {
        #"{"pid":\#(pid),"sessionId":\#(sessionID),"cwd":"/work/alpha","startedAt":1797958628123,"procStart":\#(procStart),"version":"2.1.356","kind":"interactive","entrypoint":"cli","status":"idle","updatedAt":1797958700456}"#
    }

    private func write(_ contents: String, as name: String) throws {
        try Data(contents.utf8).write(to: folder.appendingPathComponent(name))
    }

    // MARK: - One file

    func testAnEntryIsReadFromClaudeCodesOwnShape() {
        XCTAssertEqual(
            ClaudeSessionProcesses.entry(from: Data(json().utf8)),
            Entry(sessionID: sessionID, pid: 18923, startedAt: started)
        )
        XCTAssertEqual(
            ClaudeSessionProcesses.entry(from: Data(json(sessionID: #""\#(sessionID.uppercased())""#).utf8))?.sessionID,
            sessionID, "ids are kept in one case"
        )
    }

    func testAnEntryWithAMissingOrWronglyTypedFieldIsNoEntry() {
        let broken = [
            "", "not json", "[]", "{}", "18923",
            #"{"pid":18923,"sessionId":"\#(sessionID)"}"#,
            #"{"pid":18923,"procStart":"Tue Dec 22 16:57:07 2026"}"#,
            #"{"sessionId":"\#(sessionID)","procStart":"Tue Dec 22 16:57:07 2026"}"#,
            json(pid: #""18923""#), json(pid: "null"), json(pid: "0"), json(pid: "1"), json(pid: "-4"),
            json(pid: "4294967297"),
            json(sessionID: "null"), json(sessionID: "7"), json(sessionID: "\"\""),
            json(procStart: "null"), json(procStart: "1797958627"), json(procStart: #""yesterday""#),
        ]
        for text in broken {
            XCTAssertNil(ClaudeSessionProcesses.entry(from: Data(text.utf8)), text)
        }
    }

    func testADayBelowTenIsPaddedWithASecondSpace() {
        XCTAssertEqual(
            ClaudeSessionProcesses.startDate("Sun Dec  6 09:05:03 2026"), Date(timeIntervalSince1970: 1_796_547_903)
        )
    }

    func testATextThatIsNotAStartIsNoDate() {
        for text in ["", "yesterday", "2026-12-22T16:57:07Z", "Tue Dec 22 16:57:07", "Tue Dec 32 16:57:07 2026"] {
            XCTAssertNil(ClaudeSessionProcesses.startDate(text), text)
        }
    }

    // MARK: - The folder

    func testOnlyNamesOfDigitsEndingInJSONAreEntryFiles() {
        for name in ["1.json", "18923.json"] {
            XCTAssertTrue(ClaudeSessionProcesses.isEntryFile(name), name)
        }
        let others = [
            "", ".json", "json", "abc.json", "18923", "18923.key", "18923.abcdef01.key", "18923.json.key",
            "18923.abcdef01.json", "18923.JSON", "-18923.json", " 18923.json", "18923.json ", "١٢٣.json",
        ]
        for name in others {
            XCTAssertFalse(ClaudeSessionProcesses.isEntryFile(name), name)
        }
    }

    /// Names are sorted out before anything is opened. As many key files as may be read, each
    /// ahead of the entry by name, take none of its places.
    func testAKeyFileIsNeverReadWhateverItHolds() throws {
        for name in ["18923.abcdef01.key", "18923.key", "18923.json.key", "18923.abcdef01.json"] {
            try write(json(), as: name)
        }
        for number in 0..<ClaudeSessionProcesses.maxEntries {
            try write(json(), as: "100.\(number).key")
        }
        try write(json(), as: "18923.json")

        XCTAssertEqual(ClaudeSessionProcesses.read(folder).map(\.pid), [18923])
    }

    func testAMissingFolderAndFilesThatAreNotEntriesGiveNothing() throws {
        XCTAssertEqual(ClaudeSessionProcesses.read(root.appendingPathComponent("absent", isDirectory: true)), [])

        try write("not json", as: "1.json")
        try write("", as: "2.json")
        try FileManager.default.createDirectory(
            at: folder.appendingPathComponent("4.json", isDirectory: true), withIntermediateDirectories: true
        )

        XCTAssertEqual(ClaudeSessionProcesses.read(folder), [])
    }

    /// A link under an entry's name could lead to a key file.
    func testALinkUnderAnEntrysNameIsNotFollowed() throws {
        let outside = root.appendingPathComponent("outside")
        try Data(json().utf8).write(to: outside)
        try FileManager.default.createSymbolicLink(
            at: folder.appendingPathComponent("18923.json"), withDestinationURL: outside
        )

        XCTAssertEqual(ClaudeSessionProcesses.read(folder), [])
    }

    func testAFileOverTheSizeLimitIsNoEntry() throws {
        let padding = String(repeating: " ", count: ClaudeSessionProcesses.maxBytes - json().utf8.count)
        try write(json() + padding, as: "18923.json")
        XCTAssertEqual(ClaudeSessionProcesses.read(folder).map(\.pid), [18923], "at the limit")

        try write(json() + padding + " ", as: "18923.json")
        XCTAssertEqual(ClaudeSessionProcesses.read(folder), [], "one byte over it")
    }

    /// An `open` that waits for a writer would hold the scan, and the poll with it. The read runs
    /// beside the test, so one that waits fails in ten seconds; the writer at the end lets it go.
    func testAFIFOUnderAnEntrysNameDoesNotHoldTheRead() async throws {
        let directory = try XCTUnwrap(folder)
        let fifo = directory.appendingPathComponent("100.json")
        guard mkfifo(fifo.path, 0o600) == 0 else { return XCTFail("mkfifo failed: errno \(errno)") }
        try write(json(), as: "18923.json")

        let returned = expectation(description: "the folder is read")
        let reading = Task.detached {
            let pids = ClaudeSessionProcesses.read(directory).map(\.pid)
            returned.fulfill()
            return pids
        }
        await fulfillment(of: [returned], timeout: 10)
        let writer = open(fifo.path, O_WRONLY | O_NONBLOCK)
        if writer >= 0 { close(writer) }

        let pids = await reading.value
        XCTAssertEqual(pids, [18923])
    }

    func testNoMoreThanTheStatedNumberOfFilesIsRead() throws {
        let limit = ClaudeSessionProcesses.maxEntries
        let pids = (0..<(limit + 6)).map { pid_t(1000 + $0) }
        for pid in pids { try write(json(pid: "\(pid)"), as: "\(pid).json") }

        XCTAssertEqual(ClaudeSessionProcesses.read(folder).map(\.pid), Array(pids.prefix(limit)), "the first by name")
    }

    /// Claude Code names a file for the process it describes; any other file is not its own.
    func testAFileNamedForAnotherPidIsNoEntry() throws {
        try write(json(), as: "1.json")
        try write(json(), as: "018923.json")
        XCTAssertEqual(ClaudeSessionProcesses.read(folder), [])

        try write(json(), as: "18923.json")
        XCTAssertEqual(ClaudeSessionProcesses.read(folder).map(\.pid), [18923])
    }

    // MARK: - The process of a session

    /// The kernel's start has microseconds, the file's whole seconds.
    func testTheProcessIsTheOneWhoseStartAndSessionMatch() {
        let entries = [
            Entry(sessionID: "another", pid: 100, startedAt: started),
            Entry(sessionID: sessionID, pid: 18923, startedAt: started),
        ]
        let live: (pid_t) -> Date? = { _ in self.started.addingTimeInterval(0.482_913) }

        XCTAssertEqual(ClaudeSessionProcesses.pid(of: sessionID, in: entries, processStart: live), 18923)
        XCTAssertEqual(ClaudeSessionProcesses.pid(of: sessionID.uppercased(), in: entries, processStart: live), 18923)
        XCTAssertNil(ClaudeSessionProcesses.pid(of: "unknown", in: entries, processStart: live))
        XCTAssertNil(ClaudeSessionProcesses.pid(of: sessionID, in: [], processStart: live))
    }

    func testAReusedOrDeadPidIsNoProcess() {
        let entries = [Entry(sessionID: sessionID, pid: 18923, startedAt: started)]
        for offset in [-1.0, -0.001, 1, 3600] {
            XCTAssertNil(
                ClaudeSessionProcesses.pid(
                    of: sessionID, in: entries, processStart: { _ in self.started.addingTimeInterval(offset) }
                ),
                "another process has the number, \(offset) s away"
            )
        }
        XCTAssertNil(ClaudeSessionProcesses.pid(of: sessionID, in: entries, processStart: { _ in nil }), "it has gone")
    }

    /// A `claude` that crashed leaves its file, and the session was resumed in another process.
    func testAStaleEntryDoesNotHideTheLiveOne() {
        let earlier = Date(timeIntervalSince1970: 1_797_887_475)
        let entries = [
            Entry(sessionID: sessionID, pid: 300, startedAt: started),
            Entry(sessionID: sessionID, pid: 200, startedAt: earlier),
        ]
        XCTAssertEqual(
            ClaudeSessionProcesses.pid(of: sessionID, in: entries, processStart: { $0 == 200 ? earlier : nil }), 200
        )
    }

    func testOfTwoLiveProcessesTheNewestAnswers() {
        let earlier = Date(timeIntervalSince1970: 1_797_887_475)
        let starts: [pid_t: Date] = [900: earlier, 300: started]
        let entries = [
            Entry(sessionID: sessionID, pid: 900, startedAt: earlier),
            Entry(sessionID: sessionID, pid: 300, startedAt: started),
        ]
        for order in [entries, entries.reversed()] {
            XCTAssertEqual(ClaudeSessionProcesses.pid(of: sessionID, in: order, processStart: { starts[$0] }), 300)
        }
    }
}
