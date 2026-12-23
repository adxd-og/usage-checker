import Combine
import XCTest
@testable import Omelette

/// The monitor's sleep, ended by the test: one `wake()` is one cadence gone by, whether the loop
/// is asleep already or not yet.
private final class Cadence: @unchecked Sendable {
    private let lock = NSLock()
    private var waker: AsyncStream<Never>.Continuation?
    private var isDue = false

    func wake() {
        lock.withLock {
            guard let waker else { isDue = true; return }
            waker.finish()
            self.waker = nil
        }
    }

    func sleep() async {
        let (parked, waker) = AsyncStream<Never>.makeStream()
        lock.withLock {
            if isDue { waker.finish() } else { self.waker = waker }
            isDue = false
        }
        for await _ in parked {}
    }
}

/// Stands in for the session store: the rows as it publishes them, and the exact times it keeps
/// to itself.
@MainActor
private final class Rows {
    @Published var sessions: [AgentSession] = []
    var heardAt: [String: Date] = [:]

    func exact(_ rows: [AgentSession]) -> [AgentSession] {
        rows.map { row in
            var row = row
            row.lastEventAt = heardAt[row.id] ?? row.lastEventAt
            return row
        }
    }
}

/// UX pass 2026-12-23 § U1, O16 with spec 2026-11-19 agent resources § Which processes: of two
/// sessions on one terminal the one heard from last shows its figures, to the event, though the
/// store publishes only what a row shows.
@MainActor
final class AgentSharedTerminalTests: XCTestCase {
    private typealias F = AgentProcessFixture

    private var directory: URL!
    private var store: AgentSessionStore!

    override func setUp() async throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("AgentSharedTerminalTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        store = AgentSessionStore(historyURL: directory.appendingPathComponent("agent-sessions.jsonl"))
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private func at(_ seconds: TimeInterval) -> Date { F.t0.addingTimeInterval(seconds) }

    private func apply(
        _ kind: AgentEvent.Kind, _ id: String, on tty: String = F.tab, summary: String? = nil, at seconds: TimeInterval
    ) {
        store.apply(
            AgentEvent(
                source: .claude, kind: kind, sessionID: id, cwd: "/tmp/alpha",
                toolName: summary == nil ? nil : "Edit", toolSummary: summary, isSubagent: false,
                host: AgentHostInfo(pid: nil, bundleID: nil, tty: tty), receivedAt: F.t0
            ),
            now: at(seconds)
        )
    }

    private func makeMonitor(_ cadence: Cadence) -> AgentResourceMonitor {
        AgentResourceMonitor(
            sampler: FakeMachine().sampler(), now: { AgentProcessFixture.t0 }, sleep: { _ in await cadence.sleep() }
        )
    }

    /// Does `work` and waits until exactly the sessions `ids` show figures.
    private func wait(for ids: Set<String>, in monitor: AgentResourceMonitor, after work: () -> Void) async {
        let shown = expectation(description: "figures for \(ids.sorted())")
        let watch = monitor.$bySession.first { Set($0.keys) == ids }.sink { _ in shown.fulfill() }
        work()
        await fulfillment(of: [shown], timeout: 5)
        watch.cancel()
    }

    // MARK: The store's rows

    func testAnEventThatChangesNoRowStillMakesItsSessionTheOwner() {
        apply(.promptSubmitted, "a", at: 0)
        apply(.toolStarted, "a", summary: "Edit a.swift", at: 1)
        apply(.sessionStart, "b", at: 60)
        XCTAssertEqual(AgentResourceRules.owners(of: store.withExactTimes(store.sessions)), ["claude:b": F.tab])

        var publishes = 0
        let watch = store.objectWillChange.sink { publishes += 1 }
        apply(.toolFinished, "a", at: 61)
        watch.cancel()

        XCTAssertEqual(publishes, 0, "the row looks the same")
        XCTAssertEqual(AgentResourceRules.owners(of: store.withExactTimes(store.sessions)), ["claude:a": F.tab])
    }

    // MARK: The monitor

    func testTheNextSampleMovesTheFiguresWithoutAPublish() async {
        let host = AgentHostInfo(pid: nil, bundleID: nil, tty: F.tab)
        let a = Fixture.agentSession(sessionID: "a", lastEventAt: at(1), host: host)
        let b = Fixture.agentSession(sessionID: "b", lastEventAt: at(60), host: host)
        let rows = Rows(), cadence = Cadence()
        rows.sessions = [a, b]
        let monitor = makeMonitor(cadence)
        await wait(for: [b.id], in: monitor) { monitor.follow(rows.$sessions, exactTimes: rows.exact) }

        var publishes = 0
        let watch = rows.$sessions.dropFirst().sink { _ in publishes += 1 }
        rows.heardAt[a.id] = at(61)
        XCTAssertEqual(Set(monitor.bySession.keys), [b.id], "nothing was sampled yet")
        await wait(for: [a.id], in: monitor) { cadence.wake() }
        watch.cancel()

        XCTAssertEqual(monitor.bySession[a.id], monitor.byTTY[F.tab])
        XCTAssertEqual(publishes, 0)
        monitor.update(sessions: [])
    }

    func testTheMonitorReadsTheExactTimesOfTheStoreItFollows() async {
        apply(.toolStarted, "a", summary: "Edit a.swift", at: 1)
        apply(.sessionStart, "b", at: 60)
        let cadence = Cadence()
        let monitor = makeMonitor(cadence)
        await wait(for: ["claude:b"], in: monitor) { monitor.follow(store) }
        apply(.toolFinished, "a", at: 61)
        await wait(for: ["claude:a"], in: monitor) { cadence.wake() }
        monitor.update(sessions: [])
    }

    /// No sample between the start and the figures: the tab's own were read before.
    func testASessionResumedInANewTabTakesTheTabsFiguresAtOnce() async {
        apply(.promptSubmitted, "a", at: 0)
        apply(.promptSubmitted, "b", on: F.otherTab, at: 1)
        let monitor = makeMonitor(Cadence())
        await wait(for: ["claude:a", "claude:b"], in: monitor) { monitor.follow(store) }
        apply(.sessionStart, "b", at: 60)
        XCTAssertEqual(Set(monitor.bySession.keys), ["claude:b"])
        XCTAssertEqual(monitor.bySession["claude:b"]?.memoryBytes, 1899 * F.mb, "the new tab's tree")
        monitor.update(sessions: [])
    }

    /// The new tab got the old one's device name, so the row looks the same: only the time of the
    /// start says that the tree is the session's.
    func testASessionResumedUnderTheSameDeviceNameTakesItsFiguresAtOnce() async {
        let beforeTheTab: TimeInterval = -9000
        apply(.promptSubmitted, "a", at: beforeTheTab)
        apply(.promptSubmitted, "b", on: F.otherTab, at: 1)
        let monitor = makeMonitor(Cadence())
        await wait(for: ["claude:b"], in: monitor) { monitor.follow(store) }
        apply(.sessionStart, "a", at: 60)
        XCTAssertEqual(Set(monitor.bySession.keys), ["claude:a", "claude:b"])
        monitor.update(sessions: [])
    }
}
