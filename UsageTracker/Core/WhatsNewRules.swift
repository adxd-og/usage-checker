/// What a card lets you do without leaving the window (features 4.5 § F9).
enum WhatsNewControl: String, CaseIterable, Sendable {
    /// A button: Claude Code's hooks, when the installed ones are older.
    case updateHooks
    /// Switches, each a setting of its own.
    case limitAlerts, answerKeys, heatGuard
}

/// One thing a release brought: a title, one sentence, and at most one control.
struct WhatsNewCard: Equatable, Identifiable, Sendable {
    let title: String
    let text: String
    var control: WhatsNewControl? = nil

    var id: String { title }
}

struct WhatsNewRelease: Equatable, Identifiable, Sendable {
    let version: ReleaseVersion
    /// Empty for a release that deliberately has none.
    let cards: [WhatsNewCard]

    var id: ReleaseVersion { version }
}

/// When What's new opens and which cards it has (features 4.5 § F9). Pure.
enum WhatsNewRules {
    static let mostCards = 5

    enum Action: Equatable, Sendable {
        case show([WhatsNewRelease])
        /// Nothing to show, now or later: the running version is stored as seen.
        case markOnly
        /// Nothing, and no mark: there is none to write, or a later launch decides.
        case nothing
    }

    /// `stored` is the version whose news was last seen; 4.4 and earlier wrote none. With no mark a
    /// tour that was seen tells an update from a fresh install.
    static func action(
        stored: String?, current: String?, hasSeenOnboarding: Bool, cards: [WhatsNewRelease]
    ) -> Action {
        guard let current = current.flatMap({ ReleaseVersion($0) }) else { return .nothing }
        let stored = stored.flatMap { ReleaseVersion($0) }
        if let stored, stored >= current { return .nothing }
        let missed = newest(in: cards.filter { release in
            release.version <= current && stored.map { release.version > $0 } ?? true
        })
        guard !missed.isEmpty else { return .markOnly }
        guard hasSeenOnboarding else { return stored == nil ? .markOnly : .nothing }
        return .show(missed)
    }

    /// The same at launch, where one thing opens by itself at most: a launch in which the island
    /// opened to say where the menu bar icon went keeps the cards for the next one.
    static func launch(
        stored: String?, current: String?, hasSeenOnboarding: Bool, islandOpened: Bool, cards: [WhatsNewRelease]
    ) -> Action {
        let answer = Self.action(
            stored: stored, current: current, hasSeenOnboarding: hasSeenOnboarding, cards: cards
        )
        if islandOpened, case .show = answer { return .nothing }
        return answer
    }

    /// What to store once the window was shown, or there was nothing to show; nil where the stored
    /// mark stays: it is this version's already, or a newer one's.
    static func mark(stored: String?, current: String?) -> String? {
        guard let current, let running = ReleaseVersion(current) else { return nil }
        if let stored = stored.flatMap({ ReleaseVersion($0) }), stored >= running { return nil }
        return current
    }

    /// Where the mark is stored. A Debug copy has a mark of its own in the preferences it shares with
    /// the installed one, so that neither uses up the other's cards.
    static func markKey(isDebugBuild: Bool) -> String {
        isDebugBuild ? "whatsNewSeenVersionDebug" : "whatsNewSeenVersion"
    }

    /// The table for this Mac: without the heat guard's card where Settings does not offer keep
    /// awake. Comes before the five are counted.
    static func offered(_ releases: [WhatsNewRelease], keepAwakeIsOffered: Bool) -> [WhatsNewRelease] {
        guard !keepAwakeIsOffered else { return releases }
        return releases.map { release in
            WhatsNewRelease(version: release.version, cards: release.cards.filter { $0.control != .heatGuard })
        }
    }

    /// What a window holds: the newest release first, five cards at most, without the releases that
    /// have none left. A launch asks for the releases that were missed; the row in Settings asks for
    /// the whole table, whichever release is running, so it has every card a launch showed.
    static func newest(in releases: [WhatsNewRelease]) -> [WhatsNewRelease] {
        var room = mostCards
        return releases.sorted { $0.version > $1.version }.compactMap { release in
            let cards = Array(release.cards.prefix(room))
            room -= cards.count
            return cards.isEmpty ? nil : WhatsNewRelease(version: release.version, cards: cards)
        }
    }
}
