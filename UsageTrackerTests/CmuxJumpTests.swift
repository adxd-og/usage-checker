import XCTest
@testable import Omelette

/// Jumping to a cmux tab: the two JSON-RPC lines, the address they are built from,
/// and the socket write itself against a real listener.
final class CmuxJumpTests: XCTestCase {
    private let workspace = UUID()
    private let surface = UUID()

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

    func testAMissingSocketPathFallsBackToCmuxsDefault() {
        XCTAssertEqual(
            SessionActivator.cmuxTarget(
                for: host(workspace: workspace.uuidString, surface: surface.uuidString, socket: nil)
            )?.socketPath,
            "/tmp/cmux.sock"
        )
        XCTAssertEqual(
            SessionActivator.cmuxTarget(
                for: host(workspace: workspace.uuidString, surface: surface.uuidString, socket: "")
            )?.socketPath,
            CmuxSocket.defaultPath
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
        let listener = try TestUnixListener()
        defer { listener.close() }

        XCTAssertTrue(CmuxSocket.send(lines: CmuxRPC.requests(workspace: workspace, surface: surface),
                                      to: listener.path))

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
        XCTAssertFalse(CmuxSocket.send(lines: ["{}"], to: "/tmp/omelette-no-such-cmux-\(UUID().uuidString).sock"))
    }

    func testNoLinesIsANoOp() {
        XCTAssertFalse(CmuxSocket.send(lines: [], to: CmuxSocket.defaultPath))
    }

    func testAnImpossiblySocketPathIsRefusedRatherThanTruncated() {
        // sun_path holds 103 bytes; a longer path would be silently cut and could
        // name someone else's socket.
        XCTAssertFalse(CmuxSocket.send(lines: ["{}"], to: "/tmp/" + String(repeating: "x", count: 200) + ".sock"))
    }
}

/// A one-shot AF_UNIX listener: accepts a single connection, reads until EOF and
/// hands the bytes back. The same POSIX shape `AgentEventServer` uses, small enough
/// to keep in the test that needs it.
private final class TestUnixListener: @unchecked Sendable {
    let path: String
    private let fd: Int32
    private let semaphore = DispatchSemaphore(value: 0)
    private var received = ""

    init() throws {
        path = FileManager.default.temporaryDirectory
            .appendingPathComponent("cmux-\(UUID().uuidString.prefix(8)).sock").path
        fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw NSError(domain: "TestUnixListener", code: Int(errno)) }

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
            Darwin.close(fd)
            throw NSError(domain: "TestUnixListener", code: Int(errno))
        }

        DispatchQueue.global().async { [self] in
            let client = accept(fd, nil, nil)
            guard client >= 0 else { semaphore.signal(); return }
            var buffer = [UInt8](repeating: 0, count: 4096)
            var text = ""
            while true {
                let count = read(client, &buffer, buffer.count)
                guard count > 0 else { break }
                text += String(decoding: buffer[0..<count], as: UTF8.self)
            }
            Darwin.close(client)
            received = text
            semaphore.signal()
        }
    }

    func wait(timeout: TimeInterval) -> String? {
        guard semaphore.wait(timeout: .now() + timeout) == .success else { return nil }
        return received
    }

    func close() {
        Darwin.close(fd)
        unlink(path)
    }
}
