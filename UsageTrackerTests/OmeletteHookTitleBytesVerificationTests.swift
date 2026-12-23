import XCTest
@testable import Omelette

/// Spec 2026-12-23 features 4.5 § F4: "The helper's kept keys for an oversized payload gain
/// `session_title`, kept only up to 2,048 bytes: a longer one is dropped and the event arrives."
/// Bytes, not characters: the builder's test uses one-byte letters only. Spawns the built
/// `omelette-hook` against a temp `AgentEventServer`, like `OmeletteHookOversizedPayloadTests`.
final class OmeletteHookTitleBytesVerificationTests: XCTestCase {
    private final class Box: @unchecked Sendable { var events: [AgentEvent] = [] }

    private var socketURL: URL!
    private var server: AgentEventServer?
    private let box = Box()
    private let bulk = String(repeating: "x", count: 100 * 1024)

    override func setUp() {
        socketURL = AgentFixture.temporarySocketURL()
    }

    override func tearDown() {
        server?.stop()
        server = nil
        try? FileManager.default.removeItem(at: socketURL)
    }

    private func runHelper(stdin input: String) throws -> Int32 {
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
        return process.terminationStatus
    }

    private func waitForEvents(_ count: Int) -> Bool {
        let deadline = Date().addingTimeInterval(10)
        while box.events.count < count && Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        }
        return box.events.count >= count
    }

    func testTheCapOnAShrunkPayloadsNameIsCountedInBytes() throws {
        let box = self.box
        let server = AgentEventServer(socketURL: socketURL) { event, _ in box.events.append(event) }
        try server.start()
        self.server = server

        // A Cyrillic letter is two bytes: 1,024 of them are 2,048, one more is 2,050.
        for (index, letters) in [1_024, 1_025].enumerated() {
            let name = String(repeating: "я", count: letters)
            let payload = AgentFixture.claude(
                "UserPromptSubmit", extra: #""session_title":"\#(name)","prompt":"\#(bulk)""#
            )
            XCTAssertEqual(try runHelper(stdin: payload), 0)
            XCTAssertTrue(waitForEvents(index + 1), "\(letters) letters of name took the event with them")
        }
        XCTAssertEqual(box.events.map { $0.sessionTitle != nil }, [true, false])
    }
}
