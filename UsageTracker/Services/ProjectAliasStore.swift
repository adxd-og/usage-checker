import Foundation

/// What a read of the names' file met, when it was not the whole list as Brioche writes it.
enum ProjectNamesProblem: Equatable, Sendable {
    /// Damaged, too large, of a newer version, or with a name or a folder that the rules change. It
    /// is kept aside before it is written again.
    case notWhole
    /// It is there and cannot be read: no permission, an I/O error. Left alone.
    case unreadable
    /// A link, a folder or anything else that is no file of its own. Left alone.
    case notAFile
}

/// Why a project kept its name.
enum ProjectRenameFailure: Equatable, Sendable {
    case tooMany, unreadable, notAFile, notSaved
}

/// `~/Library/Application Support/UsageTracker/project-aliases.json`: the names you gave your
/// projects, by the folder's absolute path (spec 2026-12-23 features 4.5 § F8). It is read again
/// before every change, and what was written by hand is cleaned as it is read. When nothing can be
/// read from it, or it is damaged and nothing in it can be used, a change goes on from the names the
/// app holds. A whole file is your word, an empty one too.
actor ProjectAliasStore {
    static let shared = ProjectAliasStore()

    /// Above the largest file the app can write: 200 paths of 1,024 bytes, six bytes of JSON for
    /// each at the worst, and their names.
    static let maxFileBytes = 2 << 20
    static let damagedName = "project-aliases.damaged.json"
    private static let version = 1

    struct Reading: Equatable, Sendable {
        /// nil when nothing could be read, or no file is there: what the app holds stands.
        let names: [String: String]?
        let problem: ProjectNamesProblem?
    }

    enum Saved: Equatable, Sendable {
        /// Every name, as the file holds them now.
        case names([String: String])
        case refused(ProjectRenameFailure)
    }

    private struct Contents: Codable {
        let names: [String: String]
        let version: Int
    }

    private let fileURL: URL
    /// What the last change found when it read the file.
    private(set) var problem: ProjectNamesProblem?

    /// Not private: it is the default argument of an internal initializer. Touches no disk.
    static var defaultFileURL: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("UsageTracker", isDirectory: true)
            .appendingPathComponent("project-aliases.json")
    }

    /// Injectable location: the tests point it at a temp file. Touches no disk.
    init(fileURL: URL = ProjectAliasStore.defaultFileURL) {
        self.fileURL = fileURL
    }

    /// Not isolated: launch reads the names before the first row is made (`ProjectAliasModel.load`).
    /// A regular file of Brioche's own only, asked of the open file: `O_NOFOLLOW` refuses a link, and
    /// without `O_NONBLOCK` opening a FIFO would wait for a writer.
    nonisolated func read() -> Reading {
        let unreadable = Reading(names: nil, problem: .unreadable)
        let descriptor = open(fileURL.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard descriptor >= 0 else {
            switch errno {
            case ENOENT: return Reading(names: nil, problem: nil)
            case ELOOP: return Reading(names: nil, problem: .notAFile)
            default: return unreadable
            }
        }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        defer { try? handle.close() }
        var info = stat()
        guard fstat(descriptor, &info) == 0 else { return unreadable }
        guard info.st_mode & S_IFMT == S_IFREG else { return Reading(names: nil, problem: .notAFile) }
        let data: Data
        do {
            data = try handle.read(upToCount: Self.maxFileBytes + 1) ?? Data()
        } catch {
            return unreadable
        }
        guard data.count <= Self.maxFileBytes, let contents = try? JSONDecoder().decode(Contents.self, from: data)
        else { return Reading(names: nil, problem: .notWhole) }
        return Self.reading(contents)
    }

    /// Gives `folder` the name that was typed, or its own name back when nothing is left of it
    /// (`ProjectAliasRules.alias(typed:for:)`). `known` is what the app shows: the base when nothing
    /// could be read, so that one change never loses the other names. Nothing is written when nothing
    /// changes.
    func rename(_ folder: String, to typed: String, over known: [String: String]) -> Saved {
        guard let folder = ProjectAliasRules.key(folder) else { return .refused(.notSaved) }
        let reading = read()
        problem = reading.problem
        switch reading.problem {
        case .unreadable: return .refused(.unreadable)
        case .notAFile: return .refused(.notAFile)
        case .notWhole, nil: break
        }
        // A damaged file with nothing in it that can be used says nothing against the names on
        // screen. A whole one that is empty says there are none.
        let read = reading.problem == .notWhole && reading.names?.isEmpty == true ? nil : reading.names
        let base = read ?? known
        var names = base
        names[folder] = ProjectAliasRules.alias(typed: typed, for: folder)
        guard names != base else { return .names(names) }
        guard names.count <= ProjectAliasRules.maxAliases else { return .refused(.tooMany) }
        return save(names, keepingAside: reading.problem == .notWhole) ? .names(names) : .refused(.notSaved)
    }

    private static func reading(_ contents: Contents) -> Reading {
        var names: [String: String] = [:]
        var isWhole = contents.version == version
        for (path, alias) in contents.names.sorted(by: { $0.key < $1.key }) {
            guard names.count < ProjectAliasRules.maxAliases,
                  let folder = ProjectAliasRules.key(path), names[folder] == nil,
                  let name = ProjectAliasRules.cleaned(alias)
            else {
                isWhole = false
                continue
            }
            if folder != path || name != alias { isWhole = false }
            names[folder] = name
        }
        return Reading(names: names, problem: isWhole ? nil : .notWhole)
    }

    private func save(_ names: [String: String], keepingAside: Bool) -> Bool {
        do {
            try FileManager.default.createDirectory(
                at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true
            )
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
            var data = try encoder.encode(Contents(names: names, version: Self.version))
            data.append(0x0A)
            let aside = try keepingAside ? Self.keepAside(fileURL) : nil
            do {
                try data.write(to: fileURL, options: [.atomic])
            } catch {
                if let aside { try? FileManager.default.moveItem(at: aside, to: fileURL) }
                throw error
            }
            return true
        } catch {
            NSLog("[UT] project-aliases.json write failed: %@", String(describing: error))
            return false
        }
    }

    /// Moved, not copied. The first one stays: a later damaged file is written over, and nil says
    /// that there is nothing to move back.
    private static func keepAside(_ file: URL) throws -> URL? {
        let aside = file.deletingLastPathComponent().appendingPathComponent(damagedName)
        var info = stat()
        guard lstat(aside.path, &info) != 0 else { return nil }
        try FileManager.default.moveItem(at: file, to: aside)
        return aside
    }
}
