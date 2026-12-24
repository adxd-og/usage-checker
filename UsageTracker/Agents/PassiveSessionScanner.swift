import Foundation

/// Sessions read straight from the CLIs' own logs, for when no hooks are installed —
/// and as a safety net when they are. Everything here is approximate: a file's
/// modification time says bytes were appended, not what the agent is waiting for, so
/// these sessions never claim `needsYou` and are flagged `isApproximate`.
///
/// Stateless on purpose: `AppState` calls it from a background task on every poll
/// tick, and the store owns all the memory.
enum PassiveSessionScanner {
    /// How much of a log we are willing to read looking for `cwd` / `session_meta`.
    /// Claude puts `cwd` on its first message record (~5 KB into a real transcript);
    /// Codex's `session_meta` line is ~19 KB because it embeds the base instructions.
    /// 64 KB clears both and can never pull in a multi-megabyte tool-result line.
    private static let headBytes = 64 * 1024
    /// Upper bound on JSON parses per file — a pathological log of tiny lines must not
    /// turn a poll tick into thousands of deserialisations.
    private static let maxHeadLines = 200

    /// `ignoringClaudeSessions`: Omelette's own renewal start of Claude Code
    /// (`ClaudeRenewalProbe`), which is not a session (spec 2026-10-25 § Package 2).
    ///
    /// `claudeSessions`: Claude Code's list of its running processes, from which a Claude row gets
    /// its terminal (`withTerminals`). nil, the default, gives no row a host and asks nothing of
    /// the machine. `processStart` and `terminal` are the kernel's answers about one process.
    static func scan(
        claudeProjects: URL,
        codexSessions: URL,
        now: Date = Date(),
        recentWindow: TimeInterval = 30 * 60,
        workingWindow: TimeInterval = 30,
        ignoringClaudeSessions: Set<String> = [],
        claudeSessions: URL? = nil,
        processStart: (pid_t) -> Date? = { AgentProcessTable.startedAt($0) },
        terminal: (pid_t) -> HostWalk.Terminal = { HostWalk.describe(from: $0) }
    ) -> [AgentSession] {
        let claude = scanClaude(
            root: claudeProjects, now: now, recentWindow: recentWindow, workingWindow: workingWindow,
            ignoring: Set(ignoringClaudeSessions.map { $0.lowercased() })
        )
        let codex = scanCodex(
            root: codexSessions, now: now, recentWindow: recentWindow, workingWindow: workingWindow
        )
        return withTerminals(claude, from: claudeSessions, processStart: processStart, terminal: terminal) + codex
    }

    // MARK: - Claude Code

    /// `~/.claude/projects/<slug>/<session_id>.jsonl` — the transcript is named after
    /// the session, which is the same id the hooks send, so a passive row is replaced
    /// by the hook row instead of duplicating it.
    ///
    /// Only files whose grandparent is the root count. Below a project directory sits
    /// `<session_id>/subagents/**.jsonl` (and `subagents/workflows/*/journal.jsonl`) —
    /// side-transcripts of subagents, which the spec ignores, and which outnumber real
    /// transcripts by more than ten to one. The enumerator is pruned there too, so the
    /// per-minute scan never walks that tree.
    private static func scanClaude(
        root: URL, now: Date, recentWindow: TimeInterval, workingWindow: TimeInterval, ignoring: Set<String>
    ) -> [AgentSession] {
        // Symlinks resolved on both sides: the temp dir the tests use is
        // /var/folders/… which is a link to /private/var/folders/….
        let rootPath = root.resolvingSymlinksInPath().path
        var sessions: [AgentSession] = []
        forEachRecentLog(root: root, now: now, recentWindow: recentWindow, descendInto: { directory in
            directory.deletingLastPathComponent().resolvingSymlinksInPath().path == rootPath
        }) { url, mtime in
            guard url.deletingLastPathComponent().deletingLastPathComponent()
                .resolvingSymlinksInPath().path == rootPath else { return }
            let sessionID = url.deletingPathExtension().lastPathComponent
            // Claude names transcripts after the session uuid; anything else at
            // this level (a stray export, a tool's side file) is not a session.
            guard UUID(uuidString: sessionID) != nil else { return }
            guard !ignoring.contains(sessionID.lowercased()) else { return }
            let cwd = firstString(forKey: "cwd", in: url)
            sessions.append(makeSession(
                source: .claude,
                sessionID: sessionID,
                cwd: cwd,
                fallbackSlug: url.deletingLastPathComponent().lastPathComponent,
                mtime: mtime, now: now, workingWindow: workingWindow
            ))
        }
        return sessions
    }

