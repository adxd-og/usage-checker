import XCTest
@testable import Omelette

/// Spawns the built `omelette`. The test host is `$(BUILT_PRODUCTS_DIR)/Omelette.app`,
/// so `AgentPaths.bundledCLIURL` is the binary the Embed Dependencies phase just copied
/// and signed — the same trick `OmeletteHookEndToEndTests` uses for the hook helper.
///
/// Every run points `OMELETTE_STATUS_FILE` at a temp file: the tool must never read the
/// developer's own status.json, and a test must never depend on whether Omelette
/// happens to be running.
final class OmeletteCLIEndToEndTests: XCTestCase {
    private var directory: URL!
    private var statusURL: URL!
    private var dropURL: URL!

    /// 2026-09-06 11:20:00 UTC.
    let now = Date(timeIntervalSince1970: 1_788_693_600)

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("OmeletteCLITests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        statusURL = directory.appendingPathComponent("status.json")
        dropURL = directory.appendingPathComponent("statusline", isDirectory: true)
        XCTAssertTrue(
            FileManager.default.isExecutableFile(atPath: AgentPaths.bundledCLIURL.path),
            "omelette missing at \(AgentPaths.bundledCLIURL.path) — check the OmeletteCLI target and the embed dependency in project.yml"
        )
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    struct Run {
        let status: Int32
        let stdout: String
        let stderr: String
        let elapsed: TimeInterval
    }

    /// Writes `snapshot` to the temp status file, or removes it when nil.
    func publish(_ snapshot: StatusSnapshot?) throws {
        guard let snapshot else {
            try? FileManager.default.removeItem(at: statusURL)
            return
        }
        var data = try StatusFile.encoder.encode(snapshot)
        data.append(0x0A)
        try data.write(to: statusURL, options: [.atomic])
    }

    @discardableResult
    func runCLI(
        _ arguments: [String], stdin input: String? = nil, environment extra: [String: String] = [:]
    ) throws -> Run {
        let process = Process()
        process.executableURL = AgentPaths.bundledCLIURL
        process.arguments = arguments
        var environment = ProcessInfo.processInfo.environment
        environment[StatusFile.environmentKey] = statusURL.path
        // Whatever a payload carries, no run ever writes the developer's own drop.
        environment[StatusLineDrop.environmentKey] = dropURL.path
        environment.merge(extra) { _, given in given }
        process.environment = environment
        let stdout = Pipe()
        let stderr = Pipe()
        let stdin = Pipe()
        process.standardOutput = stdout
        process.standardError = stderr
        process.standardInput = stdin
        let started = Date()
        try process.run()
        // A tool that left its stdin unread is a test that fails here with EPIPE, not a
        // SIGPIPE that ends the test host.
        _ = fcntl(stdin.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
        if let input { try stdin.fileHandleForWriting.write(contentsOf: Data(input.utf8)) }
        try stdin.fileHandleForWriting.close()
        // Both pipes are drained before waiting: the tool writes far less than a pipe
        // buffer, but a `waitUntilExit` before a read is the classic way to deadlock.
        let outData = stdout.fileHandleForReading.readDataToEndOfFile()
        let errData = stderr.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return Run(
            status: process.terminationStatus,
            stdout: String(decoding: outData, as: UTF8.self),
            stderr: String(decoding: errData, as: UTF8.self),
            elapsed: Date().timeIntervalSince(started)
        )
    }

    /// A snapshot with one healthy provider and one waiting agent. Tasks 6, 7 and 12
    /// all print from this.
    func sample(updatedAt: Date? = nil) -> StatusSnapshot {
        StatusSnapshot(
            version: StatusSnapshot.currentVersion,
            updatedAt: updatedAt ?? Date(),
            services: [
                StatusSnapshot.Service(
                    id: "claude", name: "Claude", state: "ok", retained: false, retainedAt: nil,
                    plan: "Max 5x",
                    windows: [
                        StatusSnapshot.Window(
                            id: "five_hour", label: "Session", percent: 42,
                            resetsAt: (updatedAt ?? Date()).addingTimeInterval(70 * 60), kind: "session"
                        ),
                    ],
                    todayCost: 4.2, weekCost: 31.7, todayTokens: 1_234_567, apiEquivalent: true
                ),
            ],
            agents: StatusSnapshot.Agents(
                needsYou: 1, working: 2,
                sessions: [
                    StatusSnapshot.Session(
                        id: "claude:abc", project: "Usage tracker", state: "needsYou",
                        activity: "Remove build artifacts"
                    ),
                ]
            )
        )
    }

    // MARK: - The executable exists and answers

    func testVersionPrintsTheVersionAndExitsCleanly() throws {
        let run = try runCLI(["--version"])

        XCTAssertEqual(run.status, 0)
        XCTAssertEqual(run.stdout, "brioche \(CLIText.version)\n")
        XCTAssertTrue(run.stderr.isEmpty)
        XCTAssertLessThan(run.elapsed, 5, "process spawn included; the work itself is a string")
    }

    func testHelpNamesEveryCommand() throws {
        let run = try runCLI(["--help"])

        XCTAssertEqual(run.status, 0)
        XCTAssertTrue(run.stdout.contains("brioche status"))
        XCTAssertTrue(run.stdout.contains("brioche statusline"))
        XCTAssertTrue(run.stdout.contains("brioche mcp"))
    }

    func testHelpSaysTheOldNameStillWorks() throws {
        let run = try runCLI(["--help"])

        XCTAssertTrue(run.stdout.contains("`omelette` is the same tool under its old name"), run.stdout)
    }

    func testABadCommandExits64WithTheReasonOnStderr() throws {
        let run = try runCLI(["stats"])

        XCTAssertEqual(run.status, CLIText.usageExitCode)
        XCTAssertTrue(run.stdout.isEmpty, "a usage error is not output")
        XCTAssertTrue(run.stderr.contains("Unknown command: stats"), run.stderr)
        XCTAssertTrue(run.stderr.contains("brioche status"), "the usage text follows the reason")
    }

    // MARK: - status

    func testStatusPrintsTheProvidersAndTheAgentsLine() throws {
        try publish(sample())

        let run = try runCLI(["status"])

        XCTAssertEqual(run.status, 0)
        XCTAssertTrue(run.stdout.hasPrefix("Claude  Session 42%"), run.stdout)
        XCTAssertTrue(run.stdout.contains("$4.20 today"), run.stdout)
        XCTAssertTrue(run.stdout.contains("$31.70 this week"), run.stdout)
        XCTAssertTrue(run.stdout.hasSuffix("Agents: 1 needs you, 2 working\n"), run.stdout)
        XCTAssertTrue(run.stderr.isEmpty)
        XCTAssertLessThan(run.elapsed, 5)
    }

    func testStatusJSONPrintsTheFileVerbatim() throws {
        try publish(sample())
        let onDisk = try XCTUnwrap(StatusFile.read(from: statusURL))

        let run = try runCLI(["status", "--json"])

        XCTAssertEqual(run.status, 0)
        XCTAssertEqual(run.stdout, String(decoding: onDisk, as: UTF8.self))
    }

    func testStatusExits2WithNoFile() throws {
        try publish(nil)

        let run = try runCLI(["status"])

        XCTAssertEqual(run.status, 2)
        XCTAssertTrue(run.stdout.isEmpty)
        XCTAssertEqual(run.stderr, CLIText.notRunning + "\n")
    }

    func testStatusExits2OnASnapshotOlderThanTenMinutes() throws {
        try publish(sample(updatedAt: Date().addingTimeInterval(-20 * 60)))

        let run = try runCLI(["status"])

        XCTAssertEqual(run.status, 2)
        XCTAssertEqual(run.stderr, CLIText.notRunning + "\n")
    }

    // MARK: - statusline

    func testStatusLinePrintsOneLineAndOneNewline() throws {
        try publish(sample())

        let run = try runCLI(["statusline"])

        XCTAssertEqual(run.status, 0)
        XCTAssertTrue(run.stdout.hasPrefix("◐ 42% · resets in "), run.stdout)
        XCTAssertTrue(run.stdout.hasSuffix("· ≈$4.20 today · ⚑ 1\n"), run.stdout)
        XCTAssertEqual(run.stdout.filter { $0 == "\n" }.count, 1, "exactly one newline, and it is the last byte")
        XCTAssertTrue(run.stderr.isEmpty)
    }

    /// Claude Code writes its session JSON and closes the pipe. We read the model and
    /// the context window out of it, print one line, and are gone. Its `cost` is the
    /// session's and stays out: the dollars on this line are the day's, from our own
    /// log reading.
    func testStatusLineOpensWithTheModelClaudeCodeSendsOnStdin() throws {
        try publish(sample())
        let session = #"{"session_id":"abc","model":{"id":"claude-opus-5","display_name":"Opus"},"cost":{"total_cost_usd":9.99},"context_window":{"used_percentage":42.4}}"#

        let run = try runCLI(["statusline", "--no-color"], stdin: session)

        XCTAssertEqual(run.status, 0)
        XCTAssertTrue(run.stdout.hasPrefix("Opus [####------] 42% · ◐ 42% · resets in "), run.stdout)
        XCTAssertFalse(run.stdout.contains("9.99"), "the session's cost is not the day's")
        XCTAssertTrue(run.stdout.contains("$4.20 today"))
        XCTAssertEqual(run.stdout.filter { $0 == "\n" }.count, 1)
        XCTAssertLessThan(run.elapsed, 5)
    }

    /// Claude Code renders the escape codes, so a payload on stdin means colour unless
    /// the flag says otherwise. Only the session's half is coloured; the account's
    /// numbers never are.
    func testAPipedPayloadIsColouredUnlessNoColorSaysOtherwise() throws {
        try publish(sample())
        let session = #"{"model":{"display_name":"Opus"},"context_window":{"used_percentage":91}}"#

        let run = try runCLI(["statusline"], stdin: session)

        XCTAssertEqual(run.status, 0)
        XCTAssertTrue(
            run.stdout.hasPrefix("\u{1B}[2;36mOpus\u{1B}[0m \u{1B}[2;31m[#########-]\u{1B}[0m \u{1B}[2m91%\u{1B}[0m · ◐ 42%"),
            run.stdout
        )
    }

    /// Claude Code's `prompt_cache` reaches the line through the binary's own clock, so
    /// the test pins the segment's place and shape rather than the exact minute.
    func testStatusLineCountsDownThePromptCacheClaudeCodeSends() throws {
        try publish(sample())
        // 47½ min out leaves ~30 s of slack for the binary's clock; a slower machine would print `cache 46m`.
        let expiresAt = Int(Date().timeIntervalSince1970) + 2850
        let session = #"{"model":{"display_name":"Opus"},"context_window":{"used_percentage":42.4},"prompt_cache":{"warm":true,"caching_observed":true,"ttl":"1h","expires_at":\#(expiresAt)}}"#

        let run = try runCLI(["statusline", "--no-color"], stdin: session)
        let line = run.stdout

        XCTAssertEqual(run.status, 0)
        XCTAssertTrue(line.hasPrefix("Opus [####------] 42% · cache "), line)
        XCTAssertTrue(line.contains("cache 47m") || line.contains("cache 46m"), line)
        XCTAssertTrue(line.contains("m · ◐ 42% · resets in "), line)
        XCTAssertEqual(line.filter { $0 == "\n" }.count, 1)
    }

    /// Nothing on stdin is a person running it by hand: there is no session to
    /// describe and no escape code to print.
    func testWithNothingOnStdinTheLineIsTheAccountAlone() throws {
        try publish(sample())

        let run = try runCLI(["statusline"])

        XCTAssertFalse(run.stdout.contains("\u{1B}"), run.stdout)
        XCTAssertTrue(run.stdout.hasPrefix("◐ 42% · resets in "), run.stdout)
    }

    func testStatusLineWithNoFileIsAnEmptyLineAndExitZero() throws {
        try publish(nil)

        let run = try runCLI(["statusline"])

        XCTAssertEqual(run.status, 0, "a status line must never report an error")
        XCTAssertEqual(run.stdout, "\n")
        XCTAssertTrue(run.stderr.isEmpty)
    }

    func testStatusLineTakesAProvider() throws {
        try publish(sample())

        let run = try runCLI(["statusline", "--provider", "codex"])

        XCTAssertEqual(run.status, 0)
        XCTAssertEqual(run.stdout, "⚑ 1\n", "no Codex in the file; the flag is not Codex's")
    }

    /// The fixture's payload with a filler key that makes it exactly `bytes` long, still one
    /// JSON object with the model, the context window and both rate limits.
    private func paddedPayload(bytes: Int) -> String {
        let payload = StatusLineFixture.payload()
        let filler = String(repeating: "x", count: bytes - payload.utf8.count - #","filler":"""#.utf8.count)
        return String(payload.dropLast()) + #","filler":""# + filler + #""}"#
    }

    /// The bound is far above anything Claude Code sends, and a payload that just fits is
    /// read whole (spec 2026-12-23 backlog closure § P4, item 2).
    func testAPayloadOfExactlyOneMebibyteIsStillRead() throws {
        try publish(sample())
        let payload = paddedPayload(bytes: BoundedInput.statusLinePayloadLimit)
        XCTAssertEqual(payload.utf8.count, 1_048_576)

        let run = try runCLI(["statusline", "--no-color"], stdin: payload)

        XCTAssertEqual(run.status, 0)
        XCTAssertTrue(run.stdout.hasPrefix("Opus [####------] 42% · ◐ 42% · resets in "), run.stdout)
    }

    /// One byte over, and a megabyte over, which no pipe buffer holds: the payload counts as
    /// absent, the line is the account's alone, no reading is left for the app, and the
    /// writer gets every byte out (`runCLI` throws on EPIPE).
    func testAPayloadPastOneMebibyteCountsAsAbsentAndIsReadToItsEnd() throws {
        try publish(sample())

        for bytes in [BoundedInput.statusLinePayloadLimit + 1, 2 * BoundedInput.statusLinePayloadLimit] {
            let payload = paddedPayload(bytes: bytes)
            XCTAssertEqual(payload.utf8.count, bytes)

            let run = try runCLI(["statusline"], stdin: payload)

            XCTAssertEqual(run.status, 0, "\(bytes)")
            XCTAssertTrue(run.stdout.hasPrefix("◐ 42% · resets in "), run.stdout)
            XCTAssertTrue(run.stdout.hasSuffix("· ≈$4.20 today · ⚑ 1\n"), run.stdout)
            XCTAssertEqual(run.stdout.filter { $0 == "\n" }.count, 1, "\(bytes)")
            XCTAssertTrue(run.stderr.isEmpty, run.stderr)
            XCTAssertFalse(FileManager.default.fileExists(atPath: dropURL.path), "\(bytes)")
        }
    }

    // MARK: - The reading drop (spec 2026-11-02 Claude limits from the status line, § Design › Wire)

    /// Claude Code 2.1.316's payload carries both windows: the line prints as it always
    /// did, and the session's reading is left for the app in a folder only the user can
    /// open.
    func testAStatusLineWithRateLimitsLeavesTheSessionsReadingForTheApp() throws {
        try publish(sample())
        let configDir = directory.appendingPathComponent("claude-config", isDirectory: true)
        let before = Date()

        let run = try runCLI(
            ["statusline", "--no-color"],
            stdin: StatusLineFixture.payload(),
            environment: ["CLAUDE_CONFIG_DIR": configDir.path]
        )

        XCTAssertEqual(run.status, 0)
        XCTAssertTrue(run.stdout.hasPrefix("Opus [####------] 42% · ◐ 42% · resets in "), run.stdout)
        XCTAssertEqual(run.stdout.filter { $0 == "\n" }.count, 1)
        XCTAssertTrue(run.stderr.isEmpty, run.stderr)
        let file = dropURL.appendingPathComponent(StatusLineFixture.sessionID + ".json")
        let reading = try StatusLineDrop.decoder.decode(StatusLineDrop.Reading.self, from: Data(contentsOf: file))
        XCTAssertEqual(reading.formatVersion, 1)
        XCTAssertEqual(reading.sessionID, StatusLineFixture.sessionID)
        XCTAssertEqual(reading.promptID, StatusLineFixture.promptID)
        XCTAssertEqual(reading.totalAPIDurationMs, 18_250)
        XCTAssertEqual(
            reading.fiveHour,
            StatusLineInput.RateLimits.Window(usedPercent: 23.5, resetsAt: StatusLineFixture.fiveHourResetsAt)
        )
        XCTAssertEqual(
            reading.sevenDay,
            StatusLineInput.RateLimits.Window(usedPercent: 41.2, resetsAt: StatusLineFixture.sevenDayResetsAt)
        )
        XCTAssertEqual(reading.configDir, configDir.path)
        XCTAssertGreaterThanOrEqual(reading.writtenAt, before.addingTimeInterval(-1))
        XCTAssertLessThanOrEqual(reading.writtenAt, Date().addingTimeInterval(1))
        let mode = try XCTUnwrap(
            FileManager.default.attributesOfItem(atPath: dropURL.path)[.posixPermissions] as? NSNumber
        )
        XCTAssertEqual(mode.intValue, 0o700)
    }

    /// A drop that cannot be written changes nothing the user sees: the same line,
    /// exit 0, nothing on stderr.
    func testADropThatFailsKeepsTheLineAndTheExitCode() throws {
        try publish(sample())
        let blocker = directory.appendingPathComponent("blocker")
        try Data("not a folder".utf8).write(to: blocker)

        let run = try runCLI(
            ["statusline", "--no-color"],
            stdin: StatusLineFixture.payload(),
            environment: [StatusLineDrop.environmentKey: blocker.appendingPathComponent("statusline").path]
        )

        XCTAssertEqual(run.status, 0, "a status line must never report an error")
        XCTAssertTrue(run.stdout.hasPrefix("Opus [####------] 42% · ◐ 42% · resets in "), run.stdout)
        XCTAssertTrue(run.stdout.contains("$4.20 today"), run.stdout)
        XCTAssertEqual(run.stdout.filter { $0 == "\n" }.count, 1)
        XCTAssertTrue(run.stderr.isEmpty, "a failed drop says nothing: \(run.stderr)")
        XCTAssertEqual(try String(contentsOf: blocker, encoding: .utf8), "not a folder")
    }

    /// No window, no file: a payload from before the session's first API response
    /// leaves nothing behind, not even the folder.
    func testAStatusLineWithoutRateLimitsWritesNothing() throws {
        try publish(sample())

        let run = try runCLI(["statusline", "--no-color"], stdin: StatusLineFixture.payload(rateLimits: nil))

        XCTAssertEqual(run.status, 0)
        XCTAssertTrue(run.stdout.hasPrefix("Opus [####------] 42% · ◐ 42% · resets in "), run.stdout)
        XCTAssertFalse(FileManager.default.fileExists(atPath: dropURL.path))
    }

    // MARK: - mcp

    /// One session, the way a client runs it: initialize, the notification, tools/list,
    /// a call, then the pipe closes and the server exits.
    func testTheMCPServerAnswersAWholeSessionAndExitsWhenStdinCloses() throws {
        try publish(sample())
        let session = [
            #"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":{},"clientInfo":{"name":"claude-code","version":"2.1.90"}}}"#,
            #"{"jsonrpc":"2.0","method":"notifications/initialized"}"#,
            #"{"jsonrpc":"2.0","id":2,"method":"tools/list"}"#,
            #"{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"get_usage","arguments":{}}}"#,
        ].joined(separator: "\n") + "\n"

        let run = try runCLI(["mcp"], stdin: session)

        XCTAssertEqual(run.status, 0)
        XCTAssertTrue(run.stderr.isEmpty, run.stderr)

        let lines = run.stdout.split(separator: "\n", omittingEmptySubsequences: false).dropLast()
        XCTAssertEqual(lines.count, 3, "three requests carry an id; the notification is answered with nothing")
        XCTAssertTrue(lines[0].contains(#""serverInfo":{"name":"brioche""#), String(lines[0]))
        XCTAssertTrue(lines[1].contains(#""name":"get_usage""#), String(lines[1]))
        XCTAssertTrue(lines[2].contains("Claude (Max 5x): session 42%"), String(lines[2]))

        // Every line has to be one parsable JSON object, or a client gives up mid-stream.
        for line in lines {
            XCTAssertNotNil(
                try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
                String(line)
            )
        }
    }

    /// The file is re-read per request, not cached: an agent asking twice across a poll
    /// must see the second answer.
    func testTheServerSeesAFileThatChangedBetweenRequests() throws {
        try publish(sample())
        var second = sample()
        second.services[0] = StatusSnapshot.Service(
            id: "claude", name: "Claude", state: "ok", retained: false, retainedAt: nil, plan: "Max 5x",
            windows: [StatusSnapshot.Window(id: "five_hour", label: "Session", percent: 91, resetsAt: Date().addingTimeInterval(600), kind: "session")],
            todayCost: 9.99, weekCost: nil, todayTokens: nil, apiEquivalent: true
        )

        // Two calls in one process is not something a pipe can interleave with a write,
        // so the second run is a second process against the rewritten file — which is
        // the same guarantee from the client's point of view.
        let first = try runCLI(["mcp"], stdin: #"{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"get_usage"}}"# + "\n")
        try publish(second)
        let after = try runCLI(["mcp"], stdin: #"{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"get_usage"}}"# + "\n")

        XCTAssertTrue(first.stdout.contains("session 42%"), first.stdout)
        XCTAssertTrue(after.stdout.contains("session 91%"), after.stdout)
        XCTAssertTrue(after.stdout.contains("heavy work should wait"), after.stdout)
    }

    func testTheServerSaysBriocheIsClosedRatherThanFailing() throws {
        try publish(nil)

        let run = try runCLI(["mcp"], stdin: #"{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"get_agents"}}"# + "\n")

        XCTAssertEqual(run.status, 0)
        XCTAssertTrue(run.stdout.contains(#""isError":true"#), run.stdout)
        XCTAssertTrue(run.stdout.contains(CLIText.notRunning), run.stdout)
    }

    /// The binary is Foundation-only by contract. `otool -L` is the assertion that
    /// keeps an accidental `import AppKit` — which would drag a whole UI framework into
    /// a tool that runs on every keystroke of a status line — from shipping.
    func testTheToolLinksNoUIFrameworks() throws {
        let otool = Process()
        otool.executableURL = URL(fileURLWithPath: "/usr/bin/otool")
        otool.arguments = ["-L", AgentPaths.bundledCLIURL.path]
        let pipe = Pipe()
        otool.standardOutput = pipe
        try otool.run()
        let output = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        otool.waitUntilExit()

        XCTAssertFalse(output.contains("AppKit.framework"), output)
        XCTAssertFalse(output.contains("SwiftUI.framework"), output)
        XCTAssertTrue(output.contains("Foundation.framework"), output)
    }

    // MARK: - Chats

    /// The sample above, plus one chat — the shape `status.json` has carried since v2.
    func sampleWithChats(updatedAt: Date? = nil) -> StatusSnapshot {
        let at = updatedAt ?? Date()
        var snapshot = sample(updatedAt: at)
        snapshot.services[0] = StatusSnapshot.Service(
            id: "claude", name: "Claude", state: "ok", retained: false, retainedAt: nil,
            plan: "Max 5x",
            windows: snapshot.services[0].windows,
            todayCost: 4.2, weekCost: 31.7, todayTokens: 1_234_567, apiEquivalent: true,
            sessions: [
                StatusSnapshot.SessionEntry(
                    id: "s1", title: "Blume integration", project: "Usage tracker",
                    lastAt: at.addingTimeInterval(-3 * 3600), turns: 356,
                    tokens: 41_200_000, cost: 58.10, agents: 3, origin: nil
                ),
            ]
        )
        return snapshot
    }

    func testStatusJSONCarriesTheChatList() throws {
        try publish(sampleWithChats())

        let run = try runCLI(["status", "--json"])

        XCTAssertEqual(run.status, 0)
        let decoded = try XCTUnwrap(
            StatusFile.decoder.decode(StatusSnapshot.self, from: Data(run.stdout.utf8))
        )
        XCTAssertEqual(decoded.version, 2)
        let entry = try XCTUnwrap(decoded.services.first?.sessions?.first)
        XCTAssertEqual(entry.title, "Blume integration")
        XCTAssertEqual(entry.turns, 356)
        XCTAssertEqual(entry.agents, 3)
    }

    /// § 5: "`omelette status` gains no new text (kept short)." A chat list would double
    /// the height of a five-provider machine's output for a question nobody asked in a
    /// status command.
    func testPlainStatusStillSaysNothingAboutChats() throws {
        // No reset time: the CLI and this test read the clock apart, and a countdown or a
        // day name that moves between the two reads is not what this compares.
        var snapshot = sampleWithChats()
        snapshot.services[0].windows[0].resetsAt = nil
        try publish(snapshot)

        let run = try runCLI(["status"])

        XCTAssertEqual(run.status, 0)
        XCTAssertFalse(run.stdout.contains("Blume integration"), run.stdout)
        XCTAssertFalse(run.stdout.lowercased().contains("chat"), run.stdout)
        XCTAssertEqual(
            run.stdout,
            StatusText.render(snapshot: snapshot, now: Date()),
            "the plain path is byte for byte what it was before chats existed"
        )
    }

    func testTheMCPServerAnswersGetSessionsOverTheRealPipe() throws {
        try publish(sampleWithChats())
        let session = [
            #"{"jsonrpc":"2.0","id":1,"method":"tools/list"}"#,
            #"{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"get_sessions","arguments":{"limit":5}}}"#,
        ].joined(separator: "\n") + "\n"

        let run = try runCLI(["mcp"], stdin: session)

        XCTAssertEqual(run.status, 0)
        XCTAssertTrue(run.stderr.isEmpty, run.stderr)
        let lines = run.stdout.split(separator: "\n", omittingEmptySubsequences: false).dropLast()
        XCTAssertEqual(lines.count, 2)
        XCTAssertTrue(lines[0].contains(#""name":"get_sessions""#), String(lines[0]))
        XCTAssertTrue(lines[1].contains("Claude · Blume integration · Usage tracker"), String(lines[1]))
        XCTAssertTrue(lines[1].contains("356 turns"), String(lines[1]))
        XCTAssertTrue(lines[1].contains("41.2M tokens"), String(lines[1]))
    }

    // MARK: - Limit shares (spec 2026-10-16 § Published data)

    /// `sampleWithChats`, its chat carrying the shares the app publishes on a
    /// subscription.
    func sampleWithShares(updatedAt: Date) -> StatusSnapshot {
        var snapshot = sampleWithChats(updatedAt: updatedAt)
        snapshot.services[0].sessions?[0].sessionShare = 3.5
        snapshot.services[0].sessions?[0].weekShare = 12.5
        return snapshot
    }

    func testStatusJSONCarriesEachChatsShares() throws {
        try publish(sampleWithShares(updatedAt: Date()))

        let run = try runCLI(["status", "--json"])

        XCTAssertEqual(run.status, 0)
        let decoded = try StatusFile.decoder.decode(StatusSnapshot.self, from: Data(run.stdout.utf8))
        let entry = try XCTUnwrap(decoded.services.first?.sessions?.first)
        XCTAssertEqual(entry.sessionShare, 3.5)
        XCTAssertEqual(entry.weekShare, 12.5)
        XCTAssertNil(entry.budgetShare)
    }

    /// "CLI text unchanged": the plain status is byte for byte what the same file
    /// without the shares prints.
    func testPlainStatusPrintsTheSameWithShares() throws {
        let at = Date()
        // No reset time, for the reason `testPlainStatusStillSaysNothingAboutChats` gives.
        var shared = sampleWithShares(updatedAt: at)
        shared.services[0].windows[0].resetsAt = nil
        try publish(shared)

        let run = try runCLI(["status"])

        var expected = sampleWithChats(updatedAt: at)
        expected.services[0].windows[0].resetsAt = nil
        XCTAssertEqual(run.status, 0)
        XCTAssertEqual(run.stdout, StatusText.render(snapshot: expected, now: Date()))
        XCTAssertFalse(run.stdout.contains("Share"), run.stdout)
    }

    func testTheMCPServerReturnsEachChatsSharesOverTheRealPipe() throws {
        try publish(sampleWithShares(updatedAt: Date()))
        let request = #"{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"get_sessions","arguments":{"limit":5}}}"# + "\n"

        let run = try runCLI(["mcp"], stdin: request)

        XCTAssertEqual(run.status, 0)
        XCTAssertTrue(run.stderr.isEmpty, run.stderr)
        XCTAssertTrue(run.stdout.contains(#""sessionShare":3.5"#), run.stdout)
        XCTAssertTrue(run.stdout.contains(#""weekShare":12.5"#), run.stdout)
        XCTAssertFalse(run.stdout.contains("budgetShare"), run.stdout)
    }

    // MARK: - A number no integer holds (spec 2026-12-23 § P3, A)

    /// `status.json` with a percent past any integer: the file keeps what the provider sent.
    private func publishAPercentNoIntegerHolds() throws {
        var snapshot = sample()
        snapshot.services[0] = StatusSnapshot.Service(
            id: "claude", name: "Claude", state: "ok", retained: false, retainedAt: nil, plan: "Max 5x",
            windows: [StatusSnapshot.Window(id: "five_hour", label: "Session", percent: 1e308, resetsAt: nil, kind: "session")],
            todayCost: 4.2, weekCost: 31.7, todayTokens: nil, apiEquivalent: true
        )
        try publish(snapshot)
    }

    func testStatusPrintsAPercentNoIntegerHoldsAndExitsCleanly() throws {
        try publishAPercentNoIntegerHolds()

        let run = try runCLI(["status"])

        XCTAssertEqual(run.status, 0, run.stderr)
        XCTAssertTrue(run.stdout.hasPrefix("Claude  Session 9999%+"), run.stdout)
    }

    func testStatusLinePrintsAPercentNoIntegerHoldsAndExitsCleanly() throws {
        try publishAPercentNoIntegerHolds()

        let run = try runCLI(["statusline"])

        XCTAssertEqual(run.status, 0, run.stderr)
        XCTAssertTrue(run.stdout.hasPrefix("◐ 9999%+ · "), run.stdout)
    }

    func testTheMCPServerAnswersOnAPercentNoIntegerHolds() throws {
        try publishAPercentNoIntegerHolds()

        let run = try runCLI(["mcp"], stdin: #"{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"get_usage"}}"# + "\n")

        XCTAssertEqual(run.status, 0, run.stderr)
        XCTAssertTrue(run.stdout.contains("session 9999%+"), run.stdout)
        XCTAssertTrue(run.stdout.contains("is 9999%+ used"), run.stdout)
    }
}
