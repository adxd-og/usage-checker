import Foundation
@testable import Omelette

/// What Claude Code 2.1.357 sent around a turn: a headless run on 2026-12-23 whose hooks wrote
/// their stdin to files. Every field is as it came, the random ids included; the home folder is
/// scrubbed, and the long texts are cut where they show `…`.
enum CapturedTurn {
    static let cwd = "/Users/tester/scratch"

    // MARK: A plain turn

    static let sessionID = "f14e3b14-e2ac-40cd-b48d-858f91c6526d"

    static let start = #"{"session_id":"f14e3b14-e2ac-40cd-b48d-858f91c6526d","transcript_path":"/Users/tester/.claude/projects/-scratch/f14e3b14-e2ac-40cd-b48d-858f91c6526d.jsonl","cwd":"/Users/tester/scratch","hook_event_name":"SessionStart","source":"startup"}"#

    static let prompt = #"{"session_id":"f14e3b14-e2ac-40cd-b48d-858f91c6526d","transcript_path":"/Users/tester/.claude/projects/-scratch/f14e3b14-e2ac-40cd-b48d-858f91c6526d.jsonl","cwd":"/Users/tester/scratch","prompt_id":"2b3d03c4-3e8d-4cee-929a-11622455fe8e","permission_mode":"default","hook_event_name":"UserPromptSubmit","prompt":"Reply with the single word ok."}"#

    static let stop = plainStop(message: "ok", tasks: "[]")

    /// The plain turn's `Stop` with another last message or another list of background tasks (JSON).
    static func plainStop(message: String, tasks: String) -> String {
        #"{"session_id":"f14e3b14-e2ac-40cd-b48d-858f91c6526d","transcript_path":"/Users/tester/.claude/projects/-scratch/f14e3b14-e2ac-40cd-b48d-858f91c6526d.jsonl","cwd":"/Users/tester/scratch","prompt_id":"2b3d03c4-3e8d-4cee-929a-11622455fe8e","permission_mode":"default","effort":{"level":"medium"},"model":"claude-haiku-5-5","context_window":{"context_window_size":1000000},"hook_event_name":"Stop","stop_hook_active":false,"last_assistant_message":"\#(message)","background_tasks":\#(tasks),"session_crons":[]}"#
    }

    // MARK: A turn that ends while an agent runs, and the agent's report

    static let agentSessionID = "463672cb-f2a9-4ec6-88b5-ab10b96a60e2"

    /// The one entry of `background_tasks` while the agent runs.
    static let runningAgent = #"{"id":"a8289c0a82df96342","type":"subagent","status":"running","description":"Run sleep 40 in background","agent_type":"general-purpose"}"#

    static let agentStart = #"{"session_id":"463672cb-f2a9-4ec6-88b5-ab10b96a60e2","transcript_path":"/Users/tester/.claude/projects/-scratch/463672cb-f2a9-4ec6-88b5-ab10b96a60e2.jsonl","cwd":"/Users/tester/scratch","hook_event_name":"SessionStart","source":"startup"}"#

    static let agentPrompt = #"{"session_id":"463672cb-f2a9-4ec6-88b5-ab10b96a60e2","transcript_path":"/Users/tester/.claude/projects/-scratch/463672cb-f2a9-4ec6-88b5-ab10b96a60e2.jsonl","cwd":"/Users/tester/scratch","prompt_id":"0be65cf4-875c-4e68-be52-27850c4714ed","permission_mode":"default","hook_event_name":"UserPromptSubmit","prompt":"Start one background agent with the Agent tool, run_in_background true, whose whole task is: run the Bash command 'sleep 40' and then answer done. As soon as…"}"#

    static let agentStop = #"{"session_id":"463672cb-f2a9-4ec6-88b5-ab10b96a60e2","transcript_path":"/Users/tester/.claude/projects/-scratch/463672cb-f2a9-4ec6-88b5-ab10b96a60e2.jsonl","cwd":"/Users/tester/scratch","prompt_id":"0be65cf4-875c-4e68-be52-27850c4714ed","permission_mode":"default","effort":{"level":"medium"},"model":"claude-haiku-5-5","context_window":{"context_window_size":1000000},"hook_event_name":"Stop","stop_hook_active":false,"last_assistant_message":"started","background_tasks":[\#(runningAgent)],"session_crons":[]}"#

