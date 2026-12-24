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

    /// What was typed, as the alias of `folder`. nil when there is nothing to keep: an empty name,
    /// or the one the folder has anyway.
    static func alias(typed: String, for folder: String) -> String? {
        guard let name = cleaned(typed), name != cleaned(ProjectName.display(path: folder)) else { return nil }
        return name
    }
}
