import Combine
import XCTest
@testable import Omelette

/// Spec 2026-12-23 features 4.5 § F8: a live session goes by the name you gave the folder its chat
/// started in, on its row and wherever the row is read, and its log entry keeps the folder's name.
@MainActor
final class AgentSessionAliasTests: XCTestCase {
    private var directory: URL!
    private var historyURL: URL { directory.appendingPathComponent("agent-sessions.jsonl") }
    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    private let aliases = ProjectAliases(["/tmp/alpha": "Storefront"])

    override func setUp() async throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("AgentSessionAliasTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private func at(_ seconds: TimeInterval) -> Date { t0.addingTimeInterval(seconds) }

    private func makeStore(_ aliases: ProjectAliases = .none) -> AgentSessionStore {
        let store = AgentSessionStore(historyURL: historyURL)
        store.applyAliases(aliases)
        return store
    }

    private func event(
        _ kind: AgentEvent.Kind, _ source: AgentSource = .claude, cwd: String? = "/tmp/alpha", log: String? = "-tmp-alpha"
    ) -> AgentEvent {
        AgentEvent(
            source: source, kind: kind, sessionID: "s1", cwd: cwd,
            toolName: nil, toolSummary: nil, isSubagent: false, host: .none, receivedAt: t0, logSlug: log
        )
    }

    private func publishes(_ store: AgentSessionStore, during work: () -> Void) -> Int {
        var count = 0
        let watch = store.objectWillChange.sink { count += 1 }
        defer { watch.cancel() }
        work()
        return count
    }

    // MARK: On the row

    func testARenameReachesARunningSessionAndSoDoesItsEnd() {
        let store = makeStore()
        store.apply(event(.sessionStart), now: t0)
        XCTAssertEqual(store.sessions.first?.projectName, "tmp / alpha")
        store.applyAliases(aliases)
        XCTAssertEqual(store.sessions.first?.projectName, "Storefront")
        XCTAssertEqual(store.sessions.first?.folderName, "tmp / alpha")
        store.applyAliases(.none)
        XCTAssertEqual(store.sessions.first?.projectName, "tmp / alpha")
    }

    func testASessionThatStartsLaterHasTheNameFromItsFirstRow() {
        let store = makeStore(ProjectAliases(["/tmp/alpha": "Storefront", "/Users/me/Desktop/Usage tracker": "Brioche"]))
        store.apply(event(.sessionStart), now: t0)
        store.mergePassive([Fixture.agentSession(sessionID: "s2", isApproximate: true)], now: at(1))
        XCTAssertEqual(Set(store.sessions.map(\.projectName)), ["Storefront", "Brioche"])
    }

    func testAChatThatChangesFolderKeepsTheNameOnItsRowInItsBannerAndInStatusJSON() throws {
        let store = makeStore(aliases)
        store.apply(event(.sessionStart), now: t0)
        for (index, folder) in ["/tmp/alpha/scripts", "/tmp/beta"].enumerated() {
            store.apply(event(.promptSubmitted, cwd: folder), now: at(Double(index + 1)))
            let row = try XCTUnwrap(store.sessions.first)
            XCTAssertEqual(row.projectName, "Storefront", folder)
            XCTAssertEqual(row.folderName, ProjectName.display(path: folder), "its own name goes with the agent, as before")
            XCTAssertEqual(AgentNotificationRules.doneTitle(for: row), "Storefront finished")
            XCTAssertEqual(StatusFileWriter.AgentSummary(sessions: store.sessions).sessions.map(\.project), ["Storefront"])
        }
    }

    /// Brioche started again while the agent was in another folder than the chat's own.
    func testAChatMetHalfwayAfterARelaunchHasTheNameToo() {
        // Claude Code's first event names the chat's log.
        let claude = makeStore(aliases)
        claude.apply(event(.promptSubmitted, cwd: "/tmp/alpha/scripts"), now: t0)
        XCTAssertEqual(claude.sessions.first?.projectName, "Storefront")
        // Codex's names the folder alone: the scan reads the first one in the log.
        let codex = makeStore(aliases)
        codex.apply(event(.promptSubmitted, .codex, cwd: "/tmp/alpha/scripts", log: nil), now: t0)
        XCTAssertEqual(codex.sessions.first?.projectName, "alpha / scripts")
        codex.mergePassive([
            Fixture.agentSession(
                sessionID: "s1", source: .codex, projectName: "tmp / alpha", cwd: "/tmp/alpha", isApproximate: true
            ),
        ], now: at(1))
        XCTAssertEqual(codex.sessions.first?.projectName, "Storefront")
    }

    func testAScannedRowWhoseLogNamesNoFolderGoesByTheLogsKey() {
        let store = makeStore(aliases)
        var row = Fixture.agentSession(sessionID: "s2", projectName: "tmp / alpha", cwd: nil, isApproximate: true)
        row.logSlug = "-tmp-alpha"
        store.mergePassive([row], now: t0)
        XCTAssertEqual(store.sessions.first?.projectName, "Storefront")
    }

    func testAChatStartedInAFolderInsideARenamedOneGoesByItsOwnFolder() {
        let store = makeStore(aliases)
        store.apply(event(.sessionStart, cwd: "/tmp/alpha/scripts", log: "-tmp-alpha-scripts"), now: t0)
        XCTAssertEqual(store.sessions.first?.projectName, "alpha / scripts")
        store.apply(event(.promptSubmitted, cwd: "/tmp/alpha", log: "-tmp-alpha-scripts"), now: at(1))
        XCTAssertEqual(store.sessions.first?.projectName, "tmp / alpha", "the folder's name, not yours for it")
    }

    func testARenameGoesOutOnceAndIsNoNewsOfTheSession() {
        let store = makeStore()
        store.apply(event(.promptSubmitted), now: t0)
        store.apply(event(.stop), now: at(5))
        let before = store.sessions.first
        var told = 0
        store.onDone = { _ in told += 1 }
        store.onNeedsYou = { _ in told += 1 }
        XCTAssertEqual(publishes(store) { store.applyAliases(aliases) }, 1)
        XCTAssertEqual(publishes(store) { store.applyAliases(aliases) }, 0)
        XCTAssertEqual(told, 0)
        XCTAssertEqual(store.sessions.first?.stateSince, before?.stateSince)
        XCTAssertEqual(store.sessions.first?.lastEventAt, before?.lastEventAt)
    }

    // MARK: Wherever the row is read

    /// macOS shows a banner on a locked screen: it says the name you chose there too.
    func testBannersThePetTheEarAndTheButtonsSayTheAlias() {
        var row = Fixture.agentSession(projectName: "Usage tracker", state: .needsYou, activity: "Edit a.swift")
        row.alias = ProjectAlias(folder: "/Users/me/Desktop/Usage tracker", name: "Storefront")
        row.name = "auth refactor"
        var asking = row
        asking.attention = .question(count: 1, multiSelect: false)
        let held = PendingPermission(
            id: AgentFixture.requestID, sessionID: row.id, toolName: "Edit", toolSummary: "Edit a.swift",
            detail: "/tmp/alpha/a.swift", attention: nil, receivedAt: t0, expiresAt: at(120)
        )
        let said = [
            AgentNotificationRules.permissionBanner(for: held, projectName: row.projectName, source: row.source).title,
            UsageNotifier.needsYouBanner(for: row).title,
            UsageNotifier.needsYouBanner(for: asking).title,
            AgentNotificationRules.doneTitle(for: row),
            PetMoodCopy.line(for: .needsYou([row]), mode: .used, now: t0),
            PetMoodCopy.accessibilityLabel(for: .needsYou([row]), petName: "Cat", mode: .used, now: t0),
            IslandEarCopy.waiting([row]),
            HotkeyAnswerRules.line(.allowed, request: held, project: row.projectName, name: row.name).title,
            AgentRowText.answerLabel(AgentRowText.allowTitle, held: held, project: row.projectName),
            AgentRowText.answerLabel(AgentRowText.denyTitle, held: held, project: row.projectName),
            AgentRowText.accessibilityLabel(for: row, now: t0),
            AgentRowText.jumpHelp(for: row),
        ] as [String?]
        for words in said {
            let words = words ?? "nothing"
            XCTAssertTrue(words.contains("Storefront"), words)
            XCTAssertFalse(words.contains("Usage tracker"), words)
        }
    }

    func testStatusJSONsAgentRowSaysTheAliasAndNowhereTheFolder() throws {
        let store = makeStore(aliases)
        store.apply(event(.sessionStart), now: t0)
        let rows = StatusFileWriter.AgentSummary(sessions: store.sessions).sessions
        XCTAssertEqual(rows.map(\.project), ["Storefront"])
        let text = String(decoding: try StatusFile.encoder.encode(rows), as: UTF8.self)
        XCTAssertFalse(text.contains("alpha"), text)
    }

    func testTheLogOfFinishedSessionsKeepsTheFoldersName() throws {
        let store = makeStore(aliases)
        store.apply(event(.sessionStart), now: t0)
        store.apply(event(.sessionEnd), now: at(1))
        XCTAssertEqual(try AgentHistoryStore(fileURL: historyURL).load().map(\.project), ["tmp / alpha"])
        let log = try String(contentsOf: historyURL, encoding: .utf8)
        XCTAssertFalse(log.contains("Storefront"), log)
    }
}
