import Foundation

// omelette-hook — forwards one hook payload (stdin: Claude Code, or Codex with
// `--codex-hook`) or one Codex notify payload (`--codex '<json>'`) to Omelette over
// its Unix socket, and for a hook `PermissionRequest` waits for Omelette's decision.
//
// Contract with the agents that spawn us: exit 0 no matter what (only a Debug build under a
// test's socket exits 75, when its watchdog had to end it); never block past
// 800 ms unless Omelette is actually listening and this is a PermissionRequest
// (then ≤ 140 s, watchdog at 145 s); write to stdout only the one decision line
// Claude Code understands, and only for a reply that carries our own request id;
// never persist or log a payload. Foundation only — no AppKit, no Security.

enum HookMain {
    static let helperVersion = 2
    static let wireVersion = 2
    static let maxLineBytes = 64 * 1024
    static let connectTimeout: TimeInterval = 0.3
    /// The most OMELETTE_CONNECT_TIMEOUT can ask for.
    static let maxConnectTimeout: TimeInterval = 60
    static let totalBudgetMilliseconds = 800
    /// The most OMELETTE_HOOK_BUDGET_MS can ask for: ten minutes.
    static let maxBudgetMilliseconds = 600_000
    /// What a watchdog exits with in a Debug build whose socket override was honoured (tests):
    /// `EX_TEMPFAIL`, so a test can tell a helper its watchdog ended from one that left by
    /// itself. Everywhere else a watchdog exits 0.
    static let testWatchdogStatus: Int32 = 75
    /// Spec rule 5: helper ≤ 140 s < hook timeout 150 s; the app gives up at 120 s.
    static let decisionTimeout: TimeInterval = 140
    /// The PermissionRequest watchdog fires this long after the decision deadline.
    static let permissionWatchdogGraceMilliseconds = 5_000
    static let socketEnvironmentKey = "OMELETTE_AGENT_SOCKET"
    static let decisionTimeoutEnvironmentKey = "OMELETTE_DECISION_TIMEOUT"
    static let budgetEnvironmentKey = "OMELETTE_HOOK_BUDGET_MS"
    static let connectTimeoutEnvironmentKey = "OMELETTE_CONNECT_TIMEOUT"
    static let requestIDBytes = 16

    static func run() -> Never {
        // Watchdog first: whatever blocks below, the agent gets its process back on time.
        let plan = watchdogPlan()
        let watchdog = Watchdog.arm(milliseconds: plan.milliseconds, status: plan.status)
        let receivedAt = Date().timeIntervalSince1970

        guard let input = readPayload(CommandLine.arguments) else { exit(0) }
        // Omelette's own start of Claude Code, which renews a sign-in, is not an agent
        // session: it carries the mark, and Claude Code hands its environment to its hooks.
        // Checked after the payload is read, so Claude Code never writes into a closed pipe.
        if ClaudeRenewalMarker.isRenewal(environment: ProcessInfo.processInfo.environment) { exit(0) }
        let host = HostProcess.describe()
        // The three cmux keys are omitted rather than sent as null: a terminal that is
        // not cmux has no such address, and an absent key says that plainly.
        var hostObject: [String: Any] = [
            "pid": host.pid.map { Int($0) } ?? NSNull(),
            "bundle_id": host.bundleID ?? NSNull(),
            "tty": host.tty ?? NSNull(),
        ]
        if let workspace = host.cmuxWorkspace { hostObject["cmux_workspace"] = workspace }
        if let surface = host.cmuxSurface { hostObject["cmux_surface"] = surface }
        if let socket = host.cmuxSocket { hostObject["cmux_socket"] = socket }
        // Same rule as the cmux keys above: a terminal that is not inside tmux has no
        // such address, and an absent key says that plainly. Three optional keys are
        // additive, so the wire version stays 2.
        if let tmux = host.tmux {
            hostObject["tmux_socket"] = tmux.socketPath
            hostObject["tmux_pane"] = tmux.pane
        }
        if let binary = host.tmuxBinary { hostObject["tmux_bin"] = binary }
        var envelope: [String: Any] = [
            "v": wireVersion,
            "source": input.source,
            "helper_version": helperVersion,
            "received_at": receivedAt,
            "host": hostObject,
            "payload": input.payload,
        ]
        if let transport = input.transport { envelope["transport"] = transport }

        // Only a hook `PermissionRequest` gets an id and waits for a decision —
        // Claude's, or Codex's, but never the one-shot `notify` payload. No id (the
        // random source failed) degrades to phase-2 behaviour: sent, not held.
        let isPermissionRequest = (input.source == "claude" || input.transport == "hook")
            && (input.payload["hook_event_name"] as? String) == "PermissionRequest"
        let requestID = isPermissionRequest ? makeRequestID() : nil
        if let requestID { envelope["request_id"] = requestID }

        guard var line = encodeLine(envelope) else { exit(0) }
        if line.count > maxLineBytes {
            envelope["payload"] = shrinkingPayload(input.payload)
            guard let smaller = encodeLine(envelope), smaller.count <= maxLineBytes else { exit(0) }
            line = smaller
        }

        let environment = ProcessInfo.processInfo.environment
        let socket = socketPath(environment: environment)
        let sendTimeout = connectTimeout(environment: environment, overrideAllowed: socket.overridden)
        guard let fd = SocketClient.send(line, to: socket.path, connectTimeout: sendTimeout) else { exit(0) }
        guard let requestID else {
            close(fd)
            exit(0)
        }

        // Omelette is listening and has our request: swap the 800 ms watchdog for the
        // long one, then wait. Cancelling an unfired DispatchWorkItem is what makes
        // the swap safe; if it fired already we are gone anyway.
        let timeout = decisionTimeout(environment: environment, overrideAllowed: socket.overridden)
        watchdog.cancel()
        Watchdog.arm(
            milliseconds: Int(timeout * 1000) + permissionWatchdogGraceMilliseconds, status: plan.status
        )
        let decision = SocketClient.awaitDecision(fd: fd, requestID: requestID, timeout: timeout)
        close(fd)
        if let decision {
            FileHandle.standardOutput.write(Data(decisionOutput(decision).utf8))
        }
        exit(0)
    }

