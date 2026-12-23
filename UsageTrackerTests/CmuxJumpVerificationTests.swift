import XCTest
@testable import Omelette

/// Independent verification of spec 2026-12-23 features 4.5, F1 (and amendments A1–A5): the
/// click through `SessionActivator.jump`, and what the socket ladder does with the things
/// `CmuxJumpTests` and `CmuxVerificationTests` do not put in its way. Every socket is the
/// test's own, in its own temp directory. No session here has a pid or a bundle id, so no
/// app is brought forward.
final class CmuxJumpVerificationTests: XCTestCase {
    private var directory: URL!

    override func setUpWithError() throws {
        // A short name: a socket path holds 103 bytes, and the temp directory takes half.
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("cmuxv-\(UUID().uuidString.prefix(8))", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: directory)
    }

    private func socketPath(_ name: String) -> String {
        directory.appendingPathComponent(name, isDirectory: false).path
    }

    private func requests() -> [String] {
        CmuxRPC.requests(workspace: UUID(), surface: UUID())
    }

    private func session(socket: String, workspace: String, surface: String) -> AgentSession {
        var host = AgentHostInfo(pid: nil, bundleID: nil, tty: nil)
        host.cmuxWorkspace = workspace
        host.cmuxSurface = surface
        host.cmuxSocket = socket
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        return AgentSession(
            sessionID: "sess-1", source: .claude, projectName: "demo", cwd: nil, state: .done,
            stateSince: now, lastEventAt: now, startedAt: now, host: host
        )
    }

    // MARK: - The click

    /// The ids in lower case are UUIDs too. The stand-in answers late, so a jump that did not
    /// wait would be over first; a stand-in that is later than the app's budget is given up on,
    /// and then the whole budget has passed.
    @MainActor func testAClickAsksTheSocketItsShellNamedAndWaitsForTheAnswer() async throws {
        let workspace = UUID()
        let surface = UUID()
        let cmux = try CmuxStandIn(path: socketPath("cmux"), .answers(after: 0.2))
        defer { cmux.close() }
        let session = session(
            socket: cmux.path,
            workspace: workspace.uuidString.lowercased(),
            surface: surface.uuidString.lowercased()
        )

        let start = Date()
        let end: (landed: Bool, hadAnswered: Bool) = await withCheckedContinuation { continuation in
            SessionActivator.jump(to: session) { landed in
                continuation.resume(returning: (landed, cmux.hasAnswered))
            }
        }
        let elapsed = Date().timeIntervalSince(start)

        XCTAssertTrue(end.hadAnswered || elapsed > 0.45, "over after \(elapsed)s with no answer")
        XCTAssertFalse(end.landed, "no pid and no bundle id: nothing to bring forward")
        XCTAssertEqual(
            cmux.wait(timeout: 10),
            #"{"id":1,"method":"workspace.select","params":{"workspace_id":"\#(workspace.uuidString)"}}"# + "\n" +
            #"{"id":2,"method":"surface.focus","params":{"surface_id":"\#(surface.uuidString)"}}"# + "\n"
        )
    }

    /// "No reply within the existing timeout": the click's own budget, not one a test hands in.
    @MainActor func testAClickOnACmuxThatSaysNothingIsOverWithinTheAppsOwnTimeout() async throws {
        let cmux = try CmuxStandIn(path: socketPath("cmux"), .saysNothing)
        defer { cmux.close() }
        let session = session(socket: cmux.path, workspace: UUID().uuidString, surface: UUID().uuidString)

        let start = Date()
        let landed: Bool = await withCheckedContinuation { continuation in
            SessionActivator.jump(to: session) { continuation.resume(returning: $0) }
        }
        let elapsed = Date().timeIntervalSince(start)

        XCTAssertFalse(landed)
        XCTAssertGreaterThan(elapsed, 0.4, "the silent socket was asked and waited for")
        XCTAssertLessThan(elapsed, 5)
    }

