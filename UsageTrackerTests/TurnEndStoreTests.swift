import XCTest
@testable import Omelette

/// Spec 2026-12-23 features 4.5 § F5: what ended a turn is a reason beside the state, and the two
/// move together.
@MainActor
final class TurnEndStoreTests: XCTestCase {
    nonisolated(unsafe) private var directory: URL!
    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("TurnEndStoreTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private func makeStore() -> AgentSessionStore {
        AgentSessionStore(historyURL: directory.appendingPathComponent("agent-sessions.jsonl"))
    }

    private func at(_ seconds: TimeInterval) -> Date { t0.addingTimeInterval(seconds) }

    /// One event of session "s1", arriving at `seconds` and stamped by the helper at `stamped`.
    private func send(
        _ kind: AgentEvent.Kind, at seconds: TimeInterval, stamped: TimeInterval? = nil,
        source: AgentSource = .claude, tool: String? = nil, attention: AgentAttention? = nil,
        error: String? = nil, tasks: [String: Int] = [:], start: String? = nil,
        to store: AgentSessionStore
    ) {
        store.apply(
            AgentEvent(
                source: source, kind: kind, sessionID: "s1", cwd: "/Users/tester/Projects/alpha",
                toolName: tool, toolSummary: tool.map { "\($0): swift build" }, attention: attention,
                isSubagent: false, host: .none, receivedAt: at(stamped ?? seconds),
                startSource: start, turnError: error, backgroundTasks: tasks
            ),
            now: at(seconds)
        )
    }

    private func row(_ store: AgentSessionStore) throws -> AgentSession {
        try XCTUnwrap(store.sessions.first)
    }

    // MARK: A turn that stopped on an API error

    func testATurnThatStopsOnALimitIsIdleBecauseOfTheLimit() throws {
        let store = makeStore()
        var told: [AgentState] = []
        store.onNeedsYou = { told.append($0.state) }
        store.onDone = { told.append($0.state) }
        send(.promptSubmitted, at: 1, to: store)
        send(.turnFailed, at: 5, error: "rate_limit", to: store)
        XCTAssertEqual(try row(store).state, .idle)
        XCTAssertEqual(try row(store).turnEnd, AgentTurnEnd(reason: .limit))
        XCTAssertEqual(told, [], "a limit sends no banner")
    }

    func testATurnThatStopsOnAnotherErrorIsIdleAndKeepsItsKind() throws {
        let store = makeStore()
        send(.promptSubmitted, at: 1, to: store)
        send(.toolStarted, at: 2, tool: "AskUserQuestion", attention: .question(count: 1, multiSelect: false), to: store)
        send(.turnFailed, at: 5, error: "server_error", to: store)
        XCTAssertEqual(try row(store).state, .idle)
        XCTAssertEqual(try row(store).turnEnd, AgentTurnEnd(reason: .error, error: "server_error"))
        XCTAssertNil(try row(store).attention, "nobody is waiting for that answer any more")
    }

    func testTheReasonOutlivesTheIdleNotice() throws {
        let store = makeStore()
        send(.promptSubmitted, at: 1, to: store)
        send(.turnFailed, at: 5, error: "server_error", to: store)
        send(.notificationIdle, at: 65, to: store)
        XCTAssertEqual(try row(store).state, .idle)
        XCTAssertEqual(try row(store).turnEnd?.reason, .error)
    }

    func testTheNextPromptOrARealEventOfWorkClearsTheReason() throws {
        let next: [(AgentEvent.Kind, AgentState)] = [
            (.promptSubmitted, .working), (.toolStarted, .working), (.toolFinished, .working),
            (.permissionRequested, .needsYou), (.stop, .done),
        ]
        for (kind, state) in next {
            let store = makeStore()
            send(.promptSubmitted, at: 1, to: store)
            send(.turnFailed, at: 5, error: "server_error", to: store)
            send(kind, at: 9, tool: "Bash", to: store)
            XCTAssertEqual(try row(store).state, state, "\(kind)")
            XCTAssertNil(try row(store).turnEnd, "\(kind)")
        }
    }

    func testTheTimeCountsFromTheReason() throws {
        let store = makeStore()
        send(.promptSubmitted, at: 1, to: store)
        send(.notificationIdle, at: 70, to: store)
        send(.turnFailed, at: 90, error: "server_error", to: store)
        XCTAssertEqual(try row(store).stateSince, at(90), "idle before and after, and another thing to say")
        send(.notificationIdle, at: 150, to: store)
        XCTAssertEqual(try row(store).stateSince, at(90))
    }

    /// The "finished" banner's count of turns: a start that comes after a finished turn cannot vouch
    /// for the ones before it, and a failed turn is one.
    func testAFailedTurnIsATurnThatFinished() throws {
        let store = makeStore()
        send(.promptSubmitted, at: 1, to: store)
        send(.turnFailed, at: 5, error: "server_error", to: store)
        send(.sessionStart, at: 6, start: "startup", to: store)
        XCTAssertFalse(try row(store).startWasSeen)
        XCTAssertEqual(try row(store).turnEnd?.reason, .error, "a start alone does not clear it")
    }
}