    /// The one line Claude Code reads. `decision` is "allow" or "deny" — nothing else
    /// reaches this function (see `SocketClient.awaitDecision`).
    static func decisionOutput(_ decision: String) -> String {
        #"{"hookSpecificOutput":{"hookEventName":"PermissionRequest","decision":{"behavior":"\#(decision)"}}}"# + "\n"
    }

    /// 128 random bits as 32 lowercase hex characters, from the kernel's pool.
    /// nil if /dev/urandom cannot be read — the caller then sends without an id.
    static func makeRequestID() -> String? {
        guard let urandom = FileHandle(forReadingAtPath: "/dev/urandom"),
              let bytes = try? urandom.read(upToCount: requestIDBytes),
              bytes.count == requestIDBytes else { return nil }
        return bytes.map { String(format: "%02x", $0) }.joined()
    }

    /// `--codex-hook` (a Codex hook payload on stdin), `--codex '<json>'` (the Codex
    /// `notify` argv line), or the Claude hook JSON on stdin. nil unless the payload
    /// is a JSON object — nothing else is worth a connection.
    ///
    /// `transport` rides on the envelope because a Codex hook payload is shaped like
    /// Claude's and nothing like the `notify` one, and the app has to tell them
    /// apart. Claude sends none, so an older app reads its events exactly as before.
    static func readPayload(_ arguments: [String]) -> (source: String, transport: String?, payload: [String: Any])? {
        if arguments.count >= 2, arguments[1] == "--codex-hook" {
            guard let object = parseObject(FileHandle.standardInput.readDataToEndOfFile()) else { return nil }
            return ("codex", "hook", object)
        }
        if arguments.count >= 2, arguments[1] == "--codex" {
            guard arguments.count >= 3, let object = parseObject(Data(arguments[2].utf8)) else { return nil }
            return ("codex", "notify", object)
        }
        guard let object = parseObject(FileHandle.standardInput.readDataToEndOfFile()) else { return nil }
        return ("claude", nil, object)
    }

    static func parseObject(_ data: Data) -> [String: Any]? {
        guard !data.isEmpty, let any = try? JSONSerialization.jsonObject(with: data) else { return nil }
        return any as? [String: Any]
    }

    /// Compact JSON + "\n". JSONSerialization escapes newlines inside strings, so one
    /// message is always exactly one line.
    static func encodeLine(_ object: [String: Any]) -> Data? {
        guard JSONSerialization.isValidJSONObject(object),
              var data = try? JSONSerialization.data(withJSONObject: object, options: [.withoutEscapingSlashes])
        else { return nil }
        data.append(0x0A)
        return data
    }

    /// The payload keys the app reads — keep in step with `AgentEventDecoder`
    /// (Claude and Codex hook: `claudeEvent` / `codexEvent`; Codex notify:
    /// `codexNotifyEvent`). An oversized payload keeps only these, so a long
    /// `last_assistant_message`, `tool_response` or `prompt` no longer loses the event.
    static let keptPayloadKeys: Set<String> = [
        "hook_event_name", "session_id", "tool_name", "tool_input",
        "notification_type", "agent_id", "cwd", "source", "session_title",
        "type", "thread-id", "error", "reason", "background_tasks",
    ]

