import Foundation

/// What a Claude Code event says about the end of a turn (spec 2026-12-23 features 4.5 § F5). The
/// words are `TurnEndCopy`'s.
enum TurnEndRules {
    static let unknownError = "unknown"

    /// The background tasks that are agents: Claude Code goes on by itself when one ends. A shell or
    /// a monitor left running is a finished turn.
    static let agentTaskTypes: Set<String> = ["subagent", "workflow", "teammate", "cloud session"]

    /// The `status` of a task that has ended, as an agent's report writes it.
    static let endedTaskStatus = "completed"

    /// More than anyone runs, and little enough that a few of them add up to an integer.
    private static let mostTasks = 9_999

    static func reason(error: String?) -> TurnEndReason {
        error == "rate_limit" ? .limit : .error
    }

    static func failed(error: String?) -> AgentTurnEnd {
        let kind = reason(error: error)
        return AgentTurnEnd(reason: kind, error: kind == .error ? error ?? unknownError : nil)
    }

    /// `StopFailure`'s `error` as Claude Code writes it, else `unknownError`: it goes into
    /// `status.json`, so nothing but such a word passes.
    static func errorKind(_ raw: String?) -> String {
        guard let raw, (1...64).contains(raw.utf8.count),
              raw.utf8.allSatisfy({ (0x61...0x7A).contains($0) || (0x30...0x39).contains($0) || $0 == 0x5F })
        else { return unknownError }
        return raw
    }

    /// Whether an `Interrupt` is the user's own, by its `source` and `reason`. Claude Code writes
    /// `user` also when nobody said who asked, so a missing one is the user's too. A rewind takes the
    /// turn back: there is nothing left to have been interrupted.
    static func isUsersInterrupt(source: String?, reason: String?) -> Bool {
        (source ?? "user") == "user" && reason != "rewind"
    }

    /// Whether a session start ends what its row waits for. No new start waits for an old Enter, and
    /// agents die with their process: a start that says the process or the conversation is new ends
    /// a wait for them. `compact` comes in the middle of both, and a word not known here, or none,
    /// proves nothing. What stopped a turn stands until the next prompt.
    static func startEnds(_ reason: TurnEndReason, source: String?) -> Bool {
        switch reason {
        case .limitBack: return true
        case .background: return ["startup", "resume", "clear"].contains(source)
        case .limit, .error, .interrupted: return false
        }
    }

    /// Hooks are async: a tool event the helper stamped before the event that ended the turn can
    /// still arrive after it.
    static func isLate(eventAt: Date, endedAt: Date?) -> Bool {
        endedAt.map { eventAt < $0 } ?? false
    }

    /// The same for the other side of the turn: what ended it can arrive after the prompt of the next
    /// one, and then it ends nothing.
    static func isLate(_ event: AgentEvent, startedAt: Date?, endedAt: Date?) -> Bool {
        switch event.kind {
        case .toolStarted, .toolFinished: return isLate(eventAt: event.receivedAt, endedAt: endedAt)
        case .stop, .turnFailed, .interrupted, .turnCut: return startedAt.map { event.receivedAt < $0 } ?? false
        default: return false
        }
    }

    /// `Stop`'s `background_tasks` by type: Claude Code's list, or the counts the helper sends
    /// instead of it when the payload is too big (`HookMain.taskCounts`).
    static func taskCounts(_ value: Any?) -> [String: Int] {
        var counts: [String: Int] = [:]
        if let list = value as? [Any] {
            for task in list {
                guard let task = task as? [String: Any], let type = task["type"] as? String,
                      (task["status"] as? String) != endedTaskStatus
                else { continue }
                counts[type, default: 0] += 1
            }
        } else if let sums = value as? [String: Any] {
            for (type, sum) in sums { counts[type] = sum as? Int }
        }
        return counts.filter { $0.value > 0 }.mapValues { min($0, mostTasks) }
    }

    /// How long "finished" waits. Claude Code's list of background tasks can be empty while a
    /// finished one is queued, and the turn then goes on by itself. Codex sends no such list.
    static func finishedDelay(for source: AgentSource) -> TimeInterval {
        switch source {
        case .claude: 3
        case .codex: 0
        }
    }

    static func backgroundAgents(in tasks: [String: Int]) -> Int {
        agentTaskTypes.reduce(0) { $0 + min(max(tasks[$1] ?? 0, 0), mostTasks) }
    }

    /// "Finished" waits for a `Stop` without them.
    static func holdsFinished(tasks: [String: Int]) -> Bool {
        backgroundAgents(in: tasks) > 0
    }
}
