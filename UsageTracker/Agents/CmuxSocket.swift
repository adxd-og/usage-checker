import Foundation

/// Connect → write the lines → read an answer to each → close. Everything about this is
/// best effort: cmux not running is the normal case for almost everyone, and a jump that
/// half worked (the app is in front, the tab is not) is still most of the value. Nothing
/// here throws and nothing reaches the UI.
///
/// The answers are waited for because cmux writes each one before it reads the next
/// request, and drops a client it cannot write to: one that left right after its two
/// lines could lose the second.
///
/// Same POSIX shape as the helper's `SocketClient`, deliberately duplicated: that file
/// lives in the `OmeletteHook` target, which shares no sources with the app.
enum CmuxSocket {
    /// cmux's default before its socket moved out of /tmp.
    static let legacyPath = "/tmp/cmux.sock"
    /// The budget for all of it: the paths, the write and the answers. cmux comes forward
    /// only after this, so a click never waits longer than that for a cmux that is stuck.
    static let timeout: TimeInterval = 0.5
    /// An answer is a few hundred bytes. More than this before the last newline is not cmux.
    static let replyLimit = 64 * 1024

    /// Where to look for cmux, in order: the socket it named to its shell in
    /// `CMUX_SOCKET_PATH`, the release build's default, the default before that. cmux takes
    /// the home directory from the account and not from `HOME`; so does
    /// `homeDirectoryForCurrentUser`.
    static func paths(
        reported: String?,
        home: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> [String] {
        [
            reported,
            home.appendingPathComponent(".local/state/cmux/cmux.sock", isDirectory: false).path,
            legacyPath,
        ].compactMap { $0 }
    }

    /// `send` off the main actor: cmux carries the requests out on its own main thread, and
    /// a click must not stand still on ours until it has.
    static func ask(
        _ lines: [String], at paths: [String], timeout: TimeInterval = CmuxSocket.timeout
    ) async -> Bool {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                continuation.resume(returning: send(lines: lines, to: paths, timeout: timeout))
            }
        }
    }

    /// Writes the lines to the first of `paths` where this user listens, and reads the answers.
    /// That one is cmux: the paths after it are not asked, whatever it says. True when cmux
    /// accepted the last line. For a jump that is `surface.focus`, which finds the tab by
    /// itself: a `workspace.select` that failed before it takes nothing away. `peerUID` is a
    /// parameter for the tests, as in `AgentEventServer`.
    static func send(
        lines: [String], to paths: [String], timeout: TimeInterval = CmuxSocket.timeout,
        peerUID: (Int32) -> uid_t? = AgentEventServer.localPeerUID
    ) -> Bool {
        guard !lines.isEmpty else { return false }
        let deadline = Date().addingTimeInterval(timeout)
        guard let fd = connection(toFirstOf: paths, until: deadline, peerUID: peerUID) else { return false }
        defer { close(fd) }
        guard writeAll(fd, Data(lines.map { $0 + "\n" }.joined().utf8), until: deadline),
              let last = readLines(fd, count: lines.count, until: deadline)?.last
        else { return false }
        return CmuxRPC.isAccepted(last)
    }

    /// Any account of the Mac can listen at `legacyPath`, so a connection is used only when the
    /// process behind it runs as this user. Any other, and one the kernel does not name, is
    /// closed with nothing written, and the next path is tried.
    private static func connection(
        toFirstOf paths: [String], until deadline: Date, peerUID: (Int32) -> uid_t?
    ) -> Int32? {
        for path in paths {
            guard let fd = connection(to: path, until: deadline) else { continue }
            if peerUID(fd) == geteuid() { return fd }
            close(fd)
        }
        return nil
    }

    /// A connected, non-blocking socket, the caller's to close.
    private static func connection(to path: String, until deadline: Date) -> Int32? {
        var address = sockaddr_un()
        let capacity = MemoryLayout.size(ofValue: address.sun_path)   // 104, including the NUL
        guard path.utf8.count < capacity else { return nil }

        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return nil }
        var isConnected = false
        defer { if !isConnected { close(fd) } }
        var one: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))
        _ = fcntl(fd, F_SETFL, O_NONBLOCK)

        address.sun_family = sa_family_t(AF_UNIX)
        address.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        withUnsafeMutablePointer(to: &address.sun_path) { tuple in
            tuple.withMemoryRebound(to: CChar.self, capacity: capacity) { buffer in
                _ = path.withCString { strlcpy(buffer, $0, capacity) }
            }
        }

        let result = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        if result != 0 {
            // Unix sockets connect synchronously unless the backlog is full (EINPROGRESS).
            guard errno == EINPROGRESS, wait(fd, for: POLLOUT, until: deadline) else { return nil }
            var error: Int32 = 0
            var length = socklen_t(MemoryLayout<Int32>.size)
            guard getsockopt(fd, SOL_SOCKET, SO_ERROR, &error, &length) == 0, error == 0 else { return nil }
        }
        isConnected = true
        return fd
    }

    private static func writeAll(_ fd: Int32, _ data: Data, until deadline: Date) -> Bool {
        var offset = 0
        while offset < data.count {
            guard wait(fd, for: POLLOUT, until: deadline) else { return false }
            let written = data.withUnsafeBytes { raw -> Int in
                guard let base = raw.baseAddress else { return -1 }
                return write(fd, base + offset, data.count - offset)
            }
            if written < 0 {
                if errno == EAGAIN || errno == EINTR { continue }
                return false
            }
            offset += written
        }
        return true
    }

    /// The first `count` lines the peer sends, without their newlines. nil when it closed,
    /// ran past the deadline or sent more than `replyLimit` before that many were whole.
    private static func readLines(_ fd: Int32, count: Int, until deadline: Date) -> [String]? {
        var received = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while received.count <= replyLimit {
            // What follows the last newline is not a line yet.
            let lines = received.split(separator: UInt8(ascii: "\n"), omittingEmptySubsequences: false).dropLast()
            if lines.count >= count { return lines.prefix(count).map { String(decoding: $0, as: UTF8.self) } }
            guard wait(fd, for: POLLIN, until: deadline) else { return nil }
            let got = read(fd, &buffer, buffer.count)
            if got < 0 {
                if errno == EAGAIN || errno == EINTR { continue }
                return nil
            }
            guard got > 0 else { return nil }
            received.append(contentsOf: buffer[0..<got])
        }
        return nil
    }

    private static func wait(_ fd: Int32, for events: Int32, until deadline: Date) -> Bool {
        while true {
            let remainingMilliseconds = Int32(max(0, deadline.timeIntervalSinceNow * 1000))
            var descriptor = pollfd(fd: fd, events: Int16(events), revents: 0)
            let ready = poll(&descriptor, 1, remainingMilliseconds)
            if ready < 0, errno == EINTR { continue }
            return ready > 0
        }
    }
}
