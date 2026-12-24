import XCTest
@testable import Omelette

/// Spec 2026-12-23 features 4.5 § F8: "the alias also reaches `status.json`, the CLI and MCP, as the
/// value of the project key". No key is added, and a name written by hand acts on no terminal.
final class StatusFileAliasTests: XCTestCase {
    private var directory: URL!
    private let now = SessionFixture.now
    private let aliases = ProjectAliases(["/Users/tester/Projects/alpha": "Storefront"])

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("StatusFileAliasTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private func file(
        _ chats: [SessionSummary], agents: [AgentSession] = [], aliases: ProjectAliases
    ) -> StatusSnapshot {
        StatusFileWriter.build(
            aliases: aliases, services: [Fixture.snapshot(id: "claude", displayName: "Claude", at: now)],
            costs: [:], sessions: ["claude": chats],
            agents: StatusFileWriter.AgentSummary(sessions: agents),
            now: now, calendar: SessionFixture.calendar, locale: SessionFixture.locale
        )
    }

    /// Every key in a JSON value, with the path to it.
    private func keys(_ value: Any, at path: String = "") -> Set<String> {
        if let object = value as? [String: Any] {
            return object.reduce(into: Set<String>()) { found, pair in
                found.insert("\(path).\(pair.key)")
                found.formUnion(keys(pair.value, at: "\(path).\(pair.key)"))
            }
        }
        if let list = value as? [Any] {
            return list.reduce(into: Set<String>()) { $0.formUnion(keys($1, at: path + "[]")) }
        }
        return []
    }

    func testAChatsProjectIsTheAliasAndSoIsTheTitleOfAChatNobodyNamed() throws {
        let snapshot = file([
            SessionFixture.session(id: "named", title: "Checkout", lastAt: SessionFixture.at(hoursBefore: 1)),
            SessionFixture.session(id: "nameless", title: nil, lastAt: SessionFixture.at(hoursBefore: 2)),
        ], aliases: aliases)
        let entries = try XCTUnwrap(snapshot.services.first?.sessions)
        XCTAssertEqual(entries.map(\.project), ["Storefront", "Storefront"])
        XCTAssertEqual(entries.first { $0.id == "named" }?.title, "Checkout")
        let title = try XCTUnwrap(entries.first { $0.id == "nameless" }?.title)
        XCTAssertTrue(title.hasPrefix("Storefront · "), title)
        let text = String(decoding: try TerminalStringFixture.fileBytes(snapshot), as: UTF8.self)
        XCTAssertFalse(text.contains("alpha"), text)
    }

    /// The rows of one chat that a store makes of its hooks, in `folders` one after another.
    @MainActor
    private func rows(of id: String, log: String, in folders: [String]) -> [AgentSession] {
        let store = AgentSessionStore(historyURL: directory.appendingPathComponent("agent-sessions.jsonl"))
        store.applyAliases(aliases)
        for folder in folders {
            store.apply(AgentEvent(
                source: .claude, kind: .promptSubmitted, sessionID: id, cwd: folder, toolName: nil, toolSummary: nil,
                isSubagent: false, host: .none, receivedAt: now, logSlug: log
            ), now: now)
        }
        return store.sessions
    }

    /// A chat stands in the file twice, as an agent's row and among its provider's chats.
    @MainActor
    func testAChatThatMovedToAnotherFolderHasOneNameInBothHalvesOfTheFile() {
        let alpha = "/Users/tester/Projects/alpha"
        let agents = rows(
            of: "s1", log: "-Users-tester-Projects-alpha", in: [alpha, alpha + "/scripts", "/Users/tester/Projects/beta"]
        )
        let snapshot = file([SessionFixture.session(id: "s1", title: "Checkout")], agents: agents, aliases: aliases)
        XCTAssertEqual(snapshot.agents.sessions.map(\.project), ["Storefront"])
        XCTAssertEqual(snapshot.services.first?.sessions?.map(\.project), ["Storefront"])
    }

