import Foundation

/// One vibe session as its unified store keeps it (spec 2026-11-10 Mistral provider § Local usage
/// (P2), Facts): `CURRENT`, `meta.json`, `generations/<seq>/projection-state.json` and
/// `journal/<seq>.jsonl` under `~/.vibe/logs/session/unified/<session-id>/`. Pure readers over
/// files and bytes; what the points mean is `VibeLedger`'s rule.
enum VibeSessionStore {
    /// The one store format read (spec § Unknown store). `store_format_minor` is not looked at:
    /// a minor version keeps the format's name.
    static let storeFormat = "mistral.vibe.unified-session-store/v1"

    /// vibe's cumulative count for the session at one moment, from a generation's snapshot or a
    /// journal step's `set_envelope`. `input` includes `cached` (45 909 with 44 544 cached on
    /// this Mac); `output` includes reasoning. Never negative (`point(session:)` clamps).
    struct Point: Equatable, Sendable {
        let at: Date
        let input: Int
        let cached: Int
        let output: Int

        /// vibe's `totalTokens`: input + output, saturating, so a counter near `Int.max` in a
        /// damaged line reads as `Int.max` and never traps (spec § What the app has already
        /// counted).
        var total: Int { TokenBreakdown.saturating(input, output) }
    }

    /// What `meta.json` says about the session.
    struct Meta: Codable, Equatable, Sendable {
        var title: String?
        /// `environment.working_directory`: where the session ran.
        var workingDirectory: String?
        /// `config.active_model`: the model as vibe names it (`glm-5-3`), the session's model in
        /// every row.
        var activeModel: String?
        /// `config.model_name`: the id vibe sends (`zai-glm-5-3`), tried after the alias when
        /// the session is priced.
        var modelName: String?
    }

    /// A session directory's files as they were when it was read: while nothing moves, it is not
    /// read again.
    struct Mark: Codable, Equatable, Sendable {
        var newest: Date
        var bytes: Int64
        var files: Int
    }

    /// What one session directory holds.
    enum Contents: Equatable, Sendable {
        /// `CURRENT` names another store format, or none: skipped whole, never guessed at.
        case unknownStore(String?)
        /// Its meta and every point on disk, oldest first.
        case session(Meta, [Point])
    }

    /// Where the last read of one journal segment stopped (spec 2026-12-23 backlog closure § P5,
    /// item 9). A place to go on reading from and nothing more: what counts is the high-water
    /// mark's business (`VibeLedger.attribute`), so starting over costs a read, never a token.
    struct SegmentCursor: Equatable, Sendable {
        /// Just past the last whole line read. An unfinished last line is read again.
        var offset: UInt64
        /// The segment's size at that read. A smaller one now is a file that was cut or rewritten.
        var size: UInt64
        /// Another inode under the same name is another file.
        var inode: UInt64
        /// Whether `offset` is inside a line longer than a piece, whose rest is still to be passed
        /// over (`take`). The one time `offset` is not at the start of a line.
        var isInsideLongLine = false
    }

    /// One read of a session directory.
    struct Reading: Equatable, Sendable {
        /// With cursors, `Contents`' points are the generations' and the journal steps not read
        /// before.
        let contents: Contents
        /// By segment file name, one for every segment this read opened. A segment vibe has pruned
        /// since the last read is not among them.
        let cursors: [String: SegmentCursor]
        /// Journal bytes only, each once whatever the pieces: `CURRENT`, `meta.json` and the
        /// generations are small and read whole.
        let bytesRead: Int
    }

