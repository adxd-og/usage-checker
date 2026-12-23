import Foundation

/// Which of Claude Code's events Brioche asks for (spec 2026-12-23 features 4.5 § F5). Before 2.1.101
/// an event name Claude Code did not know made it ignore the whole settings file, and it warns at
/// every start since, so nobody gets a set their version does not know.
enum ClaudeHookTier: Int, Comparable, CaseIterable, Sendable {
    /// 4.4.0's eight events: for any version, and for one nobody could read.
    case base
    /// And the failed turn with the three notices about a usage limit.
    case errors
    /// And the interrupt.
    case full

    static func < (a: ClaudeHookTier, b: ClaudeHookTier) -> Bool { a.rawValue < b.rawValue }

    /// The highest set that version of Claude Code knows; the base one for a version nobody could read.
    static func allowed(by version: ClaudeVersion?) -> ClaudeHookTier {
        guard let version else { return .base }
        if version >= ClaudeVersion(major: 2, minor: 1, patch: 335) { return .full }
        if version >= ClaudeVersion(major: 2, minor: 1, patch: 78) { return .errors }
        return .base
    }
}

struct ClaudeVersion: Comparable, Sendable {
    let major: Int
    let minor: Int
    let patch: Int

    init(major: Int, minor: Int, patch: Int) {
        self.major = major
        self.minor = minor
        self.patch = patch
    }

    /// The first word of `claude --version` ("2.1.357 (Claude Code)"), or the name of a version's
    /// folder: three plain numbers, or nothing.
    init?(_ text: String) {
        guard let word = text.split(whereSeparator: \.isWhitespace).first else { return nil }
        let parts = word.split(separator: ".", omittingEmptySubsequences: false)
        let numbers = parts.compactMap { part in
            !part.isEmpty && part.utf8.allSatisfy { (0x30...0x39).contains($0) } ? Int(part) : nil
        }
        guard parts.count == 3, numbers.count == 3 else { return nil }
        self.init(major: numbers[0], minor: numbers[1], patch: numbers[2])
    }

    var text: String { "\(major).\(minor).\(patch)" }

    static func < (a: ClaudeVersion, b: ClaudeVersion) -> Bool {
        (a.major, a.minor, a.patch) < (b.major, b.minor, b.patch)
    }
}

/// Which hooks the copies of Claude Code on this Mac may get together. They read one
/// `settings.json`, so the copy that knows least decides.
struct ClaudeHookAllowance: Equatable, Sendable {
    struct Copy: Equatable, Sendable {
        /// Where it is, as it follows the version in a sentence: "in the Claude app",
        /// "at ~/.local/bin/claude".
        let place: String
        /// nil for a copy whose version nobody could read.
        let version: ClaudeVersion?
    }

    let tier: ClaudeHookTier
    /// The copy that decides: the oldest whose version is known, if one of those that allow no more
    /// than `tier` has one.
    let deciding: Copy?
    /// What the newest copy would allow if it were alone.
    let highest: ClaudeHookTier
    /// More than one copy was found: a version alone does not say which of them is meant.
    let hasSeveralCopies: Bool

    /// No copy was found, or nobody has looked yet: the base set, right for every version.
    static let unknown = ClaudeHookAllowance(copies: [])

    init(copies: [Copy]) {
        let tiers = copies.map { ClaudeHookTier.allowed(by: $0.version) }
        let lowest = tiers.min() ?? .base
        let least = copies.filter { ClaudeHookTier.allowed(by: $0.version) == lowest }
        let oldest = least.compactMap(\.version).min()
        tier = lowest
        highest = tiers.max() ?? .base
        hasSeveralCopies = copies.count > 1
        deciding = least.first { $0.version == oldest } ?? least.first
    }
}

/// The line under the hooks in Settings, where the installed set and the one Claude Code may get are
/// not the same, or an older copy keeps the set small; nil where there is nothing to say.
enum ClaudeHookOffer {
    static func text(installed: ClaudeHookTier?, allowed: ClaudeHookAllowance) -> String? {
        guard let installed else { return nil }
        if installed < allowed.tier { return "Update to show \(added(from: installed, to: allowed.tier))" }
        guard let copy = allowed.deciding, let version = copy.version else { return nil }
        if installed > allowed.tier {
            let which = allowed.hasSeveralCopies ? "\(version.text) \(copy.place)" : version.text
            return "Claude Code \(which) does not know all of these hooks. Update writes the ones it knows."
        }
        guard allowed.highest > allowed.tier else { return nil }
        return "Claude Code \(version.text) \(copy.place) is older and keeps \(added(from: allowed.tier, to: allowed.highest)) off."
    }

    /// Whether Update has something to write: more hooks, or fewer when the version that decides is
    /// known to be older than they are.
    static func hasUpdate(installed: ClaudeHookTier?, allowed: ClaudeHookAllowance) -> Bool {
        guard let installed else { return false }
        return installed < allowed.tier || (installed > allowed.tier && allowed.deciding?.version != nil)
    }

    /// What the rows show with the higher set and not with the lower.
    private static func added(from lower: ClaudeHookTier, to higher: ClaudeHookTier) -> String {
        switch (lower, higher) {
        case (.base, .full): return "errors and interrupts"
        case (.base, _): return "errors"
        default: return "interrupts"
        }
    }
}

/// Our entries in `~/.claude/settings.json`, from one read. `tier` is nil unless they are exactly
/// one set.
struct ClaudeHooksInstall: Equatable, Sendable {
    let status: HookInstallStatus
    let tier: ClaudeHookTier?
}
