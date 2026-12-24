import Foundation

/// `brioche mcp` — a Model Context Protocol server on stdio, as a pure function.
///
/// One line of newline-delimited JSON-RPC 2.0 in, one line out (or nothing, for a
/// notification). No state at all: the snapshot is handed in per call, so the runtime
/// re-reads `status.json` for every request and an agent can never be told what the
/// numbers were a minute ago.
///
/// Only what a client actually needs to launch us: `initialize`,
/// `notifications/initialized`, `tools/list`, `tools/call` and `ping`. The 2026-07-28
/// revision replaced the handshake with `server/discover` and a per-request `_meta`
/// version; every client that launches this binary today still opens with
/// `initialize`, so that is what this answers, and a client that speaks only the newer
/// shape gets a version it can decide about rather than a silent failure.
enum MCPServer {
    static let serverName = "brioche"

    /// What we answer with when the client asks for something we do not know.
    static let defaultProtocolVersion = "2025-06-18"

    /// The handshake-based revisions. The spec is explicit: a version we support comes
    /// back unchanged, anything else comes back as one of ours.
    static let supportedProtocolVersions = ["2024-11-05", "2025-03-26", "2025-06-18", "2025-11-25"]

    static let instructions = "Brioche answers from the snapshot the menu-bar app last wrote (updatedAt in every answer), not from a live fetch. After the app quits, the tools keep answering from its last snapshot and say so once it is more than ten minutes old; every tool returns an error result when there is no snapshot to read. get_usage: rate-limit windows and cost per provider, worth a call before long or expensive work. get_agents: whether another session is waiting for the user. get_sessions: recent chats with token and cost totals."

    /// Neither tool takes an argument. `additionalProperties: false` is what stops a
    /// model from inventing one and then explaining the resulting error to the user.
    /// Computed, not stored: a `[String: Any]` is not Sendable, and a stored static of
    /// it is a mutable global two callers could reach at once.
    static var emptyInputSchema: [String: Any] {
        [
            "type": "object",
            "properties": [String: Any](),
            "additionalProperties": false,
        ]
    }

    /// `get_sessions`' two optional arguments. Both are constrained in the schema and
    /// clamped again in `MCPSummary.sessionLimit`: a schema is documentation to a model,
    /// not a guarantee to a server.
    static var sessionsInputSchema: [String: Any] {
        [
            "type": "object",
            "properties": [
                "provider": [
                    "type": "string",
                    "enum": ["claude", "codex", "mistral"],
                    "description": "Only this provider's chats: claude, codex or mistral. Omit for all of them.",
                ],
                "limit": [
                    "type": "integer",
                    "minimum": 1,
                    "maximum": 15,
                    "description": "How many chats to list. Default 10, maximum 15.",
                ],
            ],
            "additionalProperties": false,
        ]
    }

    static var toolDefinitions: [[String: Any]] {
        [
            [
                "name": "get_usage",
                "title": "AI usage right now",
                "description": "Every provider Brioche tracks (Claude, Codex, Antigravity, Grok, Mistral, and Anthropic Enterprise when an Admin API key is set): each rate-limit window's percent used and when it resets, today's and this week's cost, and whether those dollars are an API-list-price equivalent of local CLI usage rather than the subscription bill. Read from the app's last snapshot; updatedAt says how old it is, and a provider that is closed or signed out keeps its last-known numbers, marked retained, with its state. Returns an error result when there is no snapshot to read. Use it before starting long or expensive work; it does not start a refresh.",
                "inputSchema": emptyInputSchema,
            ],
            [
                "name": "get_agents",
                "title": "Agent sessions right now",
                "description": "The live Claude Code and Codex sessions Brioche can see: how many need a decision from the user, how many are working, and per session its project (the folder's name, or the one the user gave it in Brioche), its own name where it has one (title), state (needs you, working, done, idle), what ended its last turn when that was not an ordinary finish (reason: limit, limitBack, error, interrupted, or background while agents it started still run; error then names the kind of error) and current activity. Sessions come through the Brioche hooks; a session without them is read from its CLI's log while it has been active in the last 30 minutes, approximately, and never shows as needing the user. Read from the app's last snapshot (updatedAt); returns an error result when there is no snapshot to read. Use it to learn whether another session is blocked on the user before starting work that needs them. A session that runs in a terminal may also carry memoryBytes (the physical memory footprint of its processes, in bytes) and, from Brioche's second reading on, cpuPercent (their CPU to one decimal, where 100 is one core, as Activity Monitor counts it). A missing key means not measured, never zero: a session in an IDE panel or a desktop app, an older session that shares its terminal with a newer one, a session whose terminal a newer tab took over, and a session not read yet carry neither.",
                "inputSchema": emptyInputSchema,
            ],
            [
                "name": "get_sessions",
                "title": "Recent chats",
                "description": "The recent Claude Code, Codex and Mistral vibe chats Brioche can see, newest first: what each one is called, the project it ran in (the folder's name, or the one the user gave it in Brioche), when it was last active, its turns, tokens and cost (where apiEquivalent is true, an API-list-price equivalent rather than the subscription bill), and how many sub-agents it launched. A chat that ran in the current session or weekly limit window also carries sessionShare or weekShare: how many percentage points of that window it used, to one decimal, estimated from the half hours in which the window's percent rose while it ran. On a pay-as-you-go account with a weekly budget, or an account with a monthly spend limit, a chat carries budgetShare instead: its cost as a percent of that budget or limit, to one decimal. A share that does not apply is left out. provider narrows to one CLI; limit caps the list at 15. Read from the app's last snapshot; returns an error result when there is no snapshot to read. It does not return transcripts or per-turn detail.",
                "inputSchema": sessionsInputSchema,
            ],
        ]
    }

