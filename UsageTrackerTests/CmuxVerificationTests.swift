import XCTest
@testable import Omelette

/// Independent verification of cmux end to end: partial environments on the wire
/// (the executor's `OmeletteHookEndToEndTests` only tries "all three set" and "none
/// set"), the decoder's byte-for-byte pass-through of what the wire actually says, and
/// `CmuxSocket.send`'s timing guarantees against a socket, not just its boolean result.
final class CmuxVerificationTests: XCTestCase {
    // MARK: - Decoder: an explicit empty string is not the same as an absent key

    func testAnExplicitEmptyCmuxWorkspaceDecodesAsEmptyNotNil() throws {
        // HostProcess.nonEmpty is what turns "" into an absent key on the *write* side;
        // the decoder itself must not silently repeat that filtering, or a future
        // sender that does emit an empty string would have it swallowed invisibly.
        let host = #"{"pid":900,"bundle_id":"com.cmuxterm.app","tty":null,"cmux_workspace":"","cmux_surface":"7C1D5E20-9B64-4F3A-A2D8-60E1F7B3C948","cmux_socket":"/tmp/cmux.sock"}"#
        let event = try AgentEventDecoder.decode(AgentFixture.envelope(payload: #"{"hook_event_name":"Stop","session_id":"sess-1"}"#, host: host))
        XCTAssertEqual(event.host.cmuxWorkspace, "")
        // And SessionActivator.cmuxTarget is where that empty string is finally
        // rejected — confirming the two layers really do divide the work as designed.
        XCTAssertNil(SessionActivator.cmuxTarget(for: event.host))
    }

    // MARK: - CmuxSocket: timing, not just the boolean

    /// A 5 s timeout, so riding it out is told apart from a loaded machine's slow syscall.
    func testAMissingSocketPathFailsWithoutWaitingOutTheTimeout() {
        let start = Date()
        let nobody = FileManager.default.temporaryDirectory
            .appendingPathComponent("cmux-verify-none-\(UUID().uuidString.prefix(8)).sock").path
        let sent = CmuxSocket.send(lines: ["{}"], to: [nobody], timeout: 5)
        let elapsed = Date().timeIntervalSince(start)
        XCTAssertFalse(sent)
        XCTAssertLessThan(elapsed, 4, "a socket that isn't there must fail at once, not ride out the timeout")
    }

    func testALoopbackConnectionRefusedFailsWithoutWaitingOutTheTimeout() throws {
        // A stale socket file with nothing listening behind it: connect() itself
        // returns ECONNREFUSED synchronously — this must not be confused with the
        // EINPROGRESS/poll path that a full backlog would take.
        let path = FileManager.default.temporaryDirectory
            .appendingPathComponent("cmux-verify-stale-\(UUID().uuidString.prefix(8)).sock").path
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        XCTAssertGreaterThanOrEqual(fd, 0)
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        address.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        let capacity = MemoryLayout.size(ofValue: address.sun_path)
        withUnsafeMutablePointer(to: &address.sun_path) { tuple in
            tuple.withMemoryRebound(to: CChar.self, capacity: capacity) { buffer in
                _ = path.withCString { strlcpy(buffer, $0, capacity) }
            }
        }
        _ = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        Darwin.close(fd)   // Bound and immediately closed: the path exists, nothing listens.
        defer { unlink(path) }

        let start = Date()
        let sent = CmuxSocket.send(lines: ["{}"], to: [path], timeout: 5)
        let elapsed = Date().timeIntervalSince(start)
        XCTAssertFalse(sent)
        XCTAssertLessThan(elapsed, 4, "a refused connection must not wait out the timeout: \(elapsed)s")
    }

    func testALoopbackListenerThatNeverReadsStillSeesTheWriteSucceedWithoutWaitingOutTheTimeout() throws {
        // "The listener that never reads" from the spec's attack list: a small
        // newline-delimited payload fits in the kernel's socket send buffer, so
        // `send` must complete well before the timeout even though nothing on
        // the other end ever calls read().
        let listener = try NonReadingUnixListener()
        defer { listener.close() }

        let start = Date()
        let sent = CmuxSocket.send(lines: CmuxRPC.requests(workspace: UUID(), surface: UUID()), to: [listener.path], timeout: 5)
        let elapsed = Date().timeIntervalSince(start)

        XCTAssertTrue(sent)
        XCTAssertLessThan(elapsed, 4, "a two-line payload must fit in the send buffer without blocking on a reader: \(elapsed)s")
    }
}

/// Accepts one connection and holds it open without ever reading from it — the
/// counterpart to `CmuxJumpTests`' `FakeCmux`, which reads and answers. Same POSIX
/// shape, deliberately smaller (no need to collect bytes).
private final class NonReadingUnixListener: @unchecked Sendable {
    let path: String
    private let fd: Int32
    private var clientFD: Int32 = -1

    init() throws {
        path = FileManager.default.temporaryDirectory
            .appendingPathComponent("cmux-verify-\(UUID().uuidString.prefix(8)).sock").path
        fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw NSError(domain: "NonReadingUnixListener", code: Int(errno)) }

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
            throw NSError(domain: "NonReadingUnixListener", code: Int(errno))
        }

        // Fired off in the background and never awaited here: a Unix-domain
        // `connect()` succeeds once the peer is queued in the listen backlog, before
        // anyone calls `accept()` — so the test's `send()` must not need this to have
        // run first. It exists only so the connection is drained off the backlog
        // instead of sitting there for the length of the test.
        DispatchQueue.global().async { [self] in
            clientFD = accept(fd, nil, nil)
            // Deliberately never read(): the connection is just held open.
        }
    }

    func close() {
        if clientFD >= 0 { Darwin.close(clientFD) }
        Darwin.close(fd)
        unlink(path)
    }
}
