import Combine
import XCTest
@testable import Omelette

/// UX pass 2026-12-23 § U1, O16: a hook event that changes any one thing about a row publishes, so
/// no reader of the list is left with the old value.
@MainActor
final class AgentRowPublishVerificationTests: XCTestCase {
    private var directory: URL!
    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    override func setUp() async throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("AgentRowPublishVerificationTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private func event(
        cwd: String = "/tmp/alpha", detail: String = "npm test --a", tty: String? = nil
    ) -> AgentEvent {
        AgentEvent(
            source: .claude, kind: .toolStarted, sessionID: "s1", cwd: cwd, toolName: "Bash",
            toolSummary: "npm test", toolDetail: detail, isSubagent: false,
            host: AgentHostInfo(pid: nil, bundleID: nil, tty: tty), receivedAt: t0
        )
    }

    /// How often the list published for `second`, after a row made by `first`, and that row.
    private func change(from first: AgentEvent, to second: AgentEvent) throws -> (publishes: Int, row: AgentSession) {
        let store = AgentSessionStore(historyURL: directory.appendingPathComponent("\(UUID().uuidString).jsonl"))
        store.apply(first, now: t0)
        var count = 0
        let watch = store.objectWillChange.sink { count += 1 }
        defer { watch.cancel() }
        store.apply(second, now: t0.addingTimeInterval(1))
        return (count, try XCTUnwrap(store.sessions.first))
    }

    func testAnotherFolderIsPublished() throws {
        let moved = try change(from: event(), to: event(cwd: "/tmp/beta"))
        XCTAssertEqual(moved.publishes, 1)
        XCTAssertEqual(moved.row.cwd, "/tmp/beta")
        XCTAssertEqual(moved.row.projectName, ProjectName.display(path: "/tmp/beta"))
    }

    /// The same summary over another command: the chevron would open the old one.
    func testAnotherFullTextUnderTheSameSummaryIsPublished() throws {
        let next = try change(from: event(), to: event(detail: "npm test --b"))
        XCTAssertEqual(next.publishes, 1)
        XCTAssertEqual(next.row.activityDetail, "npm test --b")
    }

    /// The row's jump and the CPU figures both go by the tty.
    func testATerminalThatArrivesLaterIsPublished() throws {
        let later = try change(from: event(), to: event(tty: "/dev/ttys009"))
        XCTAssertEqual(later.publishes, 1)
        XCTAssertEqual(later.row.host.tty, "/dev/ttys009")
    }
}
