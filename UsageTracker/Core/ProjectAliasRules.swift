import Foundation

/// The name you give a project (spec 2026-12-23 features 4.5 § F8): what may be one, and which
/// folder it belongs to. Display only: the logs, the caches and the history keep the folder's name.
enum ProjectAliasRules {
    /// Grapheme clusters, "…" included; four scalars for each at most (`SessionTitle.clean`).
    static let maxCharacters = 40
    static let maxAliases = 200
    /// macOS's own limit for a path.
    static let maxPathBytes = 1_024

    /// An alias goes to terminals, to other agents and beside Allow: cleaned as a chat's name is.
    /// nil when nothing is left to see.
    static func cleaned(_ raw: String?) -> String? {
        SessionTitle.clean(raw, limit: maxCharacters)
    }

    /// The folder an alias is kept under: its absolute path without a slash at the end. nil for
    /// anything else. The disk is not asked: the folder may be on one that is not mounted.
    static func key(_ path: String) -> String? {
        guard path.hasPrefix("/"), path.utf8.count <= maxPathBytes else { return nil }
        var folder = path
        while folder.count > 1, folder.hasSuffix("/") { folder.removeLast() }
        return folder
    }

    /// The folder in the key of a Codex, Grok or vibe log (`ProjectWorktrees.codexSlug` read
    /// backwards). nil when the log named none.
    static func path(encoded slug: String) -> String? {
        slug.removingPercentEncoding.flatMap(key)
    }

    /// Claude Code cuts the key of a longer path to this many characters, then "-" and a hash (its
    /// own rule, read in the Agent SDK 0.3.358): a key up to this long is whole.
    private static let cutKeyLength = 200

    /// The key of a live Claude Code chat: the name of the folder its log lies in, the one History,
    /// Insights and Limits file it under. Until the log is known, the key of the folder the chat
    /// started in; and that one too when the log's is a cut one and opens like it. The key of a
    /// folder above is no cut one.
    static func claudeKey(logSlug: String?, startFolder: String?) -> String? {
        let own = startFolder.flatMap(key).map(ProjectWorktrees.claudeSlug)
        guard let logSlug, !logSlug.isEmpty else { return own }
        guard let own, logSlug.count > cutKeyLength, own.hasPrefix(logSlug.prefix(cutKeyLength)),
              !(own + "-").hasPrefix(logSlug + "-") else { return logSlug }
        return own
    }

    /// The folder a live row's name is given to: the one its name is kept under, else the one its
    /// chat started in. A Claude Code row knows that one by its log's key, which cannot be read back
    /// into a path: it is the folder the session named, or one above it, whose key that is. nil when
    /// none is, and the row then offers no rename.
    static func folder(of session: AgentSession) -> String? {
        if let alias = session.alias { return alias.folder }
        let start = session.startFolder.flatMap(key)
        guard session.source == .claude else { return start }
        let wanted = claudeKey(logSlug: session.logSlug, startFolder: start)
        for named in [start, session.cwd.flatMap(key)] {
            var folder = named
            while let path = folder {
                if ProjectWorktrees.claudeSlug(path) == wanted { return path }
                folder = path.lastIndex(of: "/").flatMap { $0 == path.startIndex ? nil : String(path[..<$0]) }
            }
        }
        return nil
    }

    /// The folder chosen in the system's panel, as a CLI started in it says it: links followed, each
    /// name in its stored form.
    static func folder(picked url: URL) -> String? {
        key(ProjectWorktrees.onDisk(url.path) ?? url.path)
    }

    /// The field a name is typed in ends when the keyboard leaves it, and nothing is saved. A name
    /// being saved is waited for.
    static func fieldEnds(hasKeyboard: Bool, isSaving: Bool) -> Bool {
        !hasKeyboard && !isSaving
    }

    /// What was typed, as the alias of `folder`. nil when there is nothing to keep: an empty name,
    /// or the one the folder has anyway.
    static func alias(typed: String, for folder: String) -> String? {
        guard let name = cleaned(typed), name != cleaned(ProjectName.display(path: folder)) else { return nil }
        return name
    }
}

/// The name you gave a project, and the folder it belongs to.
struct ProjectAlias: Equatable, Sendable {
    let folder: String
    let name: String
}

/// The names you gave your projects, by folder. A chat's project is the folder the chat was started
/// in: a name is that folder's alone, and a folder inside it is a project of its own. Every surface
/// that names a project asks this, by a log's key or by what a live session knows of its chat.
struct ProjectAliases: Equatable, Sendable {
    static let none = ProjectAliases([:])

    /// Folder → alias, as the file holds them (`ProjectAliasStore`).
    let names: [String: String]
    /// Claude Code's project folder → the folder of yours it stands for.
    private let claudeFolders: [String: String]

    init(_ names: [String: String]) {
        self.names = names
        var claudeFolders: [String: String] = [:]
        // What two folders with different aliases claim is neither's.
        var contested: Set<String> = []
        for folder in names.keys.sorted() {
            // A log keeps whichever form its CLI was handed (`ProjectWorktrees.folds`).
            let forms = [
                folder, folder.precomposedStringWithCanonicalMapping, folder.decomposedStringWithCanonicalMapping,
            ]
            for slug in Set(forms.map(ProjectWorktrees.claudeSlug)) {
                if let other = claudeFolders[slug] {
                    if names[other] != names[folder] { contested.insert(slug) }
                } else {
                    claudeFolders[slug] = folder
                }
            }
        }
        self.claudeFolders = claudeFolders.filter { !contested.contains($0.key) }
    }

    func name(path: String) -> String {
        ProjectAliasRules.key(path).flatMap { names[$0] } ?? ProjectName.display(path: path)
    }

    /// The name of a live session's project; nil when it goes by its folder's. Claude Code's chats go
    /// by their log's key, so a row says what History says of the same chat, wherever the agent is
    /// now. A Codex log's key is the folder the chat started in, and the session knows that one.
    func project(source: AgentSource, logSlug: String?, startFolder: String?) -> ProjectAlias? {
        guard !names.isEmpty else { return nil }
        let folder: String?
        switch source {
        case .claude:
            folder = ProjectAliasRules.claudeKey(logSlug: logSlug, startFolder: startFolder)
                .flatMap { claudeFolders[$0] }
        case .codex:
            folder = startFolder.flatMap(ProjectAliasRules.key)
        }
        return folder.flatMap { folder in names[folder].map { ProjectAlias(folder: folder, name: $0) } }
    }

    /// The folder behind a log's key, when it goes by an alias. Claude's key is lossy, so only the
    /// folders in the map can be told from it.
    func folder(providerID: String, slug: String) -> String? {
        if providerID == "claude" { return claudeFolders[slug] }
        guard let path = ProjectAliasRules.path(encoded: slug), names[path] != nil else { return nil }
        return path
    }

    /// What a project is called on every surface that knows it by its log's key. `decoded` names it
    /// when you did not.
    func name(
        providerID: String, slug: String,
        decoded: (_ providerID: String, _ slug: String) -> String = SessionCopy.projectName(providerID:projectSlug:)
    ) -> String {
        folder(providerID: providerID, slug: slug).flatMap { names[$0] } ?? decoded(providerID, slug)
    }
}
