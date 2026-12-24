import XCTest
@testable import Omelette

/// Spec 2026-12-23 features 4.5 § F8: the names in a file of their own. A new store on the same file
/// is a relaunch. No folder named here is on this disk: the store never asks.
final class ProjectAliasStoreTests: XCTestCase {
    private var directory: URL!
    private var fileURL: URL { directory.appendingPathComponent("project-aliases.json") }
    private var damagedURL: URL { directory.appendingPathComponent("project-aliases.damaged.json") }

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("ProjectAliasStoreTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private func write(_ names: [String: Any], version: Int = 1, to url: URL) throws {
        try JSONSerialization.data(withJSONObject: ["names": names, "version": version] as [String: Any]).write(to: url)
    }

    private func makeStore() -> ProjectAliasStore { ProjectAliasStore(fileURL: fileURL) }

    private func reading(_ names: [String: String]?, _ problem: ProjectNamesProblem? = nil) -> ProjectAliasStore.Reading {
        ProjectAliasStore.Reading(names: names, problem: problem)
    }

    // MARK: Saving

    func testANameSurvivesARelaunch() async {
        let saved = await makeStore().rename("/srv/shop/", to: " Storefront ", over: [:])
        XCTAssertEqual(saved, .names(["/srv/shop": "Storefront"]))
        XCTAssertEqual(makeStore().read(), reading(["/srv/shop": "Storefront"]))
    }

    func testNoFileMeansNoNamesAndNothingToWrite() async {
        let store = makeStore()
        XCTAssertEqual(store.read(), reading(nil))
        let saved = await store.rename("/srv/shop", to: "", over: [:])
        XCTAssertEqual(saved, .names([:]))
        XCTAssertFalse(FileManager.default.fileExists(atPath: fileURL.path))
    }

    func testAnEmptyNameGivesTheFolderItsOwnBackAndLeavesTheOthers() async {
        let store = makeStore()
        _ = await store.rename("/srv/shop", to: "Storefront", over: [:])
        _ = await store.rename("/srv/blog", to: "Notes", over: [:])
        let saved = await store.rename("/srv/shop", to: "  ", over: [:])
        XCTAssertEqual(saved, .names(["/srv/blog": "Notes"]))
        XCTAssertEqual(store.read(), reading(["/srv/blog": "Notes"]))
    }

