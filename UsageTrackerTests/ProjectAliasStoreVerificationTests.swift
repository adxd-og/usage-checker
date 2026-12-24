import XCTest
@testable import Omelette

/// Spec 2026-12-23 features 4.5 § F8 and the session's rulings on it (R6: 200 names, 1,024 bytes a
/// path, 2 MiB a file, a longer hand-written list is cut; 1, 9 and 25: the names the app holds are
/// the base when the file cannot be used; 27: anything but a regular file is left alone). Every
/// store here works on a file in a temp dir.
final class ProjectAliasStoreVerificationTests: XCTestCase {
    private var directory: URL!
    private var fileURL: URL { directory.appendingPathComponent("project-aliases.json") }
    private var damagedURL: URL { directory.appendingPathComponent("project-aliases.damaged.json") }

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("ProjectAliasStoreVerificationTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private func makeStore() -> ProjectAliasStore { ProjectAliasStore(fileURL: fileURL) }

    private func json(_ names: [String: String]) throws -> Data {
        try JSONSerialization.data(withJSONObject: ["names": names, "version": 1] as [String: Any])
    }

    func testAListPastTwoHundredNamesIsCutAndTheWholeOfItIsKeptAside() async throws {
        let names = Dictionary(uniqueKeysWithValues: (1...201).map { (String(format: "/srv/p%03d", $0), "P\($0)") })
        let written = try json(names)
        try written.write(to: fileURL)
        let store = makeStore()

        let reading = store.read()
        XCTAssertEqual(reading.names?.count, 200)
        XCTAssertEqual(reading.problem, .notWhole, "a list that was cut is not the whole list")

        _ = await store.rename("/srv/p001", to: "", over: reading.names ?? [:])
        XCTAssertEqual(try? Data(contentsOf: damagedURL), written, "the 201st name is not lost for good")
    }

    func testAFileOfExactlyTwoMiBIsReadAndOneByteMoreIsNot() throws {
        var bytes = try json(["/srv/shop": "Storefront"])
        bytes.append(Data(repeating: 0x20, count: ProjectAliasStore.maxFileBytes - bytes.count))
        try bytes.write(to: fileURL)
        XCTAssertEqual(makeStore().read(), .init(names: ["/srv/shop": "Storefront"], problem: nil))

        bytes.append(0x20)
        try bytes.write(to: fileURL)
        XCTAssertEqual(makeStore().read(), .init(names: nil, problem: .notWhole))
    }

    /// Each file has one thing the rules change and nothing else wrong with it.
    func testOneEntryTheRulesChangeMakesTheFileNotWholeAndKeptAside() async throws {
        let long = "/" + String(repeating: "a", count: 1_024)
        let cases: [(String, [String: String], [String: String])] = [
            (
                "a name of 1,025 bytes", ["/srv/a": String(repeating: "n", count: 1_025)],
                ["/srv/a": String(repeating: "n", count: 39) + "…"]
            ),
            ("a folder with a slash at its end", ["/srv/a/": "A"], ["/srv/a": "A"]),
            ("one folder written twice", ["/srv/a": "A", "/srv/a/": "B"], ["/srv/a": "A"]),
            ("a path of 1,025 bytes", ["/srv/a": "A", long: "Long"], ["/srv/a": "A"]),
        ]
        for (label, written, expected) in cases {
            try? FileManager.default.removeItem(at: damagedURL)
            let bytes = try json(written)
            try bytes.write(to: fileURL)
            let store = makeStore()
            XCTAssertEqual(store.read(), .init(names: expected, problem: .notWhole), label)
            _ = await store.rename("/srv/new", to: "New", over: [:])
            XCTAssertEqual(try? Data(contentsOf: damagedURL), bytes, label)
        }
    }

    /// Ruling 1: a rename goes on from the names in memory, never from an empty set, and after one
    /// Remove "the other stands, on screen and in the file". Ruling 9: with a copy set aside already,
    /// a later damaged file is written over from memory. The file here parses as JSON, but it was
    /// edited by hand under the running app and every path in it is written with `~`.
    func testADamagedFileWithNoUsableEntryLeavesTheNamesTheAppHolds() async throws {
        let known = ["/srv/shop": "Storefront", "/srv/blog": "Notes"]
        for earlierCopy in [false, true] {
            let label = earlierCopy ? "a copy was set aside before" : "the first damaged file"
            try? FileManager.default.removeItem(at: damagedURL)
            if earlierCopy { try Data("{earlier".utf8).write(to: damagedURL) }
            try json(["~/shop": "Storefront", "~/blog": "Notes"]).write(to: fileURL)

            let saved = await makeStore().rename("/srv/shop", to: "", over: known)

            XCTAssertEqual(saved, .names(["/srv/blog": "Notes"]), "\(label): the other name stands")
            XCTAssertEqual(makeStore().read().names, ["/srv/blog": "Notes"], "\(label): and in the file")
        }
    }

    /// A FIFO would hold `open` until somebody writes into it; launch reads this file on the main
    /// thread.
    func testAFIFOInTheFilesPlaceIsRefusedAtOnceAndLeftThere() async throws {
        XCTAssertEqual(mkfifo(fileURL.path, 0o600), 0)
        let answered = expectation(description: "the read returns")
        let store = makeStore()
        let box = ReadingBox()
        DispatchQueue.global().async {
            box.reading = store.read()
            answered.fulfill()
        }
        let outcome = await XCTWaiter().fulfillment(of: [answered], timeout: 3)
        if outcome != .completed {
            // Lets the blocked reader go, so that the run ends.
            let writer = open(fileURL.path, O_WRONLY | O_NONBLOCK)
            if writer >= 0 { close(writer) }
            return XCTFail("the read waited for a writer")
        }
        XCTAssertEqual(box.reading, .init(names: nil, problem: .notAFile))
        let saved = await store.rename("/srv/blog", to: "Notes", over: [:])
        XCTAssertEqual(saved, .refused(.notAFile))
        var info = stat()
        XCTAssertEqual(lstat(fileURL.path, &info), 0)
        XCTAssertEqual(info.st_mode & S_IFMT, S_IFIFO)
    }
}

private final class ReadingBox: @unchecked Sendable {
    var reading: ProjectAliasStore.Reading?
}
