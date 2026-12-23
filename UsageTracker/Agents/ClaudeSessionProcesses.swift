import Foundation

/// Which running process a Claude Code session belongs to (spec 2026-12-23 backlog closure § P1,
/// A5). Claude Code keeps one `~/.claude/sessions/<pid>.json` per running process, with the id of
/// the session in it and when the process started. A session read from its log has no terminal;
/// its process has one.
///
/// The format is Claude Code's own and undocumented, so a file that is not what is expected here
/// is no entry, and the session stays without a terminal until its next hook event. The folder
/// also holds key files: only a file named in digits and `.json` is ever opened, and no link is
/// followed from there.
enum ClaudeSessionProcesses {
    struct Entry: Equatable, Sendable {
        /// In lower case.
        let sessionID: String
        let pid: pid_t
        /// To the second, as the file has it.
        let startedAt: Date
    }

    /// The real ones are under 1 KB.
    static let maxBytes = 64 * 1024
    /// How many files one read opens. Claude Code keeps one per running process, a handful; past
    /// this many, by name, a session stays without a terminal until its next hook event.
    static let maxEntries = 64

    static func isEntryFile(_ name: String) -> Bool {
        let suffix = ".json"
        guard name.hasSuffix(suffix) else { return false }
        let digits = name.utf8.dropLast(suffix.utf8.count)
        return !digits.isEmpty && digits.allSatisfy { $0 >= 0x30 && $0 <= 0x39 }
    }

    /// `procStart`: `ps`'s form in UTC, `Tue Dec 22 16:57:07 2026`, a day below ten after a second
    /// space. Everything the formatter could take from the Mac's settings is pinned.
    static func startDate(_ text: String) -> Date? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.isLenient = false
        formatter.dateFormat = "EEE MMM d HH:mm:ss yyyy"
        return formatter.date(from: text)
    }

    static func entry(from data: Data) -> Entry? {
        guard let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let sessionID = object["sessionId"] as? String, !sessionID.isEmpty,
              let number = object["pid"] as? Int, let pid = pid_t(exactly: number), pid > 1,
              let startedAt = (object["procStart"] as? String).flatMap(startDate)
        else { return nil }
        return Entry(sessionID: sessionID.lowercased(), pid: pid, startedAt: startedAt)
    }

    /// The entries in `directory`, from at most `maxEntries` files; none when it is missing. A file
    /// is named for the process it describes, so one whose name and `pid` differ is not Claude
    /// Code's.
    static func read(_ directory: URL) -> [Entry] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
        return names.filter(isEntryFile).sorted().prefix(maxEntries).compactMap { name -> Entry? in
            guard let found = contents(of: directory.appendingPathComponent(name)).flatMap(entry(from:)),
                  name == "\(found.pid).json" else { return nil }
            return found
        }
    }

    /// The live process of a session: the newest entry with its id whose process started when the
    /// file says. A pid is reused, so a process that started at another time is another program,
    /// and one with no start (`processStart` answers nil) has gone. A crashed `claude` leaves its
    /// file behind, which is why every entry with the id is asked about.
    static func pid(of sessionID: String, in entries: [Entry], processStart: (pid_t) -> Date?) -> pid_t? {
        let wanted = sessionID.lowercased()
        return entries
            .filter { $0.sessionID == wanted }
            .sorted { ($0.startedAt, $0.pid) > ($1.startedAt, $1.pid) }
            .first { entry in
                guard let started = processStart(entry.pid) else { return false }
                // The kernel keeps microseconds, the file whole seconds.
                return started.timeIntervalSince1970.rounded(.down) == entry.startedAt.timeIntervalSince1970
            }?.pid
    }

    /// nil for anything but a regular file of at most `maxBytes`. Asked of the open file, not of
    /// its path, which can change in between. `O_NOFOLLOW`: a link under an entry's name could
    /// lead to a key file. `O_NONBLOCK`: opening a FIFO would wait for a writer, and the poll
    /// waits for this read.
    private static func contents(of url: URL) -> Data? {
        let descriptor = open(url.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard descriptor >= 0 else { return nil }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        defer { try? handle.close() }
        var info = stat()
        guard fstat(descriptor, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_size <= off_t(maxBytes),
              let data = try? handle.read(upToCount: maxBytes + 1), data.count <= maxBytes else { return nil }
        return data
    }
}