    /// cmux's current default is under the account's home, asked for after the reported path.
    func testAClickLooksUnderTheAccountsHomeForCmuxsCurrentSocket() throws {
        let account = try XCTUnwrap(getpwuid(getuid()))
        let home = String(cString: account.pointee.pw_dir)
        let target = SessionActivator.CmuxTarget(workspace: UUID(), surface: UUID(), socketPath: nil)

        XCTAssertEqual(
            SessionActivator.cmuxRequest(for: target)?.paths,
            [home + "/.local/state/cmux/cmux.sock", "/tmp/cmux.sock"]
        )
    }

    // MARK: - The socket ladder

    /// What a cmux that restarted or crashed leaves at the reported path, and what else could
    /// be there: none of it takes the connection, so the next path is tried.
    func testSomethingThatTakesNoConnectionAtAnEarlierPathDoesNotEndTheSearch() throws {
        let file = socketPath("file")
        XCTAssertTrue(FileManager.default.createFile(atPath: file, contents: Data("x".utf8)))
        let folder = socketPath("folder")
        try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: false)
        let dangling = socketPath("dangling")
        try FileManager.default.createSymbolicLink(atPath: dangling, withDestinationPath: socketPath("gone"))
        let stale = socketPath("stale")
        Darwin.close(try CmuxStandIn.bound(stale))   // The file stays, nothing listens.
        let cmux = try CmuxStandIn(path: socketPath("cmux"), .answers(after: 0))
        defer { cmux.close() }
        let lines = requests()

        XCTAssertTrue(CmuxSocket.send(lines: lines, to: [file, folder, dangling, stale, cmux.path], timeout: 5))

        XCTAssertEqual(cmux.wait(timeout: 10), lines.map { $0 + "\n" }.joined())
    }

    /// `sun_path` holds 103 bytes. A longer path cut to fit would name somebody else's socket.
    func testAPathOf103BytesIsReachedAndALongerOneIsNotCutToIt() throws {
        let room = 103 - directory.path.utf8.count - 1
        try XCTSkipIf(room < 1, "the temp directory alone fills sun_path")
        let longest = socketPath(String(repeating: "s", count: room))
        XCTAssertEqual(longest.utf8.count, 103)
        let cmux = try CmuxStandIn(path: longest, .answers(after: 0))
        defer { cmux.close() }
        let lines = requests()

        XCTAssertFalse(CmuxSocket.send(lines: lines, to: [longest + "x"], timeout: 5))
        XCTAssertTrue(CmuxSocket.send(lines: lines, to: [longest], timeout: 5))

        XCTAssertEqual(cmux.wait(timeout: 10), lines.map { $0 + "\n" }.joined())
    }

    /// cmux turns a client away with a line and hangs up, possibly before the two requests are
    /// written. The write then meets a closed socket, which must be an error and not a signal.
    func testACmuxThatHangsUpBeforeTheRequestsAreWrittenIsNotASelectedTab() throws {
        let cmux = try CmuxStandIn(path: socketPath("cmux"), .refusesAndHangsUpAtOnce)
        defer { cmux.close() }

        let selected = CmuxSocket.send(
            lines: requests(), to: [cmux.path], timeout: 5,
            peerUID: { _ in
                // Between the connection and the write: hold the write until the peer has gone.
                cmux.waitUntilHungUp()
                return geteuid()
            }
        )

        XCTAssertFalse(selected)
    }

    /// Bytes that never make a line are no reply: they do not push the deadline back.
    func testAnAnswerThatTricklesWithoutEndingIsGivenUpAtTheTimeout() throws {
        let cmux = try CmuxStandIn(path: socketPath("cmux"), .trickles)
        defer { cmux.close() }

        let start = Date()
        let selected = CmuxSocket.send(lines: requests(), to: [cmux.path], timeout: 0.5)
        let elapsed = Date().timeIntervalSince(start)

        XCTAssertFalse(selected)
        XCTAssertLessThan(elapsed, 5, "the peer trickles for 8 s")
    }
}

/// A stand-in for cmux that takes one connection and does with it what its script says.
private final class CmuxStandIn: @unchecked Sendable {
    enum Script: Sendable {
        /// Reads the two requests, waits, answers both.
        case answers(after: TimeInterval)
        case saysNothing
        /// Reads the two requests, then sends a byte every 100 ms for 8 s, never a newline.
        case trickles
        /// Sends cmux's refusal and closes without reading.
        case refusesAndHangsUpAtOnce
    }

