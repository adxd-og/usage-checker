import XCTest
@testable import Omelette

/// Spec 2026-12-23 backlog closure § P1, amendment A5: a session start leaves alone only a row that a
/// hook put in `working`. A row that waits for the user still goes idle on a start, as before.
@MainActor
final class AgentSessionStoreVerification4Tests: XCTestCase {
    private var directory: URL!
    private let t0 = Date(timeIntervalSince1970: 1_795_089_600)

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("AgentSessionStoreVerification4Tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private func event(
        _ kind: AgentEvent.Kind, source: AgentSource, attention: AgentAttention? = nil, startSource: String? = nil
    ) -> AgentEvent {
        AgentEvent(
            source: source, kind: kind, sessionID: "s1", cwd: "/work/alpha", toolName: nil, toolSummary: nil,
            attention: attention, isSubagent: false, host: .none, receivedAt: t0, startSource: startSource
        )
    }

    func testASessionStartStillTakesARowThatWaitsForTheUserToIdle() {
        let waits: [(AgentEvent.Kind, AgentAttention?)] = [
            (.permissionRequested, nil), (.notificationPermission, nil), (.toolStarted, .plan),
        ]
        for source in [AgentSource.claude, .codex] {
            for (kind, attention) in waits {
                let store = AgentSessionStore(historyURL: directory.appendingPathComponent("history.jsonl"))
                store.apply(event(.promptSubmitted, source: source), now: t0)
                store.apply(event(kind, source: source, attention: attention), now: t0.addingTimeInterval(1))
                XCTAssertEqual(store.sessions.first?.state, .needsYou, "\(source) \(kind)")

                store.apply(event(.sessionStart, source: source, startSource: "resume"), now: t0.addingTimeInterval(2))

                XCTAssertEqual(store.sessions.first?.state, .idle, "\(source) \(kind), then a start")
                XCTAssertEqual(store.sessions.first?.stateSince, t0.addingTimeInterval(2), "\(source) \(kind)")
            }
        }
    }
}
