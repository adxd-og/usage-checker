import XCTest
@testable import Omelette

/// Jumping to a cmux tab: the two JSON-RPC lines, the address they are built from,
/// and the socket itself against a stand-in for cmux.
final class CmuxJumpTests: XCTestCase {
    private let workspace = UUID()
    private let surface = UUID()
    private var directory: URL!

    override func setUpWithError() throws {
        // A short name: a socket path holds 103 bytes, and the temp directory takes half.
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("cmux-\(UUID().uuidString.prefix(8))", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: directory)
    }

    private func socketPath(_ name: String) -> String {
        directory.appendingPathComponent(name + ".sock", isDirectory: false).path
    }

    // MARK: - CmuxRPC

    func testTheTwoRequestsAreTheOnesCmuxAnswers() throws {
        let workspace = try XCTUnwrap(UUID(uuidString: "0F9A2B6C-3D41-4E57-8A90-B1C2D3E4F506"))
        let surface = try XCTUnwrap(UUID(uuidString: "7C1D5E20-9B64-4F3A-A2D8-60E1F7B3C948"))
        XCTAssertEqual(
            CmuxRPC.requests(workspace: workspace, surface: surface),
            [
                #"{"id":1,"method":"workspace.select","params":{"workspace_id":"0F9A2B6C-3D41-4E57-8A90-B1C2D3E4F506"}}"#,
                #"{"id":2,"method":"surface.focus","params":{"surface_id":"7C1D5E20-9B64-4F3A-A2D8-60E1F7B3C948"}}"#,
            ]
        )
    }