    /// nil means "write nothing" — a notification, or a blank line.
    static func handle(_ requestLine: String, snapshot: StatusSnapshot?, now: Date) -> String? {
        let trimmed = requestLine.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        guard let any = try? JSONSerialization.jsonObject(with: Data(trimmed.utf8)) else {
            return error(id: NSNull(), code: -32700, message: "Parse error")
        }
        guard let object = any as? [String: Any] else {
            return error(id: NSNull(), code: -32600, message: "Invalid Request: expected a JSON object")
        }

        // A request with no id is a notification: it gets no answer whatever it asks
        // for, which is what makes `notifications/initialized` a no-op and not a case.
        guard let id = object["id"] else { return nil }
        guard let method = object["method"] as? String else {
            return error(id: id, code: -32600, message: "Invalid Request: no method")
        }

        switch method {
        case "initialize":
            return result(id: id, initializeResult(object["params"] as? [String: Any]))
        case "ping":
            return result(id: id, [String: Any]())
        case "tools/list":
            // Two tools never paginate, so a cursor is accepted and ignored rather
            // than refused, and no `nextCursor` is offered.
            return result(id: id, ["tools": toolDefinitions])
        case "tools/call":
            return toolCall(id: id, params: object["params"] as? [String: Any], snapshot: snapshot, now: now)
        default:
            return error(id: id, code: -32601, message: "Method not found: \(TerminalString.echo(method))")
        }
    }

    static func initializeResult(_ params: [String: Any]?) -> [String: Any] {
        let asked = params?["protocolVersion"] as? String ?? ""
        let version = supportedProtocolVersions.contains(asked) ? asked : defaultProtocolVersion
        return [
            "protocolVersion": version,
            "capabilities": ["tools": [String: Any]()],
            "serverInfo": ["name": serverName, "version": CLIText.version],
            "instructions": instructions,
        ]
    }

    // MARK: - Encoding

    /// `id` goes back exactly as it arrived — JSON-RPC ids are numbers *or* strings,
    /// and a client matches the response to its request by comparing them.
    static func result(id: Any, _ value: Any) -> String {
        encode(["jsonrpc": "2.0", "id": id, "result": value])
    }

    static func error(id: Any, code: Int, message: String) -> String {
        encode(["jsonrpc": "2.0", "id": id, "error": ["code": code, "message": message]])
    }

