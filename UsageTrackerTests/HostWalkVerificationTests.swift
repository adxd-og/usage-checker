import XCTest
@testable import Omelette

/// Spec 2026-12-23 backlog closure § P1, amendment A6: the parent walk names a tty through a buffer of
/// its own. `HostWalkTests` hands the walk a table of its own, so nothing runs the kernel half that
/// names the device. Here the built helper gets a terminal of its own from `script`, and the name it
/// reports is compared with the one `tty` prints on that same terminal.
final class HostWalkVerificationTests: XCTestCase {
    private final class Box: @unchecked Sendable { var events: [AgentEvent] = [] }

    private var directory: URL!
    private var socketURL: URL!
    private var server: AgentEventServer?
    private let box = Box()

    override func setUpWithError() throws {
        socketURL = AgentFixture.temporarySocketURL()
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("HostWalkVerificationTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        server?.stop()
        server = nil
        try? FileManager.default.removeItem(at: socketURL)
        try? FileManager.default.removeItem(at: directory)
    }

    func testTheHelperNamesTheTerminalItRunsOnAsTheSystemDoes() throws {
        let box = self.box
        let server = AgentEventServer(socketURL: socketURL) { event, _ in box.events.append(event) }
        try server.start()
        self.server = server
        let named = directory.appendingPathComponent("tty")
        let payload = directory.appendingPathComponent("payload.json")
        try Data(AgentFixture.preToolUseBash.utf8).write(to: payload)

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/script")
        process.arguments = [
            "-q", "/dev/null", "/bin/sh", "-c", #"/usr/bin/tty > "$1"; "$2" < "$3""#, "sh",
            named.path, AgentPaths.bundledHelperURL.path, payload.path,
        ]
        var environment = ProcessInfo.processInfo.environment
        environment[AgentPaths.socketEnvironmentKey] = socketURL.path
        environment[AgentPaths.hookBudgetEnvironmentKey] = "60000"
        environment[AgentPaths.connectTimeoutEnvironmentKey] = "10"
        for key in ["TMUX", "TMUX_PANE", "CMUX_WORKSPACE_ID", "CMUX_SURFACE_ID", "CMUX_SOCKET_PATH"] {
            environment.removeValue(forKey: key)
        }
        environment.removeValue(forKey: ClaudeRenewalMarker.environmentKey)
        process.environment = environment
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        let left = expectation(description: "script and the helper under it have left")
        process.terminationHandler = { _ in left.fulfill() }
        try process.run()
        wait(for: [left], timeout: 90)
        if process.isRunning { process.terminate() }

        let deadline = Date().addingTimeInterval(10)
        while box.events.isEmpty && Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        }

        let expected = try String(contentsOf: named, encoding: .utf8)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        XCTAssertTrue(expected.hasPrefix("/dev/ttys"), "the run got a terminal of its own: \(expected)")
        XCTAssertEqual(box.events.first?.host.tty, expected)
    }
}