    /// The bytes a journal line must carry to hold a step's total. A segment is mostly model
    /// input and output: on this Mac a 13-minute session's segment is 13.3 MB and its 248
    /// envelope lines 2.5 MB (10 KB on average, 68 KB at most, since each carries the step's
    /// `append_entry`), so only those lines are parsed.
    static let setEnvelopeMarker = Data(#""set_envelope""#.utf8)

    /// The most of a segment held at once, 32 MiB. A segment on this Mac reaches 13 MB, so one
    /// piece takes it whole; one of gigabytes is read in as many as it needs.
    static let largestPiece = 32 * 1024 * 1024

    // MARK: - A directory

    /// Every point on disk: `read(_:after:)` with nothing read before.
    static func read(_ directory: URL) -> Contents {
        read(directory, after: [:]).contents
    }

    /// Each generation's snapshot, and each journal segment's steps past its cursor in `cursors`
    /// (from the start without one), sorted by moment, a tie keeping the smaller total first.
    /// `pieceSize` is the tests' to make small.
    static func read(
        _ directory: URL, after cursors: [String: SegmentCursor], pieceSize: Int = largestPiece
    ) -> Reading {
        guard let current = try? Data(contentsOf: directory.appendingPathComponent("CURRENT")) else {
            return Reading(contents: .unknownStore(nil), cursors: [:], bytesRead: 0)
        }
        let found = Self.format(current: current)
        guard found == storeFormat else {
            return Reading(contents: .unknownStore(found), cursors: [:], bytesRead: 0)
        }
        let meta = (try? Data(contentsOf: directory.appendingPathComponent("meta.json"))).map { Self.meta($0) } ?? Meta()
        var all: [Point] = []
        for generation in children(of: directory.appendingPathComponent("generations")) {
            if let data = try? Data(contentsOf: generation.appendingPathComponent("projection-state.json")),
               let snapshot = Self.point(projectionState: data) {
                all.append(snapshot)
            }
        }
        var stopped: [String: SegmentCursor] = [:]
        var bytesRead = 0
        for segment in children(of: directory.appendingPathComponent("journal")) where segment.pathExtension == "jsonl" {
            let name = segment.lastPathComponent
            guard let tail = Self.tail(of: segment, after: cursors[name], pieceSize: pieceSize) else { continue }
            all += tail.points
            stopped[name] = tail.cursor
            bytesRead += tail.bytesRead
        }
        all.sort { ($0.at, $0.total) < ($1.at, $1.total) }
        return Reading(contents: .session(meta, all), cursors: stopped, bytesRead: bytesRead)
    }

    /// One segment from its cursor to its end: from the start when there is no cursor, when the
    /// name now leads to another file, or when the file is shorter than it was. Size and inode are
    /// the opened file's own, so a segment replaced meanwhile cannot lend its size to another. nil
    /// when it is no regular file, or cannot be opened or read; it is then read from the start
    /// next time.
    ///
    /// Read in pieces of `pieceSize` bytes, one held at a time. What follows a piece's last newline
    /// is read again with the next piece.
    private static func tail(
        of segment: URL, after cursor: SegmentCursor?, pieceSize: Int
    ) -> (points: [Point], cursor: SegmentCursor, bytesRead: Int)? {
        guard let (handle, info) = openRegularFile(segment) else { return nil }
        defer { try? handle.close() }
        let inode = UInt64(info.st_ino)
        var reached = SegmentCursor(offset: 0, size: 0, inode: inode)
        if let cursor, cursor.inode == inode, UInt64(max(0, info.st_size)) >= cursor.size {
            reached = cursor
        }
        let start = reached.offset
        var points: [Point] = []
        var isFull = true
        do {
            while isFull {
                try autoreleasepool {
                    try handle.seek(toOffset: reached.offset)
                    let piece = try handle.read(upToCount: pieceSize) ?? Data()
                    isFull = piece.count == pieceSize
                    points += take(piece, isFull: isFull, movingTo: &reached)
                }
            }
        } catch {
            return nil
        }
        return (points, reached, Int(reached.size - start))
    }

    /// The steps in the whole lines of `piece`, read from `cursor`, which moves to after its last
    /// newline. A full piece without one is part of a line longer than a piece, which carries no
    /// step worth reading: the cursor passes over it, and over the rest of that line up to its
    /// newline when a later piece brings it.
    private static func take(_ piece: Data, isFull: Bool, movingTo cursor: inout SegmentCursor) -> [Point] {
        cursor.size = cursor.offset + UInt64(piece.count)
        var lines = piece
        if cursor.isInsideLongLine, let newline = piece.firstIndex(of: 0x0A) {
            lines = piece[(newline + 1)...]
            cursor.offset += UInt64(piece.count - lines.count)
            cursor.isInsideLongLine = false
        }
        let whole = wholeLines(of: lines)
        cursor.offset += UInt64(whole.consumed)
        if isFull, whole.consumed == 0, lines.count == piece.count {
            cursor.offset = cursor.size
            cursor.isInsideLongLine = true
        }
        return whole.points
    }

    /// `url` open for reading, and what `fstat` says of it; nil for anything but a regular file or
    /// a link to one. `O_NONBLOCK`: opening a FIFO would wait for a writer, and the aggregator
    /// waits for this read.
    private static func openRegularFile(_ url: URL) -> (handle: FileHandle, info: stat)? {
        let descriptor = open(url.path, O_RDONLY | O_NONBLOCK | O_CLOEXEC)
        guard descriptor >= 0 else { return nil }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        var info = stat()
        guard fstat(descriptor, &info) == 0, info.st_mode & S_IFMT == S_IFREG else {
            try? handle.close()
            return nil
        }
        return (handle, info)
    }

    /// The steps in `data`'s whole lines, and how many bytes those lines take: up to the last
    /// newline, never to the end. vibe may be in the middle of the last line, and an offset past
    /// it would lose the step it carries.
    static func wholeLines(of data: Data) -> (points: [Point], consumed: Int) {
        guard let newline = data.lastIndex(of: 0x0A) else { return ([], 0) }
        let lines = data[data.startIndex...newline]
        return (points(journal: lines), lines.count)
    }

    /// The directory's mark: its `CURRENT`, `meta.json`, every generation's `projection-state.json`
    /// and every journal segment, by newest modification, bytes and count. nil without
    /// `CURRENT`: not a session.
    static func mark(of directory: URL) -> Mark? {
        let fm = FileManager.default
        let current = directory.appendingPathComponent("CURRENT")
        guard fm.fileExists(atPath: current.path) else { return nil }
        var files = [current, directory.appendingPathComponent("meta.json")]
        files += children(of: directory.appendingPathComponent("generations"))
            .map { $0.appendingPathComponent("projection-state.json") }
        files += children(of: directory.appendingPathComponent("journal"))
        var mark = Mark(newest: .distantPast, bytes: 0, files: 0)
        for file in files {
            // `FileManager`, not `URL.resourceValues`: a URL keeps the values it was first asked.
            guard let attributes = try? fm.attributesOfItem(atPath: file.path) else { continue }
            mark.files += 1
            mark.bytes += (attributes[.size] as? NSNumber)?.int64Value ?? 0
            if let modified = attributes[.modificationDate] as? Date, modified > mark.newest {
                mark.newest = modified
            }
        }
        return mark
    }

    /// A directory's entries, oldest sequence first (vibe zero-pads the names); none when the
    /// directory is missing.
    static func children(of directory: URL) -> [URL] {
        let entries = (try? FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]
        )) ?? []
        return entries.sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    // MARK: - Bytes

