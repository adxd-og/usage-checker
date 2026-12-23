import XCTest
@testable import Omelette

/// Spec 2026-12-23 features 4.5 § F5, re-test of the fix round: an oversized payload keeps `reason`
/// and `error` at a word's size in bytes, and whatever else either holds never costs the event.
/// Spawns the built `omelette-hook` against a temp `AgentEventServer`, like
/// `TurnEndHelperVerificationTests`.
final class TurnEndHelperVerification2Tests: XCTestCase {
    private final class Box: @unchecked Sendable { var events: [AgentEvent] = [] }

    private var socketURL: URL!
    private var server: AgentEventServer?
    private let box = Box()

    /// Past the 64 KB line on its own.
    private let bulk = String(repeating: "x", count: 100 * 1024)

    override func setUpWithError() throws {
        socketURL = AgentFixture.temporarySocketURL()
        XCTAssertTrue(
            FileManager.default.isExecutableFile(atPath: AgentPaths.bundledHelperURL.path),
            "omelette-hook missing at \(AgentPaths.bundledHelperURL.path)"
        )
        let box = self.box
        let server = AgentEventServer(socketURL: socketURL) { event, _ in box.events.append(event) }
        try server.start()
        self.server = server
    }

    override func tearDown() {
        server?.stop()
        server = nil
        try? FileManager.default.removeItem(at: socketURL)
    }

    /// Sends one payload through the helper and waits for the event it makes.
    private func deliver(_ input: String, file: StaticString = #filePath, line: UInt = #line) throws -> AgentEvent {
        let before = box.events.count
        let process = Process()
        process.executableURL = AgentPaths.bundledHelperURL
        var environment = ProcessInfo.processInfo.environment
        environment[AgentPaths.socketEnvironmentKey] = socketURL.path
        environment[AgentPaths.hookBudgetEnvironmentKey] = "60000"
        process.environment = environment
        let stdinPipe = Pipe()
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        process.standardInput = stdinPipe
        try process.run()
        stdinPipe.fileHandleForWriting.write(Data(input.utf8))
        try stdinPipe.fileHandleForWriting.close()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0, file: file, line: line)

        let deadline = Date().addingTimeInterval(3)
        while box.events.count == before && Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        }
        XCTAssertEqual(box.events.count, before + 1, "the event never reached the app", file: file, line: line)
        return try XCTUnwrap(box.events.count > before ? box.events.last : nil, file: file, line: line)
    }

    private func interrupt(reasonJSON: String) -> String {
        DocumentedTurn.interrupt(reason: "stop")
            .replacingOccurrences(of: #""reason":"stop""#, with: #""reason":\#(reasonJSON)"#)
    }

    /// A list or an object is no word: it is left out, not carried along until the line is too long.
    func testAReasonOrAnErrorThatIsNoStringAndTooBigForTheLineCostsNoEvent() throws {
        for reason in [#"["\#(bulk)"]"#, #"{"text":"\#(bulk)"}"#] {
            let payload = interrupt(reasonJSON: reason)
            XCTAssertGreaterThan(payload.utf8.count, AgentEventDecoder.maxLineBytes)

            XCTAssertEqual(try deliver(payload).kind, .interrupted)
        }

        let failed = DocumentedTurn.failed("server_error")
            .replacingOccurrences(of: #""error":"server_error""#, with: #""error":["\#(bulk)"]"#)
        XCTAssertGreaterThan(failed.utf8.count, AgentEventDecoder.maxLineBytes)
        let event = try deliver(failed)
        XCTAssertEqual(event.kind, .turnFailed)
        XCTAssertEqual(event.turnError, "unknown")
    }

    /// The bound is in bytes: one character under forty thousand combining accents is one letter to
    /// a count of characters and 80 KB on the wire.
    func testAReasonOfOneCharacterAndTooManyBytesCostsNoEvent() throws {
        let reason = "r" + String(repeating: "\u{301}", count: 40_000)
        XCTAssertEqual(reason.count, 1)
        let payload = interrupt(reasonJSON: "\"\(reason)\"")
        XCTAssertGreaterThan(payload.utf8.count, AgentEventDecoder.maxLineBytes)

        XCTAssertEqual(try deliver(payload).kind, .interrupted)
    }

    /// The app takes an error's kind of up to 64 bytes, so a shrunk payload keeps one of 64.
    func testAnErrorNameOfSixtyFourBytesSurvivesAnOversizedPayload() throws {
        let kind = String(repeating: "a", count: 64)
        let payload = DocumentedTurn.failed(kind)
            .replacingOccurrences(of: "API Error: Rate limit reached", with: bulk)

        let event = try deliver(payload)

        XCTAssertEqual(event.kind, .turnFailed)
        XCTAssertEqual(event.turnError, kind)
    }
}