    /// The rows with the terminal their process runs in, where Claude Code's own list names a live
    /// one (spec 2026-12-23 backlog closure § P1, A5). After a relaunch the app has no hook event
    /// to take a terminal from; with this a row's CPU, memory and jump work at the first poll. The
    /// rest of the row stays a guess, and the next hook event replaces the host with its own,
    /// which under tmux or cmux also says which pane.
    private static func withTerminals(
        _ sessions: [AgentSession], from folder: URL?,
        processStart: (pid_t) -> Date?, terminal: (pid_t) -> HostWalk.Terminal
    ) -> [AgentSession] {
        guard let folder, !sessions.isEmpty else { return sessions }
        let running = ClaudeSessionProcesses.read(folder)
        return sessions.map { session in
            guard let pid = ClaudeSessionProcesses.pid(
                of: session.sessionID, in: running, processStart: processStart
            ) else { return session }
            let found = terminal(pid)
            var placed = session
            placed.host = AgentHostInfo(pid: found.pid, bundleID: found.bundleID, tty: found.tty)
            return placed
        }
    }

    // MARK: - Codex

    /// `~/.codex/sessions/YYYY/MM/DD/rollout-<stamp>-<uuid>.jsonl`. The uuid in the
    /// name is the thread id, and the file's first line (`session_meta`) repeats it
    /// alongside `cwd` — we prefer the line because it is authoritative and we are
    /// reading the head for `cwd` anyway.
    private static func scanCodex(
        root: URL, now: Date, recentWindow: TimeInterval, workingWindow: TimeInterval
    ) -> [AgentSession] {
        var sessions: [AgentSession] = []
        let cutoff = now.addingTimeInterval(-recentWindow)
        forEachRecentLog(root: root, now: now, recentWindow: recentWindow, descendInto: {
            codexPartitionIsRecent($0, root: root, cutoff: cutoff)
        }) { url, mtime in
            let name = url.deletingPathExtension().lastPathComponent
            guard name.hasPrefix("rollout-") else { return }
            let head = codexHead(url)
            guard let sessionID = head.sessionID ?? codexSessionID(fileName: name) else { return }
            sessions.append(makeSession(
                source: .codex,
                sessionID: sessionID,
                cwd: head.cwd,
                fallbackSlug: nil,
                mtime: mtime, now: now, workingWindow: workingWindow
            ))
        }
        return sessions
    }

    /// Whether a directory under the Codex sessions root can still hold a log inside
    /// the scan window — the tree is date-partitioned, so a year that ended long ago is
    /// thousands of files the poll never has to walk.
    ///
    /// Only years and months are judged. A day directory is always walked: Codex may
    /// append a resumed thread to the rollout it started, under the day the thread
    /// began, and judging the day by its name hid a thread resumed a week later. Its
    /// files are still filtered by modification time. The cost is at most one month
    /// of day directories per poll; a thread resumed from an earlier month stays out
    /// of the scan, and hooks still see it.
    ///
    /// The relative path is read as up to two integers (`YYYY`, `MM`); anything that is
    /// not one of those — an unexpected directory name, the root itself — is walked
    /// rather than skipped. A partition is compared by its *end* (the start of the next
    /// year or month) plus a day of slack, because the CLI names the directory in its
    /// own local calendar while the cutoff is an absolute instant.
    static func codexPartitionIsRecent(
        _ directory: URL, root: URL, cutoff: Date, calendar: Calendar = .current
    ) -> Bool {
        let rootComponents = root.resolvingSymlinksInPath().pathComponents
        let directoryComponents = directory.resolvingSymlinksInPath().pathComponents
        guard directoryComponents.count > rootComponents.count,
              Array(directoryComponents.prefix(rootComponents.count)) == rootComponents else { return true }

        let relative = directoryComponents.dropFirst(rootComponents.count)
        // A day, or anything below one: walked. Its month has already been judged.
        guard relative.count <= 2 else { return true }
        var parts: [Int] = []
        for component in relative {
            guard let value = Int(component) else { return true }
            parts.append(value)
        }
        guard let year = parts.first else { return true }

        let start = DateComponents(year: year, month: parts.count > 1 ? parts[1] : 1, day: 1)
        let unit: Calendar.Component = parts.count == 1 ? .year : .month
        guard let startDate = calendar.date(from: start),
              let end = calendar.date(byAdding: unit, value: 1, to: startDate) else { return true }
        return end.addingTimeInterval(86_400) >= cutoff
    }