    /// `CURRENT`'s `store_format`; nil when the file is not the JSON object vibe writes.
    static func format(current data: Data) -> String? {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        return object["store_format"] as? String
    }

    /// A generation's `snapshot.session`; nil while the session has made no model call
    /// (`tokenUsage` null).
    static func point(projectionState data: Data) -> Point? {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let snapshot = object["snapshot"] as? [String: Any],
              let session = snapshot["session"] as? [String: Any]
        else { return nil }
        return point(session: session)
    }

    /// The totals in one journal line: a `projection_delta` record's `payload.delta[]` items with
    /// `op: "set_envelope"`. Any other record, `action_result` and `core_input` with their
    /// per-call `usage` included, gives none.
    static func points(journalLine data: Data) -> [Point] {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              object["type"] as? String == "projection_delta",
              let payload = object["payload"] as? [String: Any],
              let delta = payload["delta"] as? [[String: Any]]
        else { return [] }
        return delta.compactMap { item in
            guard item["op"] as? String == "set_envelope",
                  let state = item["state"] as? [String: Any],
                  let session = state["session"] as? [String: Any]
            else { return nil }
            return point(session: session)
        }
    }

    /// Every total of a journal segment, in the order written. A half-written last line does
    /// not parse and is read whole at the next read.
    static func points(journal data: Data) -> [Point] {
        var found: [Point] = []
        for line in data.split(separator: 0x0A, omittingEmptySubsequences: true)
        where line.range(of: setEnvelopeMarker) != nil {
            found += points(journalLine: Data(line))
        }
        return found
    }

    /// A `session` object's `tokenUsage` at its `updatedAt` (epoch milliseconds), never its
    /// `contextUsage`, which is the newest call's context in the same four keys. Each counter is
    /// clamped at zero.
    static func point(session: [String: Any]) -> Point? {
        guard let usage = session["tokenUsage"] as? [String: Any],
              let input = int(usage["inputTokens"]),
              let output = int(usage["outputTokens"]),
              let milliseconds = (session["updatedAt"] as? NSNumber)?.doubleValue
        else { return nil }
        return Point(
            at: Date(timeIntervalSince1970: milliseconds / 1000),
            input: max(0, input),
            cached: max(0, int(usage["cachedInputTokens"]) ?? 0),
            output: max(0, output)
        )
    }

    /// `meta.json`'s title, working directory and two model ids; all nil when it is not the JSON
    /// object vibe writes.
    static func meta(_ data: Data) -> Meta {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return Meta() }
        let environment = object["environment"] as? [String: Any]
        let config = object["config"] as? [String: Any]
        return Meta(
            title: object["title"] as? String,
            workingDirectory: environment?["working_directory"] as? String,
            activeModel: config?["active_model"] as? String,
            modelName: config?["model_name"] as? String
        )
    }

    private static func int(_ any: Any?) -> Int? {
        if let value = any as? Int { return value }
        if let number = any as? NSNumber { return number.intValue }
        return nil
    }
}