    /// The agent that stops is still in the list.
    static let agentSubagentStop = #"{"session_id":"463672cb-f2a9-4ec6-88b5-ab10b96a60e2","transcript_path":"/Users/tester/.claude/projects/-scratch/463672cb-f2a9-4ec6-88b5-ab10b96a60e2.jsonl","cwd":"/Users/tester/scratch","prompt_id":"0be65cf4-875c-4e68-be52-27850c4714ed","permission_mode":"default","agent_id":"a8289c0a82df96342","agent_type":"general-purpose","effort":{"level":"medium"},"model":"claude-haiku-5-5","context_window":{"context_window_size":1000000},"hook_event_name":"SubagentStop","stop_hook_active":false,"agent_transcript_path":"/Users/tester/.claude/projects/-scratch/agent-a8289c0a82df96342.jsonl","last_assistant_message":"done","background_tasks":[\#(runningAgent)],"session_crons":[]}"#

    /// What the agent answered comes back as a prompt.
    static let agentReport = #"{"session_id":"463672cb-f2a9-4ec6-88b5-ab10b96a60e2","transcript_path":"/Users/tester/.claude/projects/-scratch/463672cb-f2a9-4ec6-88b5-ab10b96a60e2.jsonl","cwd":"/Users/tester/scratch","prompt_id":"5780602e-fab5-425d-b07b-c9394be6a8ba","permission_mode":"default","hook_event_name":"UserPromptSubmit","prompt":"<task-notification>\n<task-id>a8289c0a82df96342</task-id>\n<status>completed</status>\n<summary>Agent \"Run sleep 40 in background\" finished</summary>…"}"#

    static let agentLastStop = #"{"session_id":"463672cb-f2a9-4ec6-88b5-ab10b96a60e2","transcript_path":"/Users/tester/.claude/projects/-scratch/463672cb-f2a9-4ec6-88b5-ab10b96a60e2.jsonl","cwd":"/Users/tester/scratch","prompt_id":"5780602e-fab5-425d-b07b-c9394be6a8ba","permission_mode":"default","effort":{"level":"medium"},"model":"claude-haiku-5-5","context_window":{"context_window_size":1000000},"hook_event_name":"Stop","stop_hook_active":false,"last_assistant_message":"The background agent finished, and it returned \"done,\" which matches the task: it ran `sleep 40` and then answered done.","background_tasks":[],"session_crons":[]}"#

    /// The six events of that session in the order they came.
    static let withAgent = [agentStart, agentPrompt, agentStop, agentSubagentStop, agentReport, agentLastStop]
}

/// The events that run did not bring. They are typed from the hook page of Claude Code's
/// documentation (§ StopFailure input, § Interrupt input, § Notification, § Stop input), not
/// captured, and stand in the captured session.
enum DocumentedTurn {
    /// `StopFailure`. The page's example is `rate_limit`, and the other two texts are that example's.
    static func failed(_ error: String) -> String {
        typed("StopFailure", #""error":"\#(error)","error_details":"429 Too Many Requests","last_assistant_message":"API Error: Rate limit reached""#)
    }

    /// `Interrupt`; `user` and `stop` are what the page shows for Esc.
    static func interrupt(source: String = "user", reason: String = "stop") -> String {
        typed("Interrupt", #""source":"\#(source)","reason":"\#(reason)","via":"terminal""#)
    }

    /// A `Notification` of one type: `idle_prompt` or one of the three `quota_auto_resume_*`.
    static func notice(_ type: String) -> String {
        typed("Notification", #""message":"Usage limit","notification_type":"\#(type)""#)
    }

    /// The page's example of a background task that is no agent.
    static let shellTask = #"{"id":"task-001","type":"shell","status":"running","description":"tail logs","command":"tail -f /var/log/syslog"}"#

    private static func typed(_ event: String, _ extra: String) -> String {
        AgentFixture.claude(event, sessionID: CapturedTurn.sessionID, cwd: CapturedTurn.cwd, extra: extra)
    }
}
