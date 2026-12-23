import Combine
import XCTest
@testable import Omelette

/// UX pass 2026-12-23 § U1, O16: a hook event redraws a row, not the island. The store publishes
/// when a row's content or the set of rows changes; the exact times it keeps to itself still
/// decide what is stale and what the history says.
@MainActor
final class AgentSessionStorePublishTests: XCTestCase {
    private var directory: URL!
    private var historyURL: URL { directory.appendingPathComponent("agent-sessions.jsonl") }
    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    private let hour: TimeInterval = 3600

    override func setUp() async throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("AgentSessionStorePublishTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private func at(_ seconds: TimeInterval) -> Date { t0.addingTimeInterval(seconds) }

    private func event(_ kind: AgentEvent.Kind, _ id: String = "s1", summary: String? = nil, pid: Int32? = nil) -> AgentEvent {
        AgentEvent(
            source: .claude, kind: kind, sessionID: id, cwd: "/tmp/alpha",
            toolName: summary == nil ? nil : "Edit", toolSummary: summary, isSubagent: false,
            host: AgentHostInfo(pid: pid, bundleID: nil, tty: nil), receivedAt: t0
        )
    }

    private func scanned(_ id: String, _ state: AgentState = .working, writtenAt: Date) -> AgentSession {
        Fixture.agentSession(
            sessionID: id, state: state, stateSince: writtenAt, lastEventAt: writtenAt, startedAt: writtenAt,
            isApproximate: true
        )
    }

    private func publishes(_ store: AgentSessionStore, during work: () -> Void) -> Int {
        var count = 0
        let watch = store.objectWillChange.sink { count += 1 }
        defer { watch.cancel() }
        work()
        return count
    }

    // MARK: Counting

    func testFiftyEventsThatChangeNothingPublishNothing() {
        let store = AgentSessionStore(historyURL: historyURL)
        store.apply(event(.promptSubmitted), now: t0)
        store.apply(event(.toolStarted, summary: "Edit a.swift"), now: at(1))
        let count = publishes(store) {
            for i in 0..<50 {
                store.apply(event(i.isMultiple(of: 2) ? .toolFinished : .toolStarted, summary: "Edit a.swift"), now: at(10 + Double(i)))
            }
        }
        XCTAssertEqual(count, 0)
        XCTAssertEqual(store.lastEventAt, at(59), "Settings still reads the exact time")
        XCTAssertEqual(store.sessions.first?.lastEventAt, at(1), "a row carries the time of its last publish")
    }

    func testTwentyNewSummariesAreTwentyPublishes() {
        let store = AgentSessionStore(historyURL: historyURL)
        store.apply(event(.promptSubmitted), now: t0)
        let count = publishes(store) {
            for i in 0..<20 { store.apply(event(.toolStarted, summary: "Edit \(i).swift"), now: at(Double(i))) }
        }
        XCTAssertEqual(count, 20, "one assignment an event, sorting included")
    }

    /// The `Notification` that follows a `PermissionRequest` says the same thing again.
    func testTheSameWaitSaidTwiceIsOnePublish() {
        let store = AgentSessionStore(historyURL: historyURL)
        store.apply(event(.promptSubmitted), now: t0)
        let count = publishes(store) {
            store.apply(event(.permissionRequested, summary: "Edit a.swift"), now: at(1))
            store.apply(event(.notificationPermission), now: at(2))
        }
        XCTAssertEqual(count, 1)
    }

    /// `AgentResourceRules.isOwnTree` compares a row's last event with the age of its tty's
    /// processes, so a session resumed in a new tab has to say so at once.
    func testASessionStartIsPublishedEvenWhenTheRowLooksTheSame() {
        let store = AgentSessionStore(historyURL: historyURL)
        store.apply(event(.sessionStart), now: t0)
        XCTAssertEqual(publishes(store) { store.apply(event(.sessionStart), now: at(60)) }, 1)
        XCTAssertEqual(store.sessions.first?.lastEventAt, at(60))
    }

    func testEndingAndPruningAreOnePublishEach() {
        let store = AgentSessionStore(historyURL: historyURL)
        for id in ["a", "b", "c"] { store.apply(event(.sessionStart, id, pid: Int32.max), now: t0) }
        XCTAssertEqual(publishes(store) { store.apply(event(.sessionEnd, "a"), now: at(1)) }, 1)
        XCTAssertEqual(publishes(store) { store.pruneStale(now: at(3 * hour), ttyAlive: { _ in true }) }, 1)
        XCTAssertTrue(store.sessions.isEmpty)
    }

    // MARK: What the exact times still decide

    func testAQuietRowGetsItsExactTimeWithTheNextPublish() {
        let store = AgentSessionStore(historyURL: historyURL)
        store.apply(event(.toolStarted, "s1", summary: "Edit a.swift"), now: t0)
        store.apply(event(.toolFinished, "s1"), now: at(100))
        store.apply(event(.sessionStart, "s2"), now: at(200))
        XCTAssertEqual(store.sessions.first { $0.sessionID == "s1" }?.lastEventAt, at(100))
    }

    func testQuietEventsKeepASessionAliveAndDateItsEnd() throws {
        let store = AgentSessionStore(historyURL: historyURL)
        store.apply(event(.toolStarted, summary: "Edit a.swift", pid: Int32.max), now: t0)
        store.apply(event(.toolFinished, pid: Int32.max), now: at(2.5 * hour))
        store.pruneStale(now: at(3 * hour), ttyAlive: { _ in true })
        XCTAssertEqual(store.sessions.count, 1, "heard from half an hour ago")
        store.pruneStale(now: at(4.5 * hour + 1), ttyAlive: { _ in true })
        XCTAssertTrue(store.sessions.isEmpty)
        XCTAssertEqual(try AgentHistoryStore(fileURL: historyURL).load().first?.endedAt, at(2.5 * hour))
    }

    func testALogThatOnlyGrowsPublishesNothingAndIsNotPruned() {
        let store = AgentSessionStore(historyURL: historyURL)
        store.mergePassive([scanned("p", writtenAt: t0)], now: t0)
        let count = publishes(store) {
            for i in 1...30 {
                let now = at(Double(i) * 360)
                store.mergePassive([scanned("p", writtenAt: now)], now: now)
            }
        }
        XCTAssertEqual(count, 0)
        store.pruneStale(now: at(3 * hour + 1), ttyAlive: { _ in true })
        XCTAssertEqual(store.sessions.count, 1, "written a second ago")
    }

    func testAScanThatChangesARowIsOnePublish() {
        let store = AgentSessionStore(historyURL: historyURL)
        store.mergePassive([scanned("p", writtenAt: t0), scanned("q", writtenAt: t0)], now: t0)
        let count = publishes(store) {
            store.mergePassive([scanned("p", .idle, writtenAt: at(5)), scanned("q", writtenAt: at(5))], now: at(5))
        }
        XCTAssertEqual(count, 1)
        XCTAssertEqual(store.sessions.map(\.sessionID), ["q", "p"], "sorted by state")
    }

    // MARK: The Agents tab's reload

    /// The tab redraws for the publish and reads the log then, so the record is written first.
    func testAnEndedSessionIsCountedAndWrittenBeforeTheListPublishes() throws {
        let store = AgentSessionStore(historyURL: historyURL)
        store.apply(event(.sessionStart), now: t0)
        var seen: [(ended: Int, written: Int)] = []
        let watch = store.$sessions.dropFirst().sink { [historyURL] _ in
            let written = (try? AgentHistoryStore(fileURL: historyURL).load().count) ?? -1
            seen.append((store.endedCount, written))
        }
        defer { watch.cancel() }
        store.apply(event(.sessionEnd), now: at(1))
        XCTAssertEqual(seen.map(\.ended), [1])
        XCTAssertEqual(seen.map(\.written), [1])
    }

    func testOnlyASessionThatLeavesARecordIsCounted() {
        let store = AgentSessionStore(historyURL: historyURL)
        store.mergePassive([scanned("p", writtenAt: t0)], now: t0)
        store.pruneStale(now: at(3 * hour), ttyAlive: { _ in true })
        XCTAssertEqual(store.endedCount, 0, "a guessed row writes no history")
        store.apply(event(.sessionStart, "a", pid: Int32.max), now: at(3 * hour))
        store.pruneStale(now: at(6 * hour), ttyAlive: { _ in true })
        XCTAssertEqual(store.endedCount, 1)
    }
}
