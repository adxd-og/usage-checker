import XCTest
@testable import Omelette

/// Spec 2026-12-23 features 4.5 § F8: a rename is on disk before it is on screen, and whoever shows
/// a project's name is told once.
@MainActor
final class ProjectAliasModelTests: XCTestCase {
    private var directory: URL!
    private var fileURL: URL { directory.appendingPathComponent("project-aliases.json") }

    override func setUp() async throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("ProjectAliasModelTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private func makeModel() -> ProjectAliasModel { ProjectAliasModel(store: ProjectAliasStore(fileURL: fileURL)) }
    private var namesInTheFile: [String: String]? { ProjectAliasStore(fileURL: fileURL).read().names }

    func testTheSavedNamesAreThereAsSoonAsTheyAreLoaded() async {
        _ = await makeModel().rename("/srv/shop", to: "Storefront")
        let model = makeModel()
        XCTAssertEqual(model.aliases, .none)
        model.load()
        XCTAssertEqual(model.aliases, ProjectAliases(["/srv/shop": "Storefront"]))
        XCTAssertNil(model.problem)
    }

    func testARenameIsSavedAndThenShown() async {
        let model = makeModel()
        var told: [ProjectAliases] = []
        var shown: [ProjectAliases] = []
        model.onChange = { told.append($0); shown.append(model.aliases) }
        let failure = await model.rename("/srv/shop", to: "Storefront")
        XCTAssertNil(failure)
        XCTAssertEqual(told, [ProjectAliases(["/srv/shop": "Storefront"])])
        XCTAssertEqual(shown, told, "whoever is told reads the new names")
        XCTAssertEqual(namesInTheFile, ["/srv/shop": "Storefront"])
    }

    func testTheSameNameAgainIsNoChange() async {
        let model = makeModel()
        _ = await model.rename("/srv/shop", to: "Storefront")
        var told = 0
        model.onChange = { _ in told += 1 }
        _ = await model.rename("/srv/shop", to: "Storefront")
        model.load()
        XCTAssertEqual(told, 0)
    }

    func testRemovingANameGivesTheFolderItsOwn() async {
        let model = makeModel()
        _ = await model.rename("/srv/shop", to: "Storefront")
        let failure = await model.remove("/srv/shop")
        XCTAssertNil(failure)
        XCTAssertEqual(model.aliases.name(path: "/srv/shop"), "srv / shop")
        XCTAssertEqual(model.aliases, .none)
    }

    func testANameThatCouldNotBeSavedIsNotShown() async throws {
        // A file stands where the folder should be.
        let blocked = directory.appendingPathComponent("blocked")
        try Data().write(to: blocked)
        let model = ProjectAliasModel(
            store: ProjectAliasStore(fileURL: blocked.appendingPathComponent("project-aliases.json"))
        )
        var told = 0
        model.onChange = { _ in told += 1 }
        let failure = await model.rename("/srv/shop", to: "Storefront")
        XCTAssertEqual(failure, .unreadable)
        XCTAssertEqual(model.aliases, .none)
        XCTAssertEqual(told, 0)
    }

    func testOneNameTooManyIsSaid() async throws {
        let names = Dictionary(uniqueKeysWithValues: (1...200).map { ("/srv/p\($0)", "P\($0)") })
        try JSONSerialization.data(withJSONObject: ["names": names, "version": 1] as [String: Any]).write(to: fileURL)
        let model = makeModel()
        model.load()
        let failure = await model.rename("/srv/new", to: "New")
        XCTAssertEqual(failure, .tooMany)
        XCTAssertEqual(model.aliases.names, names)
    }

    func testANameRemovedWhileTheFileIsBrokenLeavesTheOthers() async throws {
        let model = makeModel()
        _ = await model.rename("/srv/shop", to: "Storefront")
        _ = await model.rename("/srv/blog", to: "Notes")
        try Data("{".utf8).write(to: fileURL)
        let failure = await model.remove("/srv/shop")
        XCTAssertNil(failure)
        XCTAssertEqual(model.aliases, ProjectAliases(["/srv/blog": "Notes"]), "on screen")
        XCTAssertEqual(namesInTheFile, ["/srv/blog": "Notes"], "and in the file")
    }

    func testAFileThatWasNotWholeIsSaidUntilItIsReadWhole() async throws {
        try Data("{".utf8).write(to: fileURL)
        let model = makeModel()
        model.load()
        XCTAssertEqual(model.problem, .notWhole)
        _ = await model.rename("/srv/shop", to: "Storefront")
        XCTAssertEqual(model.problem, .notWhole, "the copy was made just now: Settings goes on saying where")
        _ = await model.rename("/srv/blog", to: "Notes")
        XCTAssertNil(model.problem)
    }
}
