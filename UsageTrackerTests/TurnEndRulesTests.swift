import XCTest
@testable import Omelette

/// Spec 2026-12-23 features 4.5 § F5: which error is a limit, which event is late, and which
/// background tasks keep a turn from being finished.
final class TurnEndRulesTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    func testARateLimitIsALimitAndEveryOtherErrorAnError() {
        XCTAssertEqual(TurnEndRules.reason(error: "rate_limit"), .limit)
        for error in ["server_error", "billing_error", "unknown", "", nil] {
            XCTAssertEqual(TurnEndRules.reason(error: error), .error, error ?? "no error")
        }
    }

    /// The kind goes into `status.json`: only a word such as Claude Code writes gets there.
    func testAnErrorsKindIsAWordOrUnknown() {
        XCTAssertEqual(TurnEndRules.errorKind("server_error"), "server_error")
        XCTAssertEqual(TurnEndRules.errorKind("http_529"), "http_529")
        XCTAssertEqual(TurnEndRules.errorKind(String(repeating: "a", count: 64)).count, 64)
        for raw in [nil, "", "Server Error", "line\nbreak", "\u{1B}[31m", "ошибка", String(repeating: "a", count: 65)] {
            XCTAssertEqual(TurnEndRules.errorKind(raw), "unknown", raw ?? "no error")
        }
    }

    func testOnlyAnEventStampedBeforeTheEndIsLate() {
        XCTAssertTrue(TurnEndRules.isLate(eventAt: t0.addingTimeInterval(-0.001), endedAt: t0))
        XCTAssertFalse(TurnEndRules.isLate(eventAt: t0, endedAt: t0))
        XCTAssertFalse(TurnEndRules.isLate(eventAt: t0.addingTimeInterval(1), endedAt: t0))
        XCTAssertFalse(TurnEndRules.isLate(eventAt: t0, endedAt: nil))
    }

    func testAgentsKeepATurnFromBeingFinishedAndAShellOrAMonitorDoesNot() {
        for type in ["subagent", "workflow", "teammate", "cloud session"] {
            XCTAssertTrue(TurnEndRules.holdsFinished(tasks: [type: 1]), type)
        }
        for type in ["shell", "monitor", "MCP task", "a type of a later version"] {
            XCTAssertFalse(TurnEndRules.holdsFinished(tasks: [type: 3]), type)
        }
        XCTAssertFalse(TurnEndRules.holdsFinished(tasks: [:]))
        XCTAssertEqual(TurnEndRules.backgroundAgents(in: ["subagent": 2, "workflow": 1, "shell": 4]), 3)
        XCTAssertEqual(
            TurnEndRules.backgroundAgents(in: ["subagent": Int.max, "workflow": Int.max, "teammate": -5]), 19_998,
            "counts from a file add up without a trap"
        )
    }

    func testTheTasksAreCountedFromTheListAndFromTheHelpersCounts() {
        let list: [Any] = [
            ["id": "1", "type": "subagent"], ["id": "2", "type": "subagent"], ["id": "3", "type": "shell"],
            ["id": "4"], "not a task", ["id": "5", "type": 7],
        ]
        XCTAssertEqual(TurnEndRules.taskCounts(list), ["subagent": 2, "shell": 1])
        XCTAssertEqual(
            TurnEndRules.taskCounts(["subagent": 2, "shell": 0, "monitor": -1, "teammate": "two"] as [String: Any]),
            ["subagent": 2]
        )
        XCTAssertEqual(TurnEndRules.taskCounts(["subagent": 1_000_000]), ["subagent": 9_999])
        XCTAssertEqual(TurnEndRules.taskCounts(nil), [:])
        XCTAssertEqual(TurnEndRules.taskCounts("subagent"), [:])
    }

    /// Claude Code's documentation lists no values for `status`. `completed` is the word an agent's
    /// report carries (`CapturedTurn.agentReport`); one nobody has seen may still be running.
    func testATaskThatHasEndedIsNotCounted() {
        let list: [Any] = [
            ["id": "1", "type": "subagent", "status": "running"],
            ["id": "2", "type": "subagent", "status": "completed"],
            ["id": "3", "type": "workflow", "status": "a word of a later version"],
            ["id": "4", "type": "teammate"],
        ]
        XCTAssertEqual(TurnEndRules.taskCounts(list), ["subagent": 1, "workflow": 1, "teammate": 1])
        XCTAssertEqual(TurnEndRules.taskCounts([["type": "subagent", "status": "completed"]]), [:])
    }

    /// A tool event is late for the end of its turn, an end for the prompt after it, and nothing else
    /// is ever late.
    func testAnEndFromBeforeTheTurnThatRunsIsLate() {
        func event(_ kind: AgentEvent.Kind, _ seconds: TimeInterval) -> AgentEvent {
            AgentEvent(
                source: .claude, kind: kind, sessionID: "s1", cwd: nil, toolName: nil, toolSummary: nil,
                isSubagent: false, host: .none, receivedAt: t0.addingTimeInterval(seconds)
            )
        }
        let ends: [AgentEvent.Kind] = [.stop, .turnFailed, .interrupted, .turnCut]
        for kind in ends {
            XCTAssertTrue(TurnEndRules.isLate(event(kind, -0.001), startedAt: t0, endedAt: nil), "\(kind)")
            XCTAssertFalse(TurnEndRules.isLate(event(kind, 0), startedAt: t0, endedAt: nil), "\(kind)")
            XCTAssertFalse(TurnEndRules.isLate(event(kind, -1), startedAt: nil, endedAt: t0), "\(kind)")
        }
        let tools: [AgentEvent.Kind] = [.toolStarted, .toolFinished]
        for kind in tools {
            XCTAssertTrue(TurnEndRules.isLate(event(kind, -0.001), startedAt: nil, endedAt: t0), "\(kind)")
            XCTAssertFalse(TurnEndRules.isLate(event(kind, -1), startedAt: t0, endedAt: nil), "\(kind)")
        }
        let others: [AgentEvent.Kind] = [
            .sessionStart, .promptSubmitted, .permissionRequested, .notificationIdle, .limitResumed, .limitBack,
        ]
        for kind in others {
            XCTAssertFalse(TurnEndRules.isLate(event(kind, -1), startedAt: t0, endedAt: t0), "\(kind)")
        }
    }
}