    /// The thread id is the trailing 36 characters of the file name:
    /// `rollout-2026-08-06T14-30-14-019fd6d6-94a9-7611-a007-3c094955e537`.
    static func codexSessionID(fileName: String) -> String? {
        guard fileName.hasPrefix("rollout-") else { return nil }
        let tail = String(fileName.suffix(36))
        guard tail.count == 36, UUID(uuidString: tail) != nil else { return nil }
        return tail
    }

    private static func codexHead(_ url: URL) -> (sessionID: String?, cwd: String?) {
        for line in headLines(of: url) {
            guard let object = try? JSONSerialization.jsonObject(with: line) as? [String: Any] else { continue }
            let payload = object["payload"] as? [String: Any]
            let id = (payload?["session_id"] as? String) ?? (payload?["id"] as? String)
            let cwd = (payload?["cwd"] as? String) ?? (object["cwd"] as? String)
            if id != nil || cwd != nil { return (nonEmpty(id), nonEmpty(cwd)) }
        }
        return (nil, nil)
    }

    // MARK: - Shared

    private static func makeSession(
        source: AgentSource, sessionID: String, cwd: String?, fallbackSlug: String?,
        mtime: Date, now: Date, workingWindow: TimeInterval
    ) -> AgentSession {
        // "Working" is the only thing an mtime can tell us: the CLI wrote to this log
        // moments ago. Anything older is just "open".
        let state: AgentState = mtime >= now.addingTimeInterval(-workingWindow) ? .working : .idle
        var row = AgentSession(
            sessionID: sessionID,
            source: source,
            projectName: projectName(cwd: cwd, fallbackSlug: fallbackSlug),
            cwd: cwd,
            state: state,
            activity: nil,
            stateSince: mtime,
            lastEventAt: mtime,
            startedAt: mtime,
            host: AgentHostInfo(pid: nil, bundleID: nil, tty: nil),
            isApproximate: true,
            turns: 0,
            needsYouCount: 0
        )
        row.logSlug = fallbackSlug
        return row
    }

    private static func projectName(cwd: String?, fallbackSlug: String?) -> String {
        if let cwd, !cwd.isEmpty { return ProjectName.display(path: cwd) }
        if let fallbackSlug, !fallbackSlug.isEmpty { return ProjectName.decode(slug: fallbackSlug) }
        return "Unknown project"
    }

    /// Walks `root` for `.jsonl` files modified inside `recentWindow`. `descendInto`
    /// decides whether a directory is worth entering, which is what keeps the Claude
    /// scan out of the subagents trees.
    private static func forEachRecentLog(
        root: URL, now: Date, recentWindow: TimeInterval,
        descendInto: (URL) -> Bool,
        body: (URL, Date) -> Void
    ) {
        guard let enumerator = FileManager.default.enumerator(
            at: root,
            includingPropertiesForKeys: [.isDirectoryKey, .isRegularFileKey, .contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else { return }

        let cutoff = now.addingTimeInterval(-recentWindow)
        for case let url as URL in enumerator {
            let values = try? url.resourceValues(
                forKeys: [.isDirectoryKey, .isRegularFileKey, .contentModificationDateKey]
            )
            if values?.isDirectory == true {
                if !descendInto(url) { enumerator.skipDescendants() }
                continue
            }
            guard values?.isRegularFile == true, url.pathExtension == "jsonl" else { continue }
            guard let mtime = values?.contentModificationDate, mtime >= cutoff else { continue }
            body(url, mtime)
        }
    }

    private static func firstString(forKey key: String, in url: URL) -> String? {
        for line in headLines(of: url) {
            guard let object = try? JSONSerialization.jsonObject(with: line) as? [String: Any] else { continue }
            if let value = object[key] as? String, !value.isEmpty { return value }
        }
        return nil
    }

    /// Complete lines from the first `headBytes` of a log. A trailing partial line is
    /// dropped: a poll can land mid-write, and half a JSON object is not data.
    private static func headLines(of url: URL) -> [Data] {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return [] }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: headBytes), !data.isEmpty else { return [] }

        var lines: [Data] = []
        var lineStart = data.startIndex
        var index = data.startIndex
        while index < data.endIndex {
            if data[index] == 0x0A {
                if index > lineStart { lines.append(Data(data[lineStart..<index])) }
                lineStart = data.index(after: index)
                if lines.count >= maxHeadLines { return lines }
            }
            index = data.index(after: index)
        }
        return lines
    }

    private static func nonEmpty(_ value: String?) -> String? {
        guard let value, !value.isEmpty else { return nil }
        return value
    }
}