    @MainActor
    func testAChatStartedInAFolderInsideARenamedOneSaysTheNameInNeitherHalf() throws {
        let slug = "-Users-tester-Projects-alpha-scripts"
        let agents = rows(of: "s1", log: slug, in: ["/Users/tester/Projects/alpha/scripts"])
        let snapshot = file(
            [SessionFixture.session(id: "s1", title: "Checkout", projectSlug: slug)], agents: agents, aliases: aliases
        )
        XCTAssertEqual(snapshot.agents.sessions.map(\.project), ["alpha / scripts"])
        XCTAssertEqual(
            snapshot.services.first?.sessions?.map(\.project),
            [SessionCopy.projectName(providerID: "claude", projectSlug: slug)]
        )
        let text = String(decoding: try TerminalStringFixture.fileBytes(snapshot), as: UTF8.self)
        XCTAssertFalse(text.contains("Storefront"), text)
    }

    func testTwoFoldersUnderOneNameStayTwoChats() throws {
        let both = ProjectAliases(["/srv/one": "Shop", "/srv/two": "Shop"])
        let snapshot = file([
            SessionFixture.session(id: "one", title: "A", projectSlug: "-srv-one", lastAt: SessionFixture.at(hoursBefore: 1)),
            SessionFixture.session(id: "two", title: "B", projectSlug: "-srv-two", lastAt: SessionFixture.at(hoursBefore: 2)),
        ], aliases: both)
        let entries = try XCTUnwrap(snapshot.services.first?.sessions)
        XCTAssertEqual(Set(entries.map(\.id)), ["one", "two"])
        XCTAssertEqual(entries.map(\.project), ["Shop", "Shop"])
    }

    /// A reader of 4.4.0 decodes the file as it did.
    func testAnAliasAddsNoKeyToTheFile() throws {
        let chats = [SessionFixture.session(id: "s1", title: "Checkout")]
        let with = file(chats, aliases: aliases), without = file(chats, aliases: .none)
        XCTAssertEqual(with.version, 2)
        XCTAssertEqual(
            keys(try JSONSerialization.jsonObject(with: TerminalStringFixture.fileBytes(with))),
            keys(try JSONSerialization.jsonObject(with: TerminalStringFixture.fileBytes(without)))
        )
    }

    func testANameWrittenIntoTheFileByHandActsOnNoTerminal() throws {
        let namesURL = directory.appendingPathComponent("project-aliases.json")
        let names = [
            "/Users/tester/Projects/alpha": TerminalStringFixture.hostile("Storefront"),
            "/Users/me/Desktop/Usage tracker": String(repeating: "\u{202E}ab\u{1B}]0;", count: 800),
        ]
        try JSONSerialization.data(withJSONObject: ["names": names, "version": 1] as [String: Any]).write(to: namesURL)
        let aliases = ProjectAliases(ProjectAliasStore(fileURL: namesURL).read().names ?? [:])
        var row = Fixture.agentSession()
        row.alias = aliases.project(source: row.source, logSlug: row.logSlug, startFolder: row.startFolder)
        let snapshot = file([SessionFixture.session(id: "s1", title: nil)], agents: [row], aliases: aliases)
        XCTAssertEqual(
            snapshot.services.first?.sessions?.first?.project, TerminalStringFixture.cleanedHostile("Storefront")
        )
        XCTAssertEqual(snapshot.agents.sessions.first?.project.count, 40)

        let statusURL = directory.appendingPathComponent("status.json")
        try TerminalStringFixture.fileBytes(snapshot).write(to: statusURL)
        let outputs = TerminalStringFixture.outputs(of: statusURL, now: now)
        XCTAssertFalse(outputs.isEmpty)
        for output in outputs { TerminalStringFixture.assertNothingRemovedIsPrinted(output) }
    }
}
