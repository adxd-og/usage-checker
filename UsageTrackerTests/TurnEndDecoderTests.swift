import XCTest
@testable import Omelette

/// Spec 2026-12-23 features 4.5 § F5: the payloads Claude Code sends when a turn ends in another way
/// than a plain `Stop`. The `Stop`s are captured (`CapturedTurn`); the failed turn, the interrupt and
/// the limit notices are typed from the documentation (`DocumentedTurn`).
final class TurnEndDecoderTests: XCTestCase {
    private func decode(_ payload: String) throws -> AgentEvent {
        try AgentEventDecoder.decode(AgentFixture.envelope(payload: payload))
    }

    func testAFailedTurnNamesItsError() throws {
        let failed = try decode(DocumentedTurn.failed("server_error"))
        XCTAssertEqual(failed.kind, .turnFailed)
        XCTAssertEqual(failed.turnError, "server_error")
        XCTAssertEqual(try decode(AgentFixture.claude("StopFailure")).turnError, "unknown")
        let stop = CapturedTurn.stop.replacingOccurrences(
            of: #""stop_hook_active":false"#, with: #""stop_hook_active":false,"error":"server_error""#
        )
        XCTAssertNil(try decode(stop).turnError, "only a failed turn has one")
    }

    func testAnInterruptIsReadAndItsSourceIsNoStart() throws {
        let interrupt = try decode(DocumentedTurn.interrupt())
        XCTAssertEqual(interrupt.kind, .interrupted)
        XCTAssertNil(interrupt.startSource)
        XCTAssertEqual(try decode(CapturedTurn.start).startSource, "startup")
    }

    func testTwoOfTheLimitNoticesMeanSomethingForTheRow() throws {
        XCTAssertEqual(try decode(DocumentedTurn.notice("quota_auto_resume_fired")).kind, .limitResumed)
        XCTAssertEqual(try decode(DocumentedTurn.notice("quota_auto_resume_stale")).kind, .limitBack)
        XCTAssertEqual(
            try decode(DocumentedTurn.notice("quota_auto_resume_disabled")).kind,
            .unknown("Notification:quota_auto_resume_disabled"), "the limit stands as it stood"
        )
    }

    func testAStopCarriesItsBackgroundTasksByType() throws {
        XCTAssertEqual(try decode(CapturedTurn.agentStop).kind, .stop)
        XCTAssertEqual(try decode(CapturedTurn.agentStop).backgroundTasks, ["subagent": 1])
        XCTAssertEqual(try decode(CapturedTurn.stop).backgroundTasks, [:])
        let both = "[\(CapturedTurn.runningAgent),\(DocumentedTurn.shellTask)]"
        XCTAssertEqual(
            try decode(CapturedTurn.plainStop(message: "ok", tasks: both)).backgroundTasks, ["subagent": 1, "shell": 1]
        )
        XCTAssertEqual(
            try decode(CapturedTurn.plainStop(message: "ok", tasks: #"{"subagent":2}"#)).backgroundTasks,
            ["subagent": 2], "the helper's counts, sent in place of a list that is too big"
        )
        XCTAssertEqual(try decode(AgentFixture.stop).backgroundTasks, [:], "an older Claude Code sends no list")

        let agent = try decode(CapturedTurn.agentSubagentStop)
        XCTAssertEqual(agent.kind, .unknown("SubagentStop"))
        XCTAssertTrue(agent.isSubagent)
        XCTAssertEqual(agent.backgroundTasks, [:], "it carries the list too, and only a Stop is asked")
    }

    /// Codex rows keep today's states.
    func testCodexsEventsAreReadAsBefore() throws {
        func codex(_ event: String, _ extra: String = "") throws -> AgentEvent {
            try AgentEventDecoder.decode(AgentFixture.envelope(
                source: "codex", payload: AgentFixture.codexHook(event, extra: extra), transport: "hook"
            ))
        }
        XCTAssertEqual(try codex("StopFailure", #""error":"rate_limit""#).kind, .unknown("StopFailure"))
        XCTAssertEqual(try codex("Interrupt").kind, .unknown("Interrupt"))
        XCTAssertEqual(try codex("Stop", #""background_tasks":[{"type":"subagent"}]"#).backgroundTasks, [:])
    }

    /// The sources and reasons of the hook page (§ Interrupt input).
    func testOnlyTheUsersInterruptIsInterrupted() throws {
        for reason in ["stop", "permission_denied", "other"] {
            XCTAssertEqual(try decode(DocumentedTurn.interrupt(source: "user", reason: reason)).kind, .interrupted, reason)
        }
        XCTAssertEqual(try decode(DocumentedTurn.interrupt(source: "user", reason: "rewind")).kind, .turnCut)
        for source in ["session", "system", "a word of a later version"] {
            XCTAssertEqual(try decode(DocumentedTurn.interrupt(source: source)).kind, .turnCut, source)
        }
        XCTAssertEqual(try decode(AgentFixture.claude("Interrupt")).kind, .interrupted, "no source is the user's")
    }
}