    func testTheFileCanBeReadAndEditedByHand() async throws {
        _ = await makeStore().rename("/srv/shop", to: "Storefront", over: [:])
        let text = try String(contentsOf: fileURL, encoding: .utf8)
        XCTAssertTrue(text.contains("\"/srv/shop\""), text)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])
        XCTAssertEqual(object["version"] as? Int, 1)
        XCTAssertEqual(object["names"] as? [String: String], ["/srv/shop": "Storefront"])
        XCTAssertEqual(Set(object.keys), ["names", "version"])
    }

    func testAChangeByAnotherCopyOfTheAppIsNotLost() async {
        let one = makeStore(), other = makeStore()
        _ = await one.rename("/srv/shop", to: "Storefront", over: [:])
        _ = await other.rename("/srv/blog", to: "Notes", over: [:])
        let saved = await one.rename("/srv/app", to: "App", over: ["/srv/shop": "Storefront"])
        XCTAssertEqual(saved, .names(["/srv/shop": "Storefront", "/srv/blog": "Notes", "/srv/app": "App"]))
    }

    func testAFolderThatCannotBeWrittenKeepsTheNamesAsTheyWere() async throws {
        let locked = directory.appendingPathComponent("locked", isDirectory: true)
        try FileManager.default.createDirectory(at: locked, withIntermediateDirectories: true)
        let url = locked.appendingPathComponent("project-aliases.json")
        try write(["/srv/shop": "Storefront"], to: url)
        try FileManager.default.setAttributes([.posixPermissions: 0o444], ofItemAtPath: url.path)
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: locked.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: locked.path) }

        let store = ProjectAliasStore(fileURL: url)
        let saved = await store.rename("/srv/blog", to: "Notes", over: [:])
        XCTAssertEqual(saved, .refused(.notSaved))
        XCTAssertEqual(store.read(), reading(["/srv/shop": "Storefront"]))
    }

    // MARK: Bounds

    func testTheTwoHundredthNameIsTheLast() async throws {
        let names = Dictionary(uniqueKeysWithValues: (1...200).map { ("/srv/p\($0)", "P\($0)") })
        try write(names, to: fileURL)
        let store = makeStore()
        let refused = await store.rename("/srv/new", to: "New", over: [:])
        XCTAssertEqual(refused, .refused(.tooMany))
        XCTAssertEqual(store.read(), reading(names))
        // One of the two hundred can still change, and one that goes makes room.
        _ = await store.rename("/srv/p1", to: "First", over: [:])
        XCTAssertEqual(store.read().names?["/srv/p1"], "First")
        _ = await store.rename("/srv/p2", to: "", over: [:])
        _ = await store.rename("/srv/new", to: "New", over: [:])
        XCTAssertEqual(store.read().names?["/srv/new"], "New")
        XCTAssertEqual(store.read().names?.count, 200)
    }

    func testTheLargestFileTheAppCanWriteIsReadBack() async throws {
        // Six bytes of JSON for each control character of a path at its longest.
        let names = Dictionary(uniqueKeysWithValues: (100..<300).map {
            ("/" + String(repeating: "\u{1}", count: 1_020) + "\($0)",
             String(repeating: "e\u{301}\u{302}\u{303}", count: 40))
        })
        try write(names, to: fileURL)
        let store = makeStore()
        XCTAssertEqual(store.read(), reading(names))
        let folder = try XCTUnwrap(names.keys.sorted().first)
        let saved = await store.rename(folder, to: "First", over: [:])
        guard case .names(let after) = saved else { return XCTFail("not saved") }
        XCTAssertEqual(makeStore().read(), reading(after))
        let size = try FileManager.default.attributesOfItem(atPath: fileURL.path)[.size] as? Int ?? .max
        XCTAssertLessThan(size, ProjectAliasStore.maxFileBytes)
    }

    func testAFileOverTheBoundIsNotReadAndIsKeptAside() async throws {
        let large = Data(repeating: 0x20, count: ProjectAliasStore.maxFileBytes + 1)
        try large.write(to: fileURL)
        let store = makeStore()
        XCTAssertEqual(store.read(), reading(nil, .notWhole))
        _ = await store.rename("/srv/blog", to: "Notes", over: [:])
        XCTAssertEqual(try Data(contentsOf: damagedURL).count, large.count)
        XCTAssertEqual(store.read(), reading(["/srv/blog": "Notes"]))
    }

    // MARK: Written by somebody else

    func testANameWrittenIntoTheFileByHandIsCleanedAsItIsRead() throws {
        try write([
            "/srv/a": String(repeating: "a", count: 4_000),
            "/srv/b": "\u{202E}Blog\u{1B}[2J",
            "srv/c": "No folder",
            "/srv/d": " \u{200B}",
            "/srv/e/": "Editor",
        ], to: fileURL)
        XCTAssertEqual(makeStore().read(), reading([
            "/srv/a": String(repeating: "a", count: 39) + "…", "/srv/b": "Blog[2J", "/srv/e": "Editor",
        ], .notWhole))
    }

    func testADamagedFileIsKeptAsideBeforeItIsReplaced() async throws {
        let damage = Data("{\"names\":{\"/srv/shop\":".utf8)
        try damage.write(to: fileURL)
        let store = makeStore()
        XCTAssertEqual(store.read(), reading(nil, .notWhole))
        XCTAssertEqual(try Data(contentsOf: fileURL), damage, "reading changes nothing")

        let saved = await store.rename("/srv/blog", to: "Notes", over: [:])
        XCTAssertEqual(saved, .names(["/srv/blog": "Notes"]))
        XCTAssertEqual(try Data(contentsOf: damagedURL), damage)
        XCTAssertEqual(store.read(), reading(["/srv/blog": "Notes"]))
        let problem = await store.problem
        XCTAssertEqual(problem, .notWhole, "what the last read met, not what was written since")
    }

    func testTheFirstDamagedFileIsTheOneKept() async throws {
        let store = makeStore()
        try Data("{first".utf8).write(to: fileURL)
        _ = await store.rename("/srv/shop", to: "Storefront", over: [:])
        try Data("{second".utf8).write(to: fileURL)
        let saved = await store.rename("/srv/blog", to: "Notes", over: ["/srv/shop": "Storefront"])
        XCTAssertEqual(saved, .names(["/srv/shop": "Storefront", "/srv/blog": "Notes"]))
        XCTAssertEqual(try Data(contentsOf: damagedURL), Data("{first".utf8))
        XCTAssertEqual(store.read(), reading(["/srv/shop": "Storefront", "/srv/blog": "Notes"]))
    }

    /// The names on screen are the last good ones: one change must not lose the rest.
    func testTheNamesInMemoryOutliveAFileThatBrokeOrWentAway() async throws {
        let known = ["/srv/shop": "Storefront", "/srv/blog": "Notes"]
        for broken in [true, false] {
            if broken { try Data("{".utf8).write(to: fileURL) } else { try FileManager.default.removeItem(at: fileURL) }
            let saved = await makeStore().rename("/srv/shop", to: "", over: known)
            XCTAssertEqual(saved, .names(["/srv/blog": "Notes"]))
            XCTAssertEqual(makeStore().read(), reading(["/srv/blog": "Notes"]))
        }
    }

    /// Edited by hand under the running app, every folder written with `~`: nothing in it can be
    /// used, so it says nothing against the names on screen.
    func testAFileWithNothingUsableInItLeavesTheNamesTheAppHolds() async throws {
        try write(["~/shop": "Storefront", "~/blog": "Notes"], to: fileURL)
        let byHand = try Data(contentsOf: fileURL)
        let saved = await makeStore()
            .rename("/srv/shop", to: "", over: ["/srv/shop": "Storefront", "/srv/blog": "Notes"])
        XCTAssertEqual(saved, .names(["/srv/blog": "Notes"]))
        XCTAssertEqual(makeStore().read(), reading(["/srv/blog": "Notes"]))
        XCTAssertEqual(try Data(contentsOf: damagedURL), byHand)
    }

    func testANewerVersionsFileIsReadAndKeptAside() async throws {
        try write(["/srv/shop": "Storefront"], version: 2, to: fileURL)
        let newer = try Data(contentsOf: fileURL)
        let store = makeStore()
        XCTAssertEqual(store.read(), reading(["/srv/shop": "Storefront"], .notWhole))
        _ = await store.rename("/srv/blog", to: "Notes", over: [:])
        XCTAssertEqual(try Data(contentsOf: damagedURL), newer)
        XCTAssertEqual(store.read(), reading(["/srv/shop": "Storefront", "/srv/blog": "Notes"]))
    }

    // MARK: Left alone

    func testAFileThatCannotBeOpenedIsLeftAlone() async throws {
        try write(["/srv/shop": "Storefront"], to: fileURL)
        let content = try Data(contentsOf: fileURL)
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: fileURL.path)
        let store = makeStore()
        XCTAssertEqual(store.read(), reading(nil, .unreadable))
        let saved = await store.rename("/srv/blog", to: "Notes", over: ["/srv/shop": "Storefront"])
        XCTAssertEqual(saved, .refused(.unreadable))
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
        XCTAssertEqual(try Data(contentsOf: fileURL), content)
        XCTAssertFalse(FileManager.default.fileExists(atPath: damagedURL.path))
    }

    func testALinkInTheFilesPlaceIsNeitherReadNorReplaced() async throws {
        let target = directory.appendingPathComponent("names.json")
        try FileManager.default.createSymbolicLink(at: fileURL, withDestinationURL: target)
        for leadsSomewhere in [false, true] {
            if leadsSomewhere { try write(["/srv/shop": "Storefront"], to: target) }
            let store = makeStore()
            XCTAssertEqual(store.read(), reading(nil, .notAFile))
            let saved = await store.rename("/srv/blog", to: "Notes", over: [:])
            XCTAssertEqual(saved, .refused(.notAFile))
            XCTAssertEqual(try FileManager.default.destinationOfSymbolicLink(atPath: fileURL.path), target.path)
            XCTAssertEqual(FileManager.default.fileExists(atPath: target.path), leadsSomewhere)
        }
        XCTAssertEqual(ProjectAliasStore(fileURL: target).read(), reading(["/srv/shop": "Storefront"]))
    }

    func testAFolderInTheFilesPlaceIsLeftAlone() async throws {
        try FileManager.default.createDirectory(at: fileURL, withIntermediateDirectories: true)
        let store = makeStore()
        XCTAssertEqual(store.read(), reading(nil, .notAFile))
        let saved = await store.rename("/srv/blog", to: "Notes", over: [:])
        XCTAssertEqual(saved, .refused(.notAFile))
        XCTAssertFalse(FileManager.default.fileExists(atPath: damagedURL.path))
    }
}
