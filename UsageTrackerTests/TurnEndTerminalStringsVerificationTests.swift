import XCTest
@testable import Omelette

/// Spec 2026-12-23 features 4.5 § F5, wire: a session gains `reason` and `error` in `status.json`,
/// and the MCP sentence adds it in words (§ Rules for every package and spec 2026-11-23 terminal
/// strings). The built tool is run on a file somebody else wrote: what the two strings hold must
/// not reach a terminal or a sentence.
final class TurnEndTerminalStringsVerificationTests: XCTestCase {
    private var directory: URL!
    private var statusURL: URL!

    /// 100 KB of one letter: a string no app of ours writes.
    private let endless = String(repeating: "A", count: 100 * 1024)

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("TurnEndTerminalStringsVerificationTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        statusURL = directory.appendingPathComponent("status.json")
        XCTAssertTrue(
            FileManager.default.isExecutableFile(atPath: AgentPaths.bundledCLIURL.path),
            "omelette missing at \(AgentPaths.bundledCLIURL.path)"
        )
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private func session(_ id: String, _ project: String, reason: String, error: String) -> StatusSnapshot.Session {
        StatusSnapshot.Session(
            id: id, project: project, state: "idle", activity: nil, reason: reason, error: error
        )
    }

    private func runCLI(_ arguments: [String], stdin input: String = "") throws -> String {
        let process = Process()
        process.executableURL = AgentPaths.bundledCLIURL
        process.arguments = arguments
        var environment = ProcessInfo.processInfo.environment
        environment[StatusFile.environmentKey] = statusURL.path
        environment[StatusLineDrop.environmentKey] = directory.appendingPathComponent("statusline").path
        process.environment = environment
        let stdout = Pipe()
        let stdin = Pipe()
        process.standardOutput = stdout
        process.standardError = FileHandle.nullDevice
        process.standardInput = stdin
        try process.run()
        stdin.fileHandleForWriting.write(Data(input.utf8))
        try stdin.fileHandleForWriting.close()
        let output = stdout.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0, arguments.joined(separator: " "))
        return try XCTUnwrap(String(data: output, encoding: .utf8))
    }

    private func json(_ text: String) throws -> [String: Any] {
        try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])
    }

    /// Every string anywhere in a decoded JSON value.
    private func strings(in value: Any) -> [String] {
        if let text = value as? String { return [text] }
        if let list = value as? [Any] { return list.flatMap { strings(in: $0) } }
        if let object = value as? [String: Any] { return object.values.flatMap { strings(in: $0) } }
        return []
    }

    private func assertNothingATerminalActsOn(
        _ texts: [String], _ output: String, allowingLineFeed: Bool = false,
        file: StaticString = #filePath, line: UInt = #line
    ) {
        for text in texts {
            XCTAssertEqual(
                TerminalStringFixture.removed(in: text, allowingLineFeed: allowingLineFeed), [],
                output, file: file, line: line
            )
        }
    }

    func testAHostileReasonAndErrorNeverReachATerminalOrASentence() throws {
        let hostile = TerminalStringFixture.hostile
        let written = StatusSnapshot(
            version: StatusSnapshot.currentVersion, updatedAt: Date(), services: [],
            agents: StatusSnapshot.Agents(needsYou: 0, working: 0, sessions: [
                session("claude:a", "Alpha", reason: hostile("reason"), error: hostile("kind")),
                session("claude:b", "Beta", reason: "error", error: hostile("server_error")),
                session("claude:c", "Gamma", reason: "error", error: endless + hostile("tail")),
            ])
        )
        try TerminalStringFixture.fileBytes(written).write(to: statusURL, options: [.atomic])

        // The two commands that print words: no session's reason or error is among them.
        for arguments in [["status"], ["statusline"]] {
            let output = try runCLI(arguments)
            assertNothingATerminalActsOn([output], arguments[0], allowingLineFeed: true)
            XCTAssertFalse(output.contains("[31m"), output)
            XCTAssertFalse(output.contains("AAAA"), arguments[0])
        }

        // The file as JSON: the strings are there, cleaned.
        let printed = try runCLI(["status", "--json"])
        assertNothingATerminalActsOn([printed], "status --json", allowingLineFeed: true)
        let printedObject = try json(printed)
        assertNothingATerminalActsOn(strings(in: printedObject), "status --json, decoded")
        let rows = try XCTUnwrap((printedObject["agents"] as? [String: Any])?["sessions"] as? [[String: Any]])
        XCTAssertEqual(rows.first?["reason"] as? String, TerminalStringFixture.cleanedHostile("reason"))
        XCTAssertEqual(rows.first?["error"] as? String, TerminalStringFixture.cleanedHostile("kind"))

        // MCP: the sentence says only words of its own; the structured answer carries cleaned strings.
        let answer = try runCLI(
            ["mcp"], stdin: #"{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"get_agents"}}"# + "\n"
        )
        XCTAssertEqual(answer.filter { $0 == "\n" }.count, 1, "one line out")
        let result = try XCTUnwrap(try json(answer)["result"] as? [String: Any])
        let content = try XCTUnwrap(result["content"] as? [[String: Any]])
        let sentence = try XCTUnwrap(content.first?["text"] as? String)
        assertNothingATerminalActsOn([sentence], "get_agents text")
        XCTAssertTrue(sentence.contains("Alpha — idle. Beta — idle: stopped (error). Gamma — idle: stopped (error)."), sentence)
        XCTAssertFalse(sentence.contains("AAAA"))
        assertNothingATerminalActsOn(strings(in: try XCTUnwrap(result["structuredContent"])), "structuredContent")
        let serialised = try XCTUnwrap(content.last?["text"] as? String)
        assertNothingATerminalActsOn(strings(in: try json(serialised)), "get_agents JSON text")
    }
}
