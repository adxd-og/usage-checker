import XCTest
@testable import Omelette

/// Spec 2026-12-23 backlog closure § P4, item 2, and its amendment A5: `brioche statusline`
/// keeps at most 1 MiB of what is piped to it and still reads the pipe, for at most 64 MiB in
/// all. `BoundedInputTests` pins the reader over a closure; this is the built tool, the pipe
/// and the writer at the other end of it.
final class BoundedInputVerificationTests: XCTestCase {
    private var directory: URL!
    private var statusURL: URL!

    private let mebibyte = 1024 * 1024

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("BoundedInputVerificationTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        statusURL = directory.appendingPathComponent("status.json")
        // The tool reads the real clock, so the snapshot is as fresh as this run.
        let snapshot = StatusSnapshot(
            version: StatusSnapshot.currentVersion,
            updatedAt: Date(),
            services: [
                StatusSnapshot.Service(
                    id: "claude", name: "Claude", state: "ok", retained: false, retainedAt: nil,
                    plan: "Max 5x",
                    windows: [
                        StatusSnapshot.Window(
                            id: "five_hour", label: "Session", percent: 42,
                            resetsAt: Date().addingTimeInterval(70 * 60), kind: "session"
                        ),
                    ]
                ),
            ],
            agents: StatusSnapshot.Agents(needsYou: 0, working: 0, sessions: [])
        )
        try StatusFile.encoder.encode(snapshot).write(to: statusURL, options: [.atomic])
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private struct Run {
        let status: Int32
        let stdout: String
        let stderr: String
        /// Bytes of whole writes the pipe took.
        let written: Int
        /// The pipe refused a chunk: the reading end was closed before the writer was done.
        let refused: Bool
    }

    /// Runs `executable` and pipes it `bytes` of the letter A, one 64 KiB chunk at a time.
    private func pipe(bytes: Int, to executable: URL, arguments: [String]) throws -> Run {
        let chunk = Data(repeating: 0x41, count: 64 * 1024)
        return try run(executable, arguments: arguments) { writer in
            for _ in 0..<(bytes / chunk.count) {
                try writer.write(contentsOf: chunk)
            }
        }
    }

    /// The writing end of the child's stdin, counting what the pipe took.
    private final class Writer {
        private let handle: FileHandle
        private(set) var written = 0

        init(_ handle: FileHandle) { self.handle = handle }

        func write(contentsOf data: Data) throws {
            try handle.write(contentsOf: data)
            written += data.count
        }
    }

    /// Runs `executable`, lets `write` feed its stdin, closes it and collects the answer.
    private func run(_ executable: URL, arguments: [String], write: (Writer) throws -> Void) throws -> Run {
        let process = Process()
        process.executableURL = executable
        process.arguments = arguments
        var environment = ProcessInfo.processInfo.environment
        environment[StatusFile.environmentKey] = statusURL.path
        environment[StatusLineDrop.environmentKey] = directory.appendingPathComponent("statusline").path
        process.environment = environment
        let stdin = Pipe(), stdout = Pipe(), stderr = Pipe()
        process.standardInput = stdin
        process.standardOutput = stdout
        process.standardError = stderr
        try process.run()
        _ = fcntl(stdin.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
        // A tool that stopped reading and stayed alive would block the write for ever.
        let watchdog = DispatchWorkItem { if process.isRunning { process.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + 120, execute: watchdog)
        defer { watchdog.cancel() }

        let writer = Writer(stdin.fileHandleForWriting)
        var refused = false
        do { try write(writer) } catch { refused = true }
        try? stdin.fileHandleForWriting.close()
        let out = stdout.fileHandleForReading.readDataToEndOfFile()
        let err = stderr.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return Run(
            status: process.terminationStatus,
            stdout: String(decoding: out, as: UTF8.self),
            stderr: String(decoding: err, as: UTF8.self),
            written: writer.written,
            refused: refused
        )
    }

    /// The writer here gives up at 96 MiB, so a tool with no bound fails this test instead of
    /// hanging it. A pipe holds a few chunks past what was read, hence the mebibyte of slack.
    func testAWriterThatNeverStopsFindsThePipeClosedAfterSixtyFourMebibytesAndTheLineStillPrints() throws {
        let run = try pipe(bytes: 96 * mebibyte, to: AgentPaths.bundledCLIURL, arguments: ["statusline"])

        XCTAssertTrue(run.refused, "the tool read \(run.written) bytes and waited for more")
        XCTAssertGreaterThanOrEqual(run.written, 63 * mebibyte)
        XCTAssertLessThanOrEqual(run.written, 65 * mebibyte)
        XCTAssertEqual(run.status, 0)
        XCTAssertTrue(run.stdout.hasPrefix("◐ 42% · resets in "), run.stdout)
        XCTAssertEqual(run.stdout.filter { $0 == "\n" }.count, 1, run.stdout)
    }

    /// 48 MiB is inside the drain bound, so the writer finishes; the tool's own peak, as
    /// `/usr/bin/time -l` reports it, stays far below what it was sent (about 8 MiB when this
    /// was written).
    func testWhatIsPipedInIsNotHeldInMemory() throws {
        let run = try pipe(
            bytes: 48 * mebibyte, to: URL(fileURLWithPath: "/usr/bin/time"),
            arguments: ["-l", AgentPaths.bundledCLIURL.path, "statusline"]
        )

        XCTAssertFalse(run.refused, "the writer lost the pipe at \(run.written) bytes")
        XCTAssertEqual(run.status, 0, run.stderr)
        let line = try XCTUnwrap(
            run.stderr.split(separator: "\n").first { $0.hasSuffix("maximum resident set size") }, run.stderr
        )
        let peak = try XCTUnwrap(line.split(separator: " ").first.flatMap { Int($0) }, String(line))
        XCTAssertLessThan(peak, 32 * mebibyte, "peak resident size \(peak) bytes")
    }

    /// The payload comes in three pieces a second apart, so the tool's reads come up short of
    /// what they ask for. Only an empty read is the end of the pipe.
    func testAPayloadThatArrivesInPiecesIsReadToItsEnd() throws {
        let payload = Data(StatusLineFixture.payload().utf8)
        let piece = payload.count / 3 + 1

        let run = try run(AgentPaths.bundledCLIURL, arguments: ["statusline", "--no-color"]) { writer in
            for start in stride(from: 0, to: payload.count, by: piece) {
                try writer.write(contentsOf: payload.subdata(in: start..<min(start + piece, payload.count)))
                Thread.sleep(forTimeInterval: 1)
            }
        }

        XCTAssertFalse(run.refused, "the tool closed the pipe before the last piece")
        XCTAssertEqual(run.status, 0)
        XCTAssertTrue(run.stdout.hasPrefix("Opus [####------] 42% · "), run.stdout)
    }
}
