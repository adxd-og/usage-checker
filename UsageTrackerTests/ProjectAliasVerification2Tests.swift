import XCTest
@testable import Omelette

/// Spec 2026-12-23 features 4.5 § F8 as the session ruled it after the first test round: a names
/// file with nothing usable in it is read as a damaged one (a whole file, empty or not, is the base
/// of the next change), and a Claude Code log's key of up to 200 characters is whole.
final class ProjectAliasVerification2Tests: XCTestCase {
    private var directory: URL!
    private var fileURL: URL { directory.appendingPathComponent("project-aliases.json") }
    private var damagedURL: URL { directory.appendingPathComponent("project-aliases.damaged.json") }

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("ProjectAliasVerification2Tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private func makeStore() -> ProjectAliasStore { ProjectAliasStore(fileURL: fileURL) }

    private func write(_ names: [String: String], version: Int) throws -> Data {
        let data = try JSONSerialization.data(withJSONObject: ["names": names, "version": version] as [String: Any])
        try data.write(to: fileURL)
        return data
    }

    /// Every name taken out by hand: the file is whole, so it is the newer word.
    func testAWholeFileWithNoNamesIsTheBaseOfTheNextChange() async throws {
        _ = try write([:], version: 1)
        let store = makeStore()

        let saved = await store.rename("/srv/new", to: "New", over: ["/srv/shop": "Storefront"])

        XCTAssertEqual(saved, .names(["/srv/new": "New"]))
        XCTAssertEqual(makeStore().read(), .init(names: ["/srv/new": "New"], problem: nil))
        XCTAssertFalse(FileManager.default.fileExists(atPath: damagedURL.path))
        let problem = await store.problem
        XCTAssertNil(problem)
    }

    /// Nothing is moved or written until a name really changes, also for a newer version's file that
    /// holds no name at all.
    func testAChangeThatChangesNothingLeavesAFileWithNothingUsableWhereItIs() async throws {
        let known = ["/srv/shop": "Storefront"]
        let files: [(String, [String: String], Int)] = [
            ("every path written with ~", ["~/shop": "Storefront"], 1),
            ("a newer version's file without a name", [:], 2),
        ]
        for (label, names, version) in files {
            try? FileManager.default.removeItem(at: damagedURL)
            let written = try write(names, version: version)
            let store = makeStore()

            let same = await store.rename("/srv/none", to: "", over: known)

            XCTAssertEqual(same, .names(known), label)
            XCTAssertEqual(try? Data(contentsOf: fileURL), written, label)
            XCTAssertFalse(FileManager.default.fileExists(atPath: damagedURL.path), label)
            let problem = await store.problem
            XCTAssertEqual(problem, .notWhole, label)

            let changed = await store.rename("/srv/blog", to: "Notes", over: known)

            XCTAssertEqual(changed, .names(["/srv/shop": "Storefront", "/srv/blog": "Notes"]), label)
            XCTAssertEqual(try? Data(contentsOf: damagedURL), written, label)
        }
    }

    /// The chat's folder has a key of exactly 200 characters; after a relaunch the first hook comes
    /// from the folder beside it whose name only goes on where the chat's ends ("shop", "shopping").
    /// Such a key is whole, so the neighbour is never the chat's project.
    func testAKeyOfTwoHundredCharactersIsNeverACutFormOfALongerNeighbours() {
        let own = "/" + String(repeating: "a", count: 194) + "/shop"
        let neighbour = own + "ping"
        let log = ProjectWorktrees.claudeSlug(own)
        XCTAssertEqual(log.count, 200)

        XCTAssertNil(
            ProjectAliases([neighbour: "Neighbour"]).project(source: .claude, logSlug: log, startFolder: neighbour)
        )
        XCTAssertEqual(
            ProjectAliases([own: "Own", neighbour: "Neighbour"])
                .project(source: .claude, logSlug: log, startFolder: neighbour)?.name,
            "Own"
        )
        // Nor does the row's menu offer the neighbour.
        var row = Fixture.agentSession(cwd: neighbour)
        row.startFolder = neighbour
        row.logSlug = log
        XCTAssertNil(ProjectAliasRules.folder(of: row))
    }
}
