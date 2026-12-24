import XCTest
@testable import Omelette

/// Spec 2026-12-23 features 4.5 § F8 as the session ruled it ("The key: a chat belongs to the folder
/// it started in"): exact folder, a subfolder and a worktree are projects of their own, the row and
/// the lists cannot disagree, also after a relaunch in the middle of a chat.
@MainActor
final class ProjectAliasVerificationTests: XCTestCase {
    private var directory: URL!
    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    override func setUp() async throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("ProjectAliasVerificationTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private func makeStore(_ aliases: ProjectAliases) -> AgentSessionStore {
        let store = AgentSessionStore(historyURL: directory.appendingPathComponent("agent-sessions.jsonl"))
        store.applyAliases(aliases)
        return store
    }

    private func prompt(cwd: String, log: String) -> AgentEvent {
        AgentEvent(
            source: .claude, kind: .promptSubmitted, sessionID: "s1", cwd: cwd, toolName: nil, toolSummary: nil,
            isSubagent: false, host: .none, receivedAt: t0, logSlug: log
        )
    }

    /// Brioche starts again in the middle of a chat, and the first hook comes from a folder other
    /// than the chat's own. Here the key of the chat's folder is over 100 characters long, as for
    /// any deep project.
    func testAChatInADeepFolderIsNeverNamedByAFolderTheAgentWentTo() {
        let deep = "/Users/me/Documents/Clients/Northwind Trading Company/2026-platform-migration/customer-services"
        let cases = [
            (name: "a chat started in a subfolder, the agent now above it", own: deep + "/storefront/api",
             other: deep + "/storefront"),
            (name: "a chat started in a worktree, the agent now in the repository beside it",
             own: deep + "/storefront-wt", other: deep + "/storefront"),
        ]
        for one in cases {
            let log = ProjectWorktrees.claudeSlug(one.own)
            XCTAssertGreaterThan(log.count, 100)
            XCTAssertLessThan(log.count, 200)
            let store = makeStore(ProjectAliases([one.other: "Somebody else's"]))
            store.apply(prompt(cwd: one.other, log: log), now: t0)
            // The scan finds the log and no folder in its head, so nothing corrects the row's first one.
            var scanned = Fixture.agentSession(sessionID: "s1", cwd: nil, isApproximate: true)
            scanned.logSlug = log
            store.mergePassive([scanned], now: t0.addingTimeInterval(1))
            XCTAssertNil(store.sessions.first?.alias, one.name)
            // Nor does the row's menu offer that folder as the chat's project.
            XCTAssertNotEqual(store.sessions.first.flatMap(ProjectAliasRules.folder(of:)), one.other, one.name)
        }
    }

    /// The menu's folder: the row's first folder can be one the chat never started in, after a
    /// relaunch. The folder the agent is in now still says which folder above it has the log's key.
    func testTheMenuFindsTheChatsFolderAboveWhereTheAgentIsNow() {
        var row = Fixture.agentSession(cwd: "/srv/elsewhere")
        row.cwd = "/srv/my shop/scripts"
        row.logSlug = "-srv-my-shop"
        XCTAssertEqual(ProjectAliasRules.folder(of: row), "/srv/my shop")
    }

    func testTheLogAHookNamedStandsOverOneTheScanFindsElsewhere() {
        let store = makeStore(ProjectAliases(["/srv/shop": "Storefront", "/srv/blog": "Notes"]))
        store.apply(prompt(cwd: "/srv/shop", log: "-srv-shop"), now: t0)
        var scanned = Fixture.agentSession(sessionID: "s1", cwd: nil, isApproximate: true)
        scanned.logSlug = "-srv-blog"
        store.mergePassive([scanned], now: t0.addingTimeInterval(1))
        XCTAssertEqual(store.sessions.first?.projectName, "Storefront")
    }
}
