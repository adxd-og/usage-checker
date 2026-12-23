import XCTest
@testable import Omelette

/// Spec 2026-12-23 features 4.5 § F5: "the helper's kept keys for an oversized payload gain `error`
/// and a reduced `background_tasks`". The two are the agent's own text and can be what is too big:
/// the event still arrives. Spawns the built `omelette-hook` against a temp `AgentEventServer`,
/// like `OmeletteHookOversizedPayloadTests`.
final class TurnEndHelperVerificationTests: XCTestCase {
    private final class Box: @unchecked Sendable { var events: [AgentEvent] = [] }

    private var socketURL: URL!
    private var server: AgentEventServer?
    private let box = Box()

    /// Past the 64 KB line on its own.
    private let bulk = String(repeating: "x", count: 100 * 1024)

    override func setUp() {
        socketURL = AgentFixture.temporarySocketURL()
        XCTAssertTrue(
            FileManager.default.isExecutableFile(atPath: AgentPaths.bundledHelperURL.path),
            "omelette-hook missing at \(AgentPaths.bundledHelperURL.path)"
        )
    }

    override func tearDown() {
        server?.stop()
        server = nil
        try? FileManager.default.removeItem(at: socketURL)
    }

    private func deliver(_ input: String, file: StaticString = #filePath, line: UInt = #line) throws -> AgentEvent {
        let box = self.box
        let server = AgentEventServer(socketURL: socketURL) { event, _ in box.events.append(event) }
        try server.start()
        self.server = server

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
        while box.events.isEmpty && Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        }
        return try XCTUnwrap(box.events.first, "the event never reached the app", file: file, line: line)
    }

    func testAnErrorNameTooLongForTheLineDoesNotCostTheFailedTurn() throws {
        let event = try deliver(DocumentedTurn.failed(String(repeating: "a", count: 200 * 1024)))

        XCTAssertEqual(event.kind, .turnFailed)
        XCTAssertEqual(event.turnError, "unknown")
    }

    func testATaskTypeTooLongForTheLineDoesNotCostTheStop() throws {
        let tasks = #"[{"type":"\#(bulk)","status":"running"},\#(CapturedTurn.runningAgent)]"#

        let event = try deliver(CapturedTurn.plainStop(message: "ok", tasks: tasks))

        XCTAssertEqual(event.kind, .stop)
        XCTAssertEqual(event.backgroundTasks, ["subagent": 1])
    }

    /// Both agents count: the one listed before the flood of other types and the one after it.
    func testThousandsOfTaskTypesStillDeliverTheStopWithItsAgents() throws {
        let others = (0..<20_000).map { #"{"type":"kind-\#($0)"}"# }
        let list = [CapturedTurn.runningAgent] + others + [CapturedTurn.runningAgent]

        let event = try deliver(CapturedTurn.plainStop(message: "ok", tasks: "[\(list.joined(separator: ","))]"))

        XCTAssertEqual(event.kind, .stop)
        XCTAssertEqual(event.backgroundTasks["subagent"], 2)
    }

    /// The shrunk payload is counted by the helper, the whole one by the app: both end a task on
    /// the word `completed` alone.
    func testAShrunkStopEndsATaskOnTheExactWordCompletedOnly() throws {
        let tasks = #"[{"type":"subagent","status":"Completed"},{"type":"subagent","status":1},{"type":"subagent"},{"type":"subagent","status":"completed"}]"#

        let event = try deliver(CapturedTurn.plainStop(message: bulk, tasks: tasks))

        XCTAssertEqual(event.backgroundTasks, ["subagent": 3])
    }
}