    let path: String
    private let listener: Int32
    private let finished = DispatchSemaphore(value: 0)
    private let hungUp = DispatchSemaphore(value: 0)
    private let lock = NSLock()
    private var text = ""
    private var answered = false

    init(path: String, _ script: Script) throws {
        self.path = path
        listener = try Self.bound(path)
        guard listen(listener, 4) == 0 else {
            let code = Int(errno)
            Darwin.close(listener)
            throw NSError(domain: "CmuxStandIn", code: code)
        }
        DispatchQueue.global(qos: .userInitiated).async { [self] in
            let client = accept(listener, nil, nil)
            if client >= 0 { serve(client, script) }
            finished.signal()
        }
    }

    /// A socket file at `path` with a bound descriptor behind it, the caller's to close.
    static func bound(_ path: String) throws -> Int32 {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw NSError(domain: "CmuxStandIn", code: Int(errno)) }
        // On the listener, for the accepted socket to inherit: a client that has gone must
        // not raise SIGPIPE in the test host from this side.
        var one: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        address.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        let capacity = MemoryLayout.size(ofValue: address.sun_path)
        withUnsafeMutablePointer(to: &address.sun_path) { tuple in
            tuple.withMemoryRebound(to: CChar.self, capacity: capacity) { buffer in
                _ = path.withCString { strlcpy(buffer, $0, capacity) }
            }
        }
        let result = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard result == 0 else {
            let code = Int(errno)
            Darwin.close(fd)
            throw NSError(domain: "CmuxStandIn", code: code)
        }
        return fd
    }

    var hasAnswered: Bool {
        lock.lock()
        defer { lock.unlock() }
        return answered
    }

    /// What the client sent, once the connection is over; nil when it is not over in time.
    func wait(timeout: TimeInterval) -> String? {
        guard finished.wait(timeout: .now() + timeout) == .success else { return nil }
        lock.lock()
        defer { lock.unlock() }
        return text
    }

    func waitUntilHungUp() {
        _ = hungUp.wait(timeout: .now() + 3)
    }

    func close() {
        Darwin.close(listener)
        unlink(path)
    }

    private func serve(_ client: Int32, _ script: Script) {
        if case .refusesAndHangsUpAtOnce = script {
            _ = send("ERROR: Access denied - only processes started inside cmux can connect\n", to: client)
            Darwin.close(client)
            hungUp.signal()
            return
        }
        defer { Darwin.close(client) }
        var buffer = [UInt8](repeating: 0, count: 4096)
        var received = ""
        while received.components(separatedBy: "\n").count < 3 {
            let count = read(client, &buffer, buffer.count)
            guard count > 0 else { record(received); return }
            received += String(decoding: buffer[0..<count], as: UTF8.self)
        }
        record(received)
        switch script {
        case .answers(let delay):
            Thread.sleep(forTimeInterval: delay)
            lock.lock()
            answered = true
            lock.unlock()
            _ = send(
                #"{"id":1,"ok":true,"result":{}}"# + "\n" + #"{"id":2,"ok":true,"result":{}}"# + "\n",
                to: client
            )
        case .trickles:
            for _ in 0..<80 {
                guard send("x", to: client) else { break }
                Thread.sleep(forTimeInterval: 0.1)
            }
        case .saysNothing, .refusesAndHangsUpAtOnce:
            break
        }
        // Until the client closes; anything more it sends is kept.
        while true {
            let count = read(client, &buffer, buffer.count)
            guard count > 0 else { return }
            received += String(decoding: buffer[0..<count], as: UTF8.self)
            record(received)
        }
    }

    private func record(_ received: String) {
        lock.lock()
        text = received
        lock.unlock()
    }

    private func send(_ string: String, to client: Int32) -> Bool {
        let bytes = Array(string.utf8)
        return write(client, bytes, bytes.count) == bytes.count
    }
}