    /// The longest `session_title` a shrunk payload keeps, in UTF-8 bytes. The app shows 80
    /// characters of one; a longer one is dropped, so that the event still fits on the line.
    static let maxSessionTitleBytes = 2_048

    /// The longest `error` or `reason` a shrunk payload keeps, in UTF-8 bytes: Claude Code's are one
    /// word.
    static let maxWordBytes = 64
    /// How many types of background task a shrunk payload counts, and how long a type's name may be.
    static let maxTaskTypes = 16
    static let maxTaskTypeBytes = 64
    /// The `status` of a task that has ended, as the app's `TurnEndRules.endedTaskStatus`.
    static let endedTaskStatus = "completed"

    /// `background_tasks` as a count per type: a task carries its description and its whole command,
    /// and the app asks only how many agents still run.
    static func taskCounts(_ value: Any?) -> [String: Int] {
        var counts: [String: Int] = [:]
        for task in value as? [Any] ?? [] {
            guard let task = task as? [String: Any], let type = task["type"] as? String, !type.isEmpty,
                  type.utf8.count <= maxTaskTypeBytes, (task["status"] as? String) != endedTaskStatus,
                  counts[type] != nil || counts.count < maxTaskTypes
            else { continue }
            counts[type, default: 0] += 1
        }
        return counts
    }

    /// Only past `maxLineBytes`: the read keys, with `tool_input` shrunk when there
    /// is one. A payload without `tool_input` does not gain one — a shrunk Stop must
    /// not show a tool summary or the truncation notice.
    static func shrinkingPayload(_ payload: [String: Any]) -> [String: Any] {
        var kept = payload.filter { keptPayloadKeys.contains($0.key) }
        if (kept["session_title"] as? String).map({ $0.utf8.count <= maxSessionTitleBytes }) != true {
            kept["session_title"] = nil
        }
        for key in ["error", "reason"] where (kept[key] as? String).map({ $0.utf8.count <= maxWordBytes }) != true {
            kept[key] = nil
        }
        let tasks = taskCounts(kept["background_tasks"])
        kept["background_tasks"] = tasks.isEmpty ? nil : tasks
        return kept["tool_input"] == nil ? kept : shrinkingToolInput(kept)
    }

    /// A Write's `tool_input` carries the whole file, an ExitPlanMode the whole
    /// plan. Keep only the keys the app summarises, each capped, so the event still
    /// says what the tool is doing instead of arriving as "something truncated".
    /// Worst case this is ~15 KB, well inside `maxLineBytes`.
    static let keptStringKeys: [(key: String, limit: Int)] = [
        ("command", 4096),
        ("description", 512),
        ("file_path", 1024),
        ("notebook_path", 1024),
        ("pattern", 1024),
        ("url", 2048),
        ("plan", 1024),
    ]
    static let maxKeptQuestions = 4
    static let maxKeptOptions = 6
    /// The two Bash inputs that change how the command runs. The app names them beside Allow, so a
    /// command too long for the wire must not lose them.
    static let keptFlagKeys = ["dangerouslyDisableSandbox", "run_in_background"]

    static func shrinkingToolInput(_ payload: [String: Any]) -> [String: Any] {
        var shrunk = payload
        var kept: [String: Any] = ["_omelette_truncated": true]
        if let input = payload["tool_input"] as? [String: Any] {
            for entry in keptStringKeys {
                if let value = input[entry.key] as? String { kept[entry.key] = String(value.prefix(entry.limit)) }
            }
            for key in keptFlagKeys {
                if let flag = input[key] as? Bool {
                    kept[key] = flag
                } else if let text = input[key] as? String {
                    kept[key] = String(text.prefix(8))
                }
            }
            if let questions = input["questions"] as? [[String: Any]] {
                kept["questions"] = questions.prefix(maxKeptQuestions).map(shrinkingQuestion)
            }
        }
        shrunk["tool_input"] = kept
        return shrunk
    }

    /// One `AskUserQuestion` entry: the question, its header, whether it takes more
    /// than one answer, and the option labels — the descriptions are what make these
    /// payloads big and they are never shown.
    static func shrinkingQuestion(_ question: [String: Any]) -> [String: Any] {
        var kept: [String: Any] = [:]
        if let text = question["question"] as? String { kept["question"] = String(text.prefix(512)) }
        if let header = question["header"] as? String { kept["header"] = String(header.prefix(64)) }
        if let multiSelect = question["multiSelect"] as? Bool { kept["multiSelect"] = multiSelect }
        if let options = question["options"] as? [[String: Any]] {
            kept["options"] = options.prefix(maxKeptOptions).compactMap { option -> [String: Any]? in
                guard let label = option["label"] as? String else { return nil }
                return ["label": String(label.prefix(80))]
            }
        }
        return kept
    }

