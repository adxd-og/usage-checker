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

    // MARK: When the limit is back

    /// The turn can stop before the poll that reads the window full.
    func testALimitedRowLearnsWhenTheLimitIsBack() throws {
        let store = makeStore()
        var told = 0
        store.onNeedsYou = { _ in told += 1 }
        store.onDone = { _ in told += 1 }
        send(.promptSubmitted, at: 1, to: store)
        send(.turnFailed, at: 5, error: "rate_limit", to: store)
        XCTAssertNil(try row(store).turnEnd?.resetsAt)
        store.applyLimitReset(at(9_600))
        XCTAssertEqual(try row(store).turnEnd, AgentTurnEnd(reason: .limit, resetsAt: at(9_600)))
        XCTAssertEqual(try row(store).stateSince, at(5), "the same reason, known better")
        store.applyLimitReset(at(9_900))
        XCTAssertEqual(try row(store).turnEnd, AgentTurnEnd(reason: .limit, resetsAt: at(9_900)), "the reset moved")
        XCTAssertEqual(told, 0)
    }

    /// Once the limit has reset no window stands at 100% any more, and the row still says since when
    /// it is back.
    func testTheHourStaysOnTheRowOnceTheLimitIsBack() throws {
        let store = makeStore()
        store.applyLimitReset(at(9_600))
        send(.promptSubmitted, at: 1, to: store)
        send(.turnFailed, at: 5, error: "rate_limit", to: store)
        store.applyLimitReset(nil)
        XCTAssertEqual(try row(store).turnEnd, AgentTurnEnd(reason: .limit, resetsAt: at(9_600)))
    }

    /// The last poll is from before the reset it names.
    func testAResetThatHasPassedIsNotGivenToANewFailure() throws {
        let store = makeStore()
        store.applyLimitReset(at(9_600))
        send(.promptSubmitted, at: 9_601, to: store)
        send(.turnFailed, at: 9_605, error: "rate_limit", to: store)
        XCTAssertEqual(try row(store).turnEnd, AgentTurnEnd(reason: .limit))
    }

    func testATurnThatStopsAfterThatPollKnowsAtOnceAndAnotherErrorDoesNotAsk() throws {
        let store = makeStore()
        store.applyLimitReset(at(9_600))
        send(.promptSubmitted, at: 1, to: store)
        send(.turnFailed, at: 5, error: "rate_limit", to: store)
        XCTAssertEqual(try row(store).turnEnd?.resetsAt, at(9_600))
        send(.promptSubmitted, at: 6, to: store)
        send(.turnFailed, at: 7, error: "server_error", to: store)
        XCTAssertNil(try row(store).turnEnd?.resetsAt)
    }

    // MARK: After the reset

    func testALimitThatIsBackNeedsYouOnce() throws {
        let store = makeStore()
        var asked: [AgentTurnEnd?] = []
        store.onNeedsYou = { asked.append($0.turnEnd) }
        send(.promptSubmitted, at: 1, to: store)
        send(.turnFailed, at: 5, error: "rate_limit", to: store)
        send(.limitBack, at: 9_000, to: store)
        send(.limitBack, at: 9_001, to: store)
        XCTAssertEqual(try row(store).state, .needsYou)
        XCTAssertEqual(try row(store).turnEnd, AgentTurnEnd(reason: .limitBack))
        XCTAssertEqual(try row(store).stateSince, at(9_000))
        XCTAssertEqual(asked, [AgentTurnEnd(reason: .limitBack)])
    }

    func testATurnThatWentOnAfterTheResetWorksAndSendsNoBanner() throws {
        let store = makeStore()
        var told = 0
        store.onNeedsYou = { _ in told += 1 }
        store.onDone = { _ in told += 1 }
        send(.promptSubmitted, at: 1, to: store)
        send(.turnFailed, at: 5, error: "rate_limit", to: store)
        send(.limitResumed, at: 9_000, to: store)
        XCTAssertEqual(try row(store).state, .working)
        XCTAssertNil(try row(store).turnEnd)
        XCTAssertEqual(told, 0)
    }

    func testTheWaitForEnterOutlivesTheIdleNotice() throws {
        let store = makeStore()
        send(.limitBack, at: 1, to: store)
        send(.notificationIdle, at: 65, to: store)
        XCTAssertEqual(try row(store).state, .needsYou)
        XCTAssertEqual(try row(store).turnEnd?.reason, .limitBack)
    }

    /// An answer given here ends a wait for permission, and this is another one.
    func testAnAnswerToARequestDoesNotEndTheWaitForEnter() throws {
        let store = makeStore()
        send(.limitBack, at: 1, to: store)
        store.requestAnswered(for: "claude:s1", now: at(9))
        XCTAssertEqual(try row(store).state, .needsYou)
        XCTAssertEqual(try row(store).turnEnd?.reason, .limitBack)
    }

    func testAStartEndsTheWaitForEnterAndLeavesAnotherReasonStanding() throws {
        let waiting = makeStore()
        send(.limitBack, at: 1, to: waiting)
        send(.sessionStart, at: 9, start: "resume", to: waiting)
        XCTAssertEqual(try row(waiting).state, .idle)
        XCTAssertNil(try row(waiting).turnEnd)

        let limited = makeStore()
        send(.promptSubmitted, at: 1, to: limited)
        send(.turnFailed, at: 5, error: "rate_limit", to: limited)
        send(.sessionStart, at: 9, start: "compact", to: limited)
        XCTAssertEqual(try row(limited).state, .idle)
        XCTAssertEqual(try row(limited).turnEnd?.reason, .limit)
    }

    // MARK: Interrupted

    func testAnInterruptedTurnIsIdleSaysSoAndSendsNoBanner() throws {
        let store = makeStore()
        var told = 0
        store.onNeedsYou = { _ in told += 1 }
        store.onDone = { _ in told += 1 }
        send(.promptSubmitted, at: 1, to: store)
        send(.toolStarted, at: 2, tool: "Bash", to: store)
        send(.interrupted, at: 5, to: store)
        XCTAssertEqual(try row(store).state, .idle)
        XCTAssertEqual(try row(store).turnEnd, AgentTurnEnd(reason: .interrupted))
        XCTAssertEqual(told, 0)
    }

    func testAnInterruptClearsAnOpenQuestion() throws {
        let store = makeStore()
        send(.promptSubmitted, at: 1, to: store)
        send(.toolStarted, at: 2, tool: "AskUserQuestion", attention: .question(count: 1, multiSelect: false), to: store)
        XCTAssertEqual(try row(store).state, .needsYou)
        send(.interrupted, at: 5, to: store)
        XCTAssertEqual(try row(store).state, .idle)
        XCTAssertNil(try row(store).attention)
    }

    func testATurnThatSomethingElseCutIsIdleWithoutTheWord() throws {
        let store = makeStore()
        var told = 0
        store.onNeedsYou = { _ in told += 1 }
        store.onDone = { _ in told += 1 }
        send(.promptSubmitted, at: 1, to: store)
        send(.toolStarted, at: 2, tool: "Bash", to: store)
        send(.turnCut, at: 5, to: store)
        XCTAssertEqual(try row(store).state, .idle)
        XCTAssertNil(try row(store).turnEnd)
        XCTAssertEqual(told, 0)
    }

    // MARK: Background agents

    func testATurnWithBackgroundAgentsLeftWaitsForThem() throws {
        let store = makeStore()
        var finished = 0
        store.onDone = { _ in finished += 1 }
        send(.promptSubmitted, at: 1, to: store)
        send(.stop, at: 10, tasks: ["subagent": 1, "workflow": 1, "shell": 1], to: store)
        XCTAssertEqual(try row(store).state, .working)
        XCTAssertEqual(try row(store).turnEnd, AgentTurnEnd(reason: .background, agents: 2))
        XCTAssertEqual(try row(store).stateSince, at(10), "it waits since the turn ended")
        XCTAssertEqual(finished, 0)
    }

    func testTheStopWithoutThemFinishesTheTurn() throws {
        let store = makeStore()
        var finished = 0
        store.onDone = { _ in finished += 1 }
        send(.promptSubmitted, at: 1, to: store)
        send(.stop, at: 10, tasks: ["subagent": 1], to: store)
        send(.stop, at: 90, to: store)
        XCTAssertEqual(try row(store).state, .done)
        XCTAssertNil(try row(store).turnEnd)
        XCTAssertEqual(finished, 1)
    }

    func testAShellOrAMonitorLeftRunningIsAFinishedTurn() throws {
        let store = makeStore()
        send(.promptSubmitted, at: 1, to: store)
        send(.stop, at: 10, tasks: ["shell": 2, "monitor": 1], to: store)
        XCTAssertEqual(try row(store).state, .done)
        XCTAssertNil(try row(store).turnEnd)
    }

    /// Claude Code sends the idle notice only while no background agent runs.
    func testTheIdleNoticeEndsTheWaitWithoutABanner() throws {
        let store = makeStore()
        var finished = 0
        store.onDone = { _ in finished += 1 }
        send(.promptSubmitted, at: 1, to: store)
        send(.stop, at: 10, tasks: ["subagent": 1], to: store)
        send(.notificationIdle, at: 70, to: store)
        XCTAssertEqual(try row(store).state, .idle)
        XCTAssertNil(try row(store).turnEnd)
        XCTAssertEqual(try row(store).stateSince, at(70))
        XCTAssertEqual(finished, 0)
    }

    /// The agents of a wait die with their process. A compaction starts none.
    func testAStartThatSaysTheProcessIsNewEndsTheWait() throws {
        let starts: [(String?, AgentState)] = [
            ("startup", .idle), ("resume", .idle), ("clear", .idle),
            ("compact", .working), ("fork", .working), ("a word of a later version", .working), (nil, .working),
        ]
        for (source, state) in starts {
            let store = makeStore()
            send(.promptSubmitted, at: 1, to: store)
            send(.stop, at: 10, tasks: ["subagent": 1], to: store)
            send(.sessionStart, at: 80, start: source, to: store)
            XCTAssertEqual(try row(store).state, state, source ?? "no source")
            XCTAssertEqual(try row(store).turnEnd?.reason, state == .idle ? nil : .background, source ?? "no source")
        }
    }

    /// A real session's six events in the order they came (`CapturedTurn.withAgent`): what the agent
    /// answered comes back as a prompt, which ends the wait, and the `Stop` after it the turn.
    func testASessionThatLeftAnAgentRunningFinishesOnceAfterItsReport() throws {
        let store = makeStore()
        var finished = 0
        store.onDone = { _ in finished += 1 }
        var states: [AgentState] = []
        var waitsFor: [Int?] = []
        for (step, payload) in CapturedTurn.withAgent.enumerated() {
            let moment = at(TimeInterval(step))
            let line = AgentFixture.envelope(payload: payload, receivedAt: moment.timeIntervalSince1970)
            store.apply(try AgentEventDecoder.decode(line), now: moment)
            states.append(try row(store).state)
            waitsFor.append(try row(store).turnEnd?.agents)
        }
        XCTAssertEqual(states, [.idle, .working, .working, .working, .working, .done])
        XCTAssertEqual(waitsFor, [nil, nil, 1, 1, nil, nil])
        XCTAssertEqual(finished, 1)
    }

    func testAnotherCountIsTheSameWait() throws {
        let store = makeStore()
        send(.promptSubmitted, at: 1, to: store)
        send(.stop, at: 10, tasks: ["subagent": 2], to: store)
        send(.stop, at: 90, tasks: ["subagent": 1], to: store)
        XCTAssertEqual(try row(store).turnEnd?.agents, 1)
        XCTAssertEqual(try row(store).stateSince, at(10))
    }

    /// Hooks are async: a tool call can overtake the prompt that brings an agent's report.
    func testAToolCallAfterTheWaitIsWork() throws {
        let store = makeStore()
        send(.promptSubmitted, at: 1, to: store)
        send(.stop, at: 10, tasks: ["subagent": 1], to: store)
        send(.toolStarted, at: 90, tool: "Bash", to: store)
        XCTAssertEqual(try row(store).state, .working)
        XCTAssertNil(try row(store).turnEnd)
        XCTAssertEqual(try row(store).stateSince, at(90))
    }

    // MARK: Late tool events

    func testAToolEventFromBeforeTheEndChangesNothingButTheLastSeenTime() throws {
        let ends: [(AgentEvent.Kind, String?, [String: Int])] = [
            (.stop, nil, [:]), (.stop, nil, ["subagent": 1]), (.turnFailed, "server_error", [:]), (.interrupted, nil, [:]),
            (.turnCut, nil, [:]),
        ]
        for (kind, error, tasks) in ends {
            let store = makeStore()
            send(.promptSubmitted, at: 1, to: store)
            send(.toolStarted, at: 2, tool: "Bash", to: store)
            send(kind, at: 5, error: error, tasks: tasks, to: store)
            let ended = try row(store)
            send(.toolFinished, at: 7, stamped: 4, tool: "Read", to: store)
            send(.toolStarted, at: 8, stamped: 4.5, tool: "Edit", to: store)
            XCTAssertEqual(try row(store), ended, "\(kind)")
            XCTAssertEqual(store.withExactTimes([ended]).first?.lastEventAt, at(8), "\(kind)")
            XCTAssertEqual(store.lastEventAt, at(8), "\(kind)")
        }
    }

    func testAToolEventFromAfterTheEndWakesTheRow() throws {
        let store = makeStore()
        send(.promptSubmitted, at: 1, to: store)
        send(.stop, at: 7, stamped: 5, to: store)
        send(.toolStarted, at: 8, stamped: 6, tool: "Bash", to: store)
        XCTAssertEqual(try row(store).state, .working)
        XCTAssertEqual(try row(store).activity, "Bash: swift build")
    }

    /// The Mac's clock was set back during the pause: the new turn's events are not the old one's.
    func testAPromptForgetsTheEndBeforeIt() throws {
        let store = makeStore()
        send(.promptSubmitted, at: 1, to: store)
        send(.stop, at: 50, to: store)
        send(.promptSubmitted, at: 60, stamped: 10, to: store)
        send(.toolStarted, at: 61, stamped: 11, tool: "Bash", to: store)
        XCTAssertEqual(try row(store).activity, "Bash: swift build")
    }

    func testCodexKeepsTodaysRule() throws {
        let store = makeStore()
        send(.promptSubmitted, at: 1, source: .codex, to: store)
        send(.stop, at: 5, source: .codex, to: store)
        send(.toolFinished, at: 7, stamped: 4, source: .codex, tool: "Bash", to: store)
        XCTAssertEqual(try row(store).state, .working)
    }

    /// The prompt after a turn can overtake the turn's own end. The turn that runs is not over.
    func testAnEndFromBeforeThePromptChangesNothingButTheLastSeenTime() throws {
        let ends: [(AgentEvent.Kind, String?)] = [
            (.stop, nil), (.turnFailed, "server_error"), (.interrupted, nil), (.turnCut, nil),
        ]
        for (kind, error) in ends {
            let store = makeStore()
            var finished = 0
            store.onDone = { _ in finished += 1 }
            send(.promptSubmitted, at: 1, to: store)
            send(.promptSubmitted, at: 11, stamped: 10, to: store)
            let working = try row(store)
            send(kind, at: 12, stamped: 9, error: error, to: store)
            XCTAssertEqual(try row(store), working, "\(kind)")
            XCTAssertEqual(store.lastEventAt, at(12), "\(kind)")
            XCTAssertEqual(finished, 0, "\(kind)")
            send(.stop, at: 20, to: store)
            XCTAssertEqual(try row(store).state, .done, "its own Stop ends it")
            XCTAssertEqual(finished, 1, "\(kind)")
        }
    }

    // MARK: The error's banner

    func testAStoppedTurnIsAnnouncedOnceAndALimitIsNot() throws {
        let store = makeStore()
        var stopped: [String?] = []
        var other = 0
        store.onStopped = { stopped.append($0.turnEnd?.error) }
        store.onNeedsYou = { _ in other += 1 }
        store.onDone = { _ in other += 1 }
        send(.promptSubmitted, at: 1, to: store)
        send(.turnFailed, at: 5, error: "server_error", to: store)
        send(.turnFailed, at: 6, error: "server_error", to: store)
        send(.notificationIdle, at: 65, to: store)
        XCTAssertEqual(stopped, ["server_error"])
        send(.promptSubmitted, at: 70, to: store)
        send(.turnFailed, at: 75, error: "server_error", to: store)
        XCTAssertEqual(stopped, ["server_error", "server_error"], "the next turn's is news")
        send(.promptSubmitted, at: 80, to: store)
        send(.turnFailed, at: 85, error: "rate_limit", to: store)
        XCTAssertEqual(stopped.count, 2)
        XCTAssertEqual(other, 0)
    }
}