    func testTheWorkspaceIsSelectedBeforeTheSurfaceIsFocused() {
        let lines = CmuxRPC.requests(workspace: workspace, surface: surface)
        XCTAssertTrue(lines[0].contains("workspace.select"))
        XCTAssertTrue(lines[1].contains("surface.focus"))
        XCTAssertTrue(lines[0].contains(#""id":1"#))
        XCTAssertTrue(lines[1].contains(#""id":2"#))
    }

    func testOnlyAReplyThatSaysOKIsAccepted() {
        XCTAssertTrue(CmuxRPC.isAccepted(#"{"result":{"surface_ref":"surface:3"},"ok":true,"id":2}"#))
        for reply in [
            #"{"error":{"code":"invalid_params","message":"Missing or invalid surface_id"},"ok":false,"id":2}"#,
            "ERROR: Access denied - only processes started inside cmux can connect",
            #"{"id":2}"#, "[]", "", #"{"ok":tr"#,
        ] {
            XCTAssertFalse(CmuxRPC.isAccepted(reply), reply)
        }
    }

    // MARK: - SessionActivator.cmuxTarget

    private func host(workspace: String?, surface: String?, socket: String?) -> AgentHostInfo {
        AgentHostInfo(pid: 900, bundleID: "com.cmuxterm.app", tty: nil,
                      cmuxWorkspace: workspace, cmuxSurface: surface, cmuxSocket: socket)
    }

    func testAFullAddressIsACmuxTarget() {
        XCTAssertEqual(
            SessionActivator.cmuxTarget(
                for: host(workspace: workspace.uuidString, surface: surface.uuidString, socket: "/tmp/x.sock")
            ),
            SessionActivator.CmuxTarget(workspace: workspace, surface: surface, socketPath: "/tmp/x.sock")
        )
    }

    func testAMissingOrEmptySocketPathIsNoneReported() throws {
        for socket in [nil, ""] {
            let target = try XCTUnwrap(SessionActivator.cmuxTarget(
                for: host(workspace: workspace.uuidString, surface: surface.uuidString, socket: socket)
            ))
            XCTAssertNil(target.socketPath)
        }
    }

    /// The shell's own socket first, then cmux's default since it left /tmp, then the one before.
    func testTheSocketIsLookedForInThreePlacesInOrder() {
        let home = URL(fileURLWithPath: "/tmp/home", isDirectory: true)
        XCTAssertEqual(
            CmuxSocket.paths(reported: "/tmp/x.sock", home: home),
            ["/tmp/x.sock", "/tmp/home/.local/state/cmux/cmux.sock", "/tmp/cmux.sock"]
        )
        XCTAssertEqual(
            CmuxSocket.paths(reported: nil, home: home),
            ["/tmp/home/.local/state/cmux/cmux.sock", "/tmp/cmux.sock"]
        )
    }

    /// What a click on a cmux session sends, and where it looks for cmux.
    func testAClickAsksForItsTabInEachOfCmuxsPlaces() {
        let target = SessionActivator.cmuxTarget(
            for: host(workspace: workspace.uuidString, surface: surface.uuidString, socket: "/tmp/x.sock")
        )
        XCTAssertEqual(
            SessionActivator.cmuxRequest(for: target, home: URL(fileURLWithPath: "/tmp/home", isDirectory: true)),
            SessionActivator.CmuxRequest(
                lines: [
                    #"{"id":1,"method":"workspace.select","params":{"workspace_id":"\#(workspace.uuidString)"}}"#,
                    #"{"id":2,"method":"surface.focus","params":{"surface_id":"\#(surface.uuidString)"}}"#,
                ],
                paths: ["/tmp/x.sock", "/tmp/home/.local/state/cmux/cmux.sock", "/tmp/cmux.sock"]
            )
        )
    }

    func testHalfAnAddressIsNoTarget() {
        XCTAssertNil(SessionActivator.cmuxTarget(for: host(workspace: workspace.uuidString, surface: nil, socket: nil)))
        XCTAssertNil(SessionActivator.cmuxTarget(for: host(workspace: nil, surface: surface.uuidString, socket: nil)))
        XCTAssertNil(SessionActivator.cmuxTarget(for: host(workspace: "", surface: surface.uuidString, socket: nil)))
    }

    func testANormalTerminalIsNeverACmuxTarget() {
        XCTAssertNil(SessionActivator.cmuxTarget(
            for: AgentHostInfo(pid: 4242, bundleID: "com.googlecode.iterm2", tty: "/dev/ttys004")
        ))
        XCTAssertNil(SessionActivator.cmuxTarget(for: .none))
    }

    /// cmux exports both ids as UUIDs. Anything else in the variable is no address, and
    /// nothing of it reaches the socket.
    func testAnIDThatIsNotAUUIDIsNotSent() {
        let valid = UUID().uuidString
        for id in ["ws-7", "workspace:2", "", valid + "\n", valid + "\"}}", " " + valid, "{" + valid + "}"] {
            XCTAssertNil(SessionActivator.cmuxTarget(for: host(workspace: id, surface: valid, socket: nil)), id)
            XCTAssertNil(SessionActivator.cmuxTarget(for: host(workspace: valid, surface: id, socket: nil)), id)
        }
    }

    /// A malformed id takes the request away and not the route: cmux is looked for by its pid
    /// and then by its bundle id, so one that was restarted since the event is still found.
    func testAMalformedIDDoesNotTakeTheSessionFromCmux() {
        let valid = UUID().uuidString
        for (workspace, surface) in [("ws-7", valid), (valid, "sf-3"), ("ws-7", "sf-3")] {
            var inTmux = host(workspace: workspace, surface: surface, socket: nil)
            inTmux.tmuxSocket = "/private/tmp/tmux-501/default"
            inTmux.tmuxPane = "%3"
            for session in [host(workspace: workspace, surface: surface, socket: nil), inTmux] {
                guard case .cmux = SessionActivator.route(for: session, tmuxBinaryExists: { _ in true }) else {
                    XCTFail("\(workspace) \(surface) \(session.tmuxPane ?? "no tmux")")
                    continue
                }
            }
        }
        let halves: [(String?, String?)] = [(valid, nil), (nil, valid), ("", valid)]
        for (workspace, surface) in halves {
            XCTAssertEqual(
                SessionActivator.route(for: host(workspace: workspace, surface: surface, socket: nil)),
                .process(pid: 900),
                "half an address is no cmux session"
            )
        }
    }

    // MARK: - CmuxSocket, against a real listener

    func testBothLinesReachAListeningSocket() throws {
        let listener = try FakeCmux(path: socketPath("cmux"))
        defer { listener.close() }

        XCTAssertTrue(CmuxSocket.send(lines: CmuxRPC.requests(workspace: workspace, surface: surface),
                                      to: [listener.path], timeout: 5))

        let received = try XCTUnwrap(listener.wait(timeout: 2))
        XCTAssertEqual(
            received,
            #"{"id":1,"method":"workspace.select","params":{"workspace_id":"\#(workspace.uuidString)"}}"# + "\n" +
            #"{"id":2,"method":"surface.focus","params":{"surface_id":"\#(surface.uuidString)"}}"# + "\n",
            "newline-delimited, in order, one write"
        )
    }

    func testNothingListeningIsNotAnError() {
        // cmux not running is the normal case for everyone who does not use it.
        XCTAssertFalse(CmuxSocket.send(lines: ["{}"], to: [socketPath("nobody"), socketPath("nobody-else")]))
    }

    func testTheNextPathIsTriedWhenNothingListensAtTheFirst() throws {
        let cmux = try FakeCmux(path: socketPath("cmux"))
        defer { cmux.close() }
        let lines = CmuxRPC.requests(workspace: workspace, surface: surface)

        XCTAssertTrue(CmuxSocket.send(lines: lines, to: [socketPath("nobody"), cmux.path], timeout: 5))

        XCTAssertEqual(cmux.wait(timeout: 2), lines.map { $0 + "\n" }.joined())
    }

    /// `/tmp/cmux.sock` is a path any account of the Mac can listen on. A socket of another
    /// user, or of one the kernel does not name, is told nothing, and the next path is tried.
    func testASocketOfAnotherUserIsPassedOverAndToldNothing() throws {
        let other = try FakeCmux(path: socketPath("other"))
        defer { other.close() }
        let unnamed = try FakeCmux(path: socketPath("unnamed"))
        defer { unnamed.close() }
        let cmux = try FakeCmux(path: socketPath("cmux"))
        defer { cmux.close() }
        let lines = CmuxRPC.requests(workspace: workspace, surface: surface)
        var peers: [uid_t?] = [geteuid() + 1, nil, geteuid()]

        let sent = CmuxSocket.send(
            lines: lines, to: [other.path, unnamed.path, cmux.path], timeout: 5,
            peerUID: { _ in peers.removeFirst() }
        )

        XCTAssertTrue(sent)
        XCTAssertEqual(other.wait(timeout: 2), "", "connected, and nothing was written")
        XCTAssertEqual(unnamed.wait(timeout: 2), "", "connected, and nothing was written")
        XCTAssertEqual(cmux.wait(timeout: 2), lines.map { $0 + "\n" }.joined())
    }

    /// What takes the connection as the same user is cmux, also when it refuses: nobody else
    /// is asked.
    func testTheFirstPathThatTakesTheConnectionIsTheOnlyOneAsked() throws {
        let first = try FakeCmux(
            path: socketPath("first"),
            answers: ["ERROR: Access denied - only processes started inside cmux can connect\n"],
            hangsUp: true
        )
        defer { first.close() }
        let second = try FakeCmux(path: socketPath("second"))
        defer { second.close() }

        _ = CmuxSocket.send(
            lines: CmuxRPC.requests(workspace: workspace, surface: surface), to: [first.path, second.path]
        )

        XCTAssertNotNil(first.wait(timeout: 2))
        XCTAssertNil(second.wait(timeout: 0.2))
    }

    private static let accessDenied = "ERROR: Access denied - only processes started inside cmux can connect\n"
    private static let workspaceNotFound =
        #"{"id":1,"ok":false,"error":{"code":"not_found","message":"Workspace not found"}}"# + "\n"
    private static let surfaceNotFound =
        #"{"id":2,"ok":false,"error":{"code":"not_found","message":"Surface not found"}}"# + "\n"

    /// What the two requests come to at a cmux that gives these answers.
    private func outcome(answers: [String], hangsUp: Bool = false) throws -> Bool {
        let cmux = try FakeCmux(path: socketPath("cmux"), answers: answers, hangsUp: hangsUp)
        defer { cmux.close() }
        return CmuxSocket.send(
            lines: CmuxRPC.requests(workspace: workspace, surface: surface), to: [cmux.path], timeout: 5
        )
    }

    func testAnErrorReplyIsNotASelectedTab() throws {
        XCTAssertFalse(try outcome(answers: [FakeCmux.selected, Self.surfaceNotFound]))
    }

    /// The tab was moved and its old workspace closed: cmux still finds the surface.
    func testAWorkspaceThatIsGoneDoesNotKeepTheTabFromBeingSelected() throws {
        XCTAssertTrue(try outcome(answers: [Self.workspaceNotFound, FakeCmux.focused]))
    }

    /// The default of cmux's Socket Control Mode. The refusal ends the wait; the timeout,
    /// 5 s here, does not have to.
    func testARefusalIsNotASelectedTabAndIsNotWaitedOut() throws {
        let start = Date()
        XCTAssertFalse(try outcome(answers: [Self.accessDenied], hangsUp: true))
        XCTAssertLessThan(Date().timeIntervalSince(start), 4)
    }

    func testAnAnswerIsALineHoweverItArrives() throws {
        let first = FakeCmux.selected + String(FakeCmux.focused.prefix(10))
        let second = String(FakeCmux.focused.dropFirst(10))
        XCTAssertTrue(try outcome(answers: [first, second]))
    }

    /// Something else of the user's may listen where cmux did.
    func testAnAnswerWithoutAnEndIsGivenUpOn() throws {
        let start = Date()
        XCTAssertFalse(try outcome(answers: [String(repeating: "x", count: 100_000)]))
        XCTAssertLessThan(Date().timeIntervalSince(start), 4)
    }

    /// cmux answers from its own main thread; ours is not held meanwhile. This stand-in
    /// answers only once our main thread has run something, so a jump that sat on the main
    /// actor would wait for an answer that cannot come.
    @MainActor func testTheMainActorIsFreeWhileCmuxAnswers() async throws {
        let cmux = try FakeCmux(path: socketPath("cmux"), beforeAnswering: { DispatchQueue.main.sync {} })
        defer { cmux.close() }

        let selected = await CmuxSocket.ask(
            CmuxRPC.requests(workspace: workspace, surface: surface), at: [cmux.path], timeout: 5
        )

        XCTAssertTrue(selected)
    }

    /// An error, silence and a socket of another user end alike: the tab is asked for first,
    /// then cmux comes forward.
    @MainActor func testCmuxComesForwardWhateverItsSocketSays() async throws {
        let erring = try FakeCmux(path: socketPath("erring"), answers: [FakeCmux.selected, Self.surfaceNotFound])
        defer { erring.close() }
        let silent = try FakeCmux(path: socketPath("silent"), answers: [])
        defer { silent.close() }
        let foreign = try FakeCmux(path: socketPath("foreign"))
        defer { foreign.close() }
        let app = AgentHostInfo(pid: 900, bundleID: "com.cmuxterm.app", tty: nil)
        let ends: [(name: String, path: String, timeout: TimeInterval, peer: uid_t)] = [
            ("an error reply", erring.path, 5, geteuid()),
            ("no reply", silent.path, 0.3, geteuid()),
            ("another user's socket", foreign.path, 5, geteuid() + 1),
        ]

        for end in ends {
            var steps: [String] = []
            let brought: AgentHostInfo? = await SessionActivator.bringCmuxForward(
                SessionActivator.CmuxRequest(
                    lines: CmuxRPC.requests(workspace: workspace, surface: surface), paths: [end.path]
                ),
                ask: { request in
                    let selected = CmuxSocket.send(
                        lines: request.lines, to: request.paths, timeout: end.timeout, peerUID: { _ in end.peer }
                    )
                    steps.append(selected ? "tab selected" : "tab not selected")
                    return selected
                },
                activate: { _ in
                    steps.append("cmux forward")
                    return app
                }
            )
            XCTAssertEqual(steps, ["tab not selected", "cmux forward"], end.name)
            XCTAssertEqual(brought, app, end.name)
        }
    }

    @MainActor func testASessionWithAMalformedIDBringsCmuxForwardWithoutAskingIt() async {
        let target = SessionActivator.cmuxTarget(
            for: host(workspace: "ws-7", surface: surface.uuidString, socket: nil)
        )
        let app = AgentHostInfo(pid: 900, bundleID: "com.cmuxterm.app", tty: nil)
        var steps: [String] = []

        let brought: AgentHostInfo? = await SessionActivator.bringCmuxForward(
            SessionActivator.cmuxRequest(for: target),
            ask: { _ in
                steps.append("asked")
                return true
            },
            activate: { _ in
                steps.append("cmux forward")
                return app
            }
        )

        XCTAssertEqual(steps, ["cmux forward"])
        XCTAssertEqual(brought, app)
    }

    /// UX pass 2026-12-23 § U1, O25: the row says when cmux came forward without the tab.
    @MainActor func testTheActivationHearsWhetherCmuxSelectedTheTab() async {
        let request = SessionActivator.CmuxRequest(lines: [], paths: [])
        for selected in [true, false] {
            let heard = await SessionActivator.bringCmuxForward(
                request, ask: { _ in selected }, activate: { tabSelected in tabSelected }
            )
            XCTAssertEqual(heard, selected)
        }
        let unasked = await SessionActivator.bringCmuxForward(
            nil, ask: { _ in true }, activate: { tabSelected in tabSelected }
        )
        XCTAssertFalse(unasked, "nothing was asked, so no tab was selected")
    }

    func testNoLinesIsANoOp() {
        XCTAssertFalse(CmuxSocket.send(lines: [], to: [socketPath("nobody")]))
    }

    func testAnImpossiblySocketPathIsRefusedRatherThanTruncated() {
        // sun_path holds 103 bytes; a longer path would be silently cut and could
        // name someone else's socket.
        XCTAssertFalse(CmuxSocket.send(lines: ["{}"], to: [socketPath(String(repeating: "x", count: 200))]))
    }
}

/// Stands in for cmux on a socket in the test's own directory. It takes one connection,
/// reads it by line and writes `answers[n]` after the n-th line, raw: the newline that ends
/// an answer is the test's to give. With `hangsUp` it closes after its last answer, as cmux
/// does to a client it refuses; otherwise it reads until the client closes.
private final class FakeCmux: @unchecked Sendable {
    /// What cmux answers when a request went through. Its encoder sorts nothing, so the
    /// keys come in any order.
    static let selected = #"{"result":{"workspace_ref":"workspace:1"},"ok":true,"id":1}"# + "\n"
    static let focused = #"{"ok":true,"id":2,"result":{"surface_ref":"surface:1"}}"# + "\n"

    let path: String
    private let fd: Int32
    private let finished = DispatchSemaphore(value: 0)
    private var received = ""

    init(
        path: String,
        answers: [String] = [FakeCmux.selected, FakeCmux.focused],
        hangsUp: Bool = false,
        beforeAnswering: @escaping @Sendable () -> Void = {}
    ) throws {
        self.path = path
        fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw NSError(domain: "FakeCmux", code: Int(errno)) }
        // On the listener, for the accepted socket to inherit: set on that one it fails once
        // the client has gone, and the next answer is a SIGPIPE that ends the test host.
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
        let bound = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard bound == 0, listen(fd, 4) == 0 else {
            let code = Int(errno)
            Darwin.close(fd)
            throw NSError(domain: "FakeCmux", code: code)
        }

        DispatchQueue.global().async { [self] in
            let client = accept(fd, nil, nil)
            if client >= 0 {
                received = Self.serve(client, answers: answers, hangsUp: hangsUp, beforeAnswering: beforeAnswering)
                Darwin.close(client)
            }
            finished.signal()
        }
    }

    /// Everything the client sent.
    private static func serve(
        _ client: Int32, answers: [String], hangsUp: Bool, beforeAnswering: () -> Void
    ) -> String {
        var buffer = [UInt8](repeating: 0, count: 4096)
        var text = ""
        var answered = 0
        while true {
            let count = read(client, &buffer, buffer.count)
            guard count > 0 else { return text }
            text += String(decoding: buffer[0..<count], as: UTF8.self)
            let lines = text.components(separatedBy: "\n").count - 1
            while answered < min(lines, answers.count) {
                beforeAnswering()
                let bytes = Array(answers[answered].utf8)
                _ = write(client, bytes, bytes.count)
                answered += 1
            }
            if hangsUp, answered == answers.count { return text }
        }
    }

    /// What the client sent, once it has closed or been hung up on; nil when neither
    /// happened in time.
    func wait(timeout: TimeInterval) -> String? {
        guard finished.wait(timeout: .now() + timeout) == .success else { return nil }
        return received
    }

    func close() {
        Darwin.close(fd)
        unlink(path)
    }
}