    /// The socket to talk to, and whether the environment override was honoured.
    static func socketPath(environment: [String: String]) -> (path: String, overridden: Bool) {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let production = home.appendingPathComponent("Library/Application Support/UsageTracker/agent.sock").path
        #if DEBUG
        // The override exists for the test suite, and only in Debug builds. In a
        // shipped helper anything that can set an environment variable on the
        // agent's process (a repo's settings `env`, direnv, a devcontainer) could
        // otherwise point every PermissionRequest — request id included — at a
        // same-user listener that echoes "allow": the helper cannot authenticate the
        // server, so the only safe release-build socket is the production one. The
        // Debug allowlist (per-user temp dir, Omelette's App Support dir) keeps the
        // E2E tests off the production socket.
        guard let override = environment[socketEnvironmentKey], !override.isEmpty else {
            return (production, false)
        }
        let candidate = URL(fileURLWithPath: override).standardizedFileURL.path
        let allowedRoots = [
            NSTemporaryDirectory(),
            "/private" + NSTemporaryDirectory(),
            home.appendingPathComponent("Library/Application Support/UsageTracker").path + "/",
        ]
        return allowedRoots.contains(where: { candidate.hasPrefix($0) }) ? (override, true) : (production, false)
        #else
        return (production, false)
        #endif
    }

    /// How long the first watchdog waits, and what both watchdogs exit with. A Release build
    /// reads nothing to decide it, neither a variable nor the home folder, so nothing can block
    /// ahead of the watchdog: always 800 ms and 0. A Debug build whose socket override was
    /// honoured (tests) takes the budget from OMELETTE_HOOK_BUDGET_MS and exits 75.
    static func watchdogPlan() -> (milliseconds: Int, status: Int32) {
        #if DEBUG
        let environment = ProcessInfo.processInfo.environment
        let overridden = socketPath(environment: environment).overridden
        let budget = totalBudgetMilliseconds(environment: environment, overrideAllowed: overridden)
        return (budget, overridden ? testWatchdogStatus : 0)
        #else
        return (totalBudgetMilliseconds, 0)
        #endif
    }

    /// 800 ms, or OMELETTE_HOOK_BUDGET_MS when — and only when — the socket override was honoured
    /// (tests). A test that gives the helper a minute can read from its status, not from a clock,
    /// that it left by itself.
    static func totalBudgetMilliseconds(environment: [String: String], overrideAllowed: Bool) -> Int {
        #if DEBUG
        guard overrideAllowed, let raw = environment[budgetEnvironmentKey],
              let value = Int(raw), value > 0 else { return totalBudgetMilliseconds }
        return min(value, maxBudgetMilliseconds)
        #else
        return totalBudgetMilliseconds
        #endif
    }

    /// 0.3 s for the connection and the write, or OMELETTE_CONNECT_TIMEOUT when — and only when —
    /// the socket override was honoured (tests). Capped at a minute: `SocketClient` turns what is
    /// left of the deadline into an `Int32` of milliseconds, which traps on an infinite one.
    static func connectTimeout(environment: [String: String], overrideAllowed: Bool) -> TimeInterval {
        #if DEBUG
        guard overrideAllowed, let raw = environment[connectTimeoutEnvironmentKey],
              let value = TimeInterval(raw), value > 0 else { return connectTimeout }
        return min(value, maxConnectTimeout)
        #else
        return connectTimeout
        #endif
    }

    /// 140 s, or a shorter value from OMELETTE_DECISION_TIMEOUT when — and only when —
    /// the socket override was honoured (tests). Shorter can only mean "no decision",
    /// so this is not a lever anyone can pull to make us print more.
    static func decisionTimeout(environment: [String: String], overrideAllowed: Bool) -> TimeInterval {
        #if DEBUG
        guard overrideAllowed, let raw = environment[decisionTimeoutEnvironmentKey],
              let value = TimeInterval(raw), value > 0 else { return decisionTimeout }
        return min(value, decisionTimeout)
        #else
        return decisionTimeout
        #endif
    }
}

/// `_exit`, not `exit`: the main thread may be blocked inside Foundation holding a
/// lock, and atexit handlers would wait on it forever.
enum Watchdog {
    @discardableResult
    static func arm(milliseconds: Int, status: Int32) -> DispatchWorkItem {
        let item = DispatchWorkItem { _exit(status) }
        DispatchQueue.global().asyncAfter(deadline: .now() + .milliseconds(milliseconds), execute: item)
        return item
    }
}

HookMain.run()
