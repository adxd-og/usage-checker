import Foundation

/// One process, read through `sysctl`. `proc_pidinfo(PROC_PIDTBSDINFO)` refuses
/// other users' processes and the chain crosses root's `login`; `sysctl` answers
/// for every pid.
struct ProcessRecord: Equatable, Sendable {
    let parentPID: pid_t
    let tty: String?
    let bundleID: String?

    static func read(_ pid: pid_t) -> ProcessRecord? {
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        guard sysctl(&mib, UInt32(mib.count), &info, &size, nil, 0) == 0, size > 0 else { return nil }
        return ProcessRecord(
            parentPID: info.kp_eproc.e_ppid,
            tty: ttyPath(info.kp_eproc.e_tdev),
            bundleID: bundleID(ofExecutable: executablePath(pid))
        )
    }

    /// `e_tdev` is NODEV (-1) for a process without a controlling terminal.
    ///
    /// `devname_r` into a buffer of this call's own, not `devname`: that one answers from one
    /// buffer the whole process shares, and the app walks from detached tasks that can run at
    /// the same time. A name read while another walk rewrote it would be another tab's.
    private static func ttyPath(_ device: dev_t) -> String? {
        guard device != -1, device != 0 else { return nil }
        var buffer = [CChar](repeating: 0, count: Int(MAXPATHLEN))
        return buffer.withUnsafeMutableBufferPointer { storage -> String? in
            // The answer points into `storage`, so it is read before the buffer is given back.
            guard let name = devname_r(device, mode_t(S_IFCHR), storage.baseAddress, Int32(storage.count)) else {
                return nil
            }
            return "/dev/" + String(cString: name)
        }
    }

    /// Not private: the hook asks it for the tmux server's own binary, which is the
    /// only way a GUI app learns where a Homebrew tmux lives.
    static func executablePath(_ pid: pid_t) -> String? {
        var buffer = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        let length = proc_pidpath(pid, &buffer, UInt32(buffer.count))
        guard length > 0 else { return nil }
        // proc_pidpath returns the byte count, so no NUL hunting is needed.
        return String(decoding: buffer[..<Int(length)].map { UInt8(bitPattern: $0) }, as: UTF8.self)
    }

    /// `/Applications/Visual Studio Code.app/Contents/Frameworks/Code Helper (Plugin).app/…`
    /// → the outer app (first `.app/`), read from its Info.plist — no AppKit needed.
    private static func bundleID(ofExecutable path: String?) -> String? {
        guard let path, let range = path.range(of: ".app/") else { return nil }
        let appPath = String(path[..<range.lowerBound]) + ".app"
        return Bundle(path: appPath)?.bundleIdentifier
    }
}

/// Walking a process up to launchd to find the terminal or IDE it runs under.
///
/// Compiled into the app *and* the `OmeletteHook` target (one `- path:` entry per
/// target in project.yml): the hook walks its own parents, and the app walks the
/// parents of a tmux client, and both have to reach the same verdict from the same
/// table of bundle ids. Foundation only — the hook links nothing else.
enum HostWalk {
    /// What the walk found: the app a click should activate, and the first
    /// controlling terminal seen on the way up.
    struct Terminal: Equatable, Sendable {
        var pid: pid_t?
        var bundleID: String?
        var tty: String?
    }

    /// cmux (github.com/manaflow-ai/cmux): release, debug and nightly builds.
    static let cmuxBundleIDs: Set<String> = [
        "com.cmuxterm.app",
        "com.cmuxterm.app.debug",
        "com.cmuxterm.app.nightly",
    ]

    /// Terminals and IDEs the app knows how to bring to the front.
    static let knownBundleIDs: Set<String> = Set([
        "com.apple.Terminal",
        "com.googlecode.iterm2",
        "com.mitchellh.ghostty",
        "dev.warp.Warp-Stable",
        "net.kovidgoyal.kitty",
        "org.alacritty",
        "com.github.wez.wezterm",
        "com.microsoft.VSCode",
        "com.microsoft.VSCodeInsiders",
        "com.todesktop.230313mzl4w4u92",   // Cursor
        "com.exafunction.windsurf",
    ]).union(cmuxBundleIDs)
    static let maxHops = 32

    /// Walks from `pid` up to launchd. `tty` is the first controlling terminal seen
    /// (ours when the agent passed it on, otherwise the agent's own). The host is the
    /// innermost known terminal/IDE, reported with the pid of the outermost process of
    /// the same app (VS Code's Electron main process, not its plugin helper). Without a
    /// known host the outermost `.app` ancestor is reported, so a click can still
    /// activate something. Under tmux nothing on the chain has a bundle id at all and
    /// the answer is empty but for the tty — which is the pane's, not a terminal's.
    ///
    /// `read` is injectable for the tests; production reads the kernel.
    static func describe(from pid: pid_t, read: (pid_t) -> ProcessRecord? = { ProcessRecord.read($0) }) -> Terminal {
        var result = Terminal()
        var known: (pid: pid_t, bundleID: String)?
        var outermostApp: (pid: pid_t, bundleID: String)?
        var current = pid
        var hops = 0
        while current > 1, hops < maxHops, let record = read(current) {
            hops += 1
            if result.tty == nil { result.tty = record.tty }
            if let bundleID = record.bundleID {
                if let found = known, found.bundleID == bundleID {
                    known = (current, bundleID)
                } else if known == nil, knownBundleIDs.contains(bundleID) {
                    known = (current, bundleID)
                }
                outermostApp = (current, bundleID)
            }
            current = record.parentPID
        }
        if let host = known ?? outermostApp {
            result.pid = host.pid
            result.bundleID = host.bundleID
        }
        return result
    }
}