    /// `.sortedKeys` so a response is a string a test can compare, not a dictionary a
    /// test has to walk. The fallback is a well-formed internal error rather than an
    /// empty line: a client waiting on one response must always get one.
    static func encode(_ object: [String: Any]) -> String {
        guard JSONSerialization.isValidJSONObject(object),
              let data = try? JSONSerialization.data(
                  withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes]
              ),
              let text = String(data: data, encoding: .utf8)
        else {
            return #"{"error":{"code":-32603,"message":"Internal error"},"id":null,"jsonrpc":"2.0"}"#
        }
        return text
    }

    // MARK: - Tools

    static func toolCall(
        id: Any, params: [String: Any]?, snapshot: StatusSnapshot?, now: Date
    ) -> String {
        guard let name = params?["name"] as? String else {
            return error(id: id, code: -32602, message: "tools/call needs a tool name")
        }
        switch name {
        case "get_usage":
            guard let snapshot else { return result(id: id, notRunningResult) }
            return result(id: id, toolResult(
                text: MCPSummary.usage(snapshot: snapshot, now: now),
                data: usageData(snapshot)
            ))
        case "get_agents":
            guard let snapshot else { return result(id: id, notRunningResult) }
            return result(id: id, toolResult(
                text: MCPSummary.agents(snapshot: snapshot, now: now),
                data: agentsData(snapshot)
            ))
        case "get_sessions":
            guard let snapshot else { return result(id: id, notRunningResult) }
            let arguments = params?["arguments"] as? [String: Any]
            // Matched against the snapshot's ids, which are cleaned where the file is
            // read, and echoed when it names no chat: cleaned like them.
            let provider = (arguments?["provider"] as? String).map(TerminalString.clean)
            let limit = MCPSummary.sessionLimit(arguments?["limit"])
            return result(id: id, toolResult(
                text: MCPSummary.sessions(
                    snapshot: snapshot, provider: provider, limit: limit, now: now
                ),
                data: sessionsData(snapshot, provider: provider, limit: limit)
            ))
        default:
            return error(id: id, code: -32602, message: "Unknown tool: \(TerminalString.echo(name))")
        }
    }

    /// A result, not a protocol error: "Brioche is closed" is an answer, and a
    /// -32603 would have the client decide the server is broken and stop asking.
    static var notRunningResult: [String: Any] {
        [
            "content": [["type": "text", "text": CLIText.notRunning + "."]],
            "isError": true,
        ]
    }

    /// Both blocks the spec asks of a tool with structured content: the paragraph a
    /// model acts on, and the same data serialised for a client that reads only text.
    /// No `outputSchema` is declared — a schema obliges the server to conform to it
    /// exactly, and `status.json` grows keys between releases.
    static func toolResult(text: String, data: [String: Any]) -> [String: Any] {
        let serialised = (try? JSONSerialization.data(
            withJSONObject: data, options: [.sortedKeys, .withoutEscapingSlashes]
        )).flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
        return [
            "content": [
                ["type": "text", "text": text],
                ["type": "text", "text": serialised],
            ],
            "structuredContent": data,
            "isError": false,
        ]
    }

    /// The snapshot as JSON, minus the agents. Re-encoded through the same `Codable`
    /// the file uses rather than hand-mapped, so a key added to `StatusSnapshot`
    /// reaches the tool without a second edit.
    static func usageData(_ snapshot: StatusSnapshot) -> [String: Any] {
        var object = jsonObject(snapshot)
        object.removeValue(forKey: "agents")
        return object
    }

    static func agentsData(_ snapshot: StatusSnapshot) -> [String: Any] {
        let object = jsonObject(snapshot)
        return [
            "updatedAt": object["updatedAt"] ?? NSNull(),
            "agents": object["agents"] ?? [String: Any](),
        ]
    }

    /// The same chats the paragraph names, and nothing else: windows, dollars and plan
    /// are `get_usage`'s answer, and repeating them here would have a model quote the
    /// wrong tool's numbers. The one exception is `apiEquivalent`, copied when the file
    /// has it: a chat's cost cannot be read correctly without it. A provider left with
    /// no chats after the cut is dropped rather than shown empty.
    static func sessionsData(
        _ snapshot: StatusSnapshot, provider: String?, limit: Int
    ) -> [String: Any] {
        let object = jsonObject(snapshot)
        let kept = Set(MCPSummary.sessionRows(snapshot, provider: provider, limit: limit)
            .map { "\($0.service.id)\u{0}\($0.session.id)" })
        let services = ((object["services"] as? [[String: Any]]) ?? []).compactMap { service -> [String: Any]? in
            let serviceID = (service["id"] as? String) ?? ""
            let sessions = ((service["sessions"] as? [[String: Any]]) ?? []).filter {
                kept.contains("\(serviceID)\u{0}\(($0["id"] as? String) ?? "")")
            }
            guard !sessions.isEmpty else { return nil }
            var entry: [String: Any] = ["id": serviceID, "name": service["name"] ?? serviceID, "sessions": sessions]
            if let apiEquivalent = service["apiEquivalent"] { entry["apiEquivalent"] = apiEquivalent }
            return entry
        }
        return [
            "updatedAt": object["updatedAt"] ?? NSNull(),
            "services": services,
        ]
    }

    private static func jsonObject(_ snapshot: StatusSnapshot) -> [String: Any] {
        guard let data = try? StatusFile.encoder.encode(snapshot),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return [:] }
        return object
    }
}
