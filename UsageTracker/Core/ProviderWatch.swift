import Foundation

/// Which providers have stopped being watched, and when that is said (spec 2026-12-23 UX pass § U2,
/// O12): still out after six minutes, once until the next good reading. Fed every poll; the
/// notification centre and the preferences are the notifier's business.
struct ProviderWatch: Equatable, Sendable {
    /// What one poll asks of the notification centre.
    struct Step: Equatable, Sendable {
        /// The notification to send now.
        var banner: ProviderProblemCopy.Banner?
        /// The identifiers of notifications whose every provider is back.
        var withdrawn: [String] = []
    }

    /// Failing polls in a row, and when the first of them was.
    private struct Episode: Equatable, Sendable {
        var polls = 0
        var since: Date
    }

    /// However long the refresh interval, a provider that failed twice is not yet a lost one.
    static let polls = 3
    /// However short: Claude's own next try at a failed sign-in renewal comes first.
    static let settle: TimeInterval = ClaudeRenewalGate.cooldown + 60

    /// The announced providers by id, each with the identifier of the notification that named it.
    /// Kept across a relaunch; a provider's next good reading takes it out.
    private(set) var announced: [String: String]
    private var episodes: [String: Episode] = [:]
    /// The providers on screen that have given a good reading in this run.
    private var read: Set<String> = []
    private var lastPoll: Date?

    init(announced: [String: String] = [:]) {
        self.announced = announced
    }

    /// The Mac slept or was locked: what was counted before says nothing about now.
    mutating func restart() {
        episodes = [:]
    }

    /// One poll. With `speaks` false (quiet hours, the switch off, notifications not allowed) a
    /// provider that is due waits for the first poll that may speak.
    mutating func take(_ services: [ServiceSnapshot], now: Date, isOnline: Bool, speaks: Bool) -> Step {
        defer { lastPoll = now }
        guard isOnline else {
            // No provider was asked anything: the poll counts for nothing, nor do its minutes.
            let gap = max(0, now.timeIntervalSince(lastPoll ?? now))
            episodes = episodes.mapValues { Episode(polls: $0.polls, since: $0.since.addingTimeInterval(gap)) }
            return Step()
        }

        let shown = Set(services.map(\.id))
        episodes = episodes.filter { shown.contains($0.key) }
        read.formIntersection(shown)

        var out: [ServiceSnapshot] = []
        var isDue = false
        var back: Set<String> = []
        for service in services {
            switch service.state {
            case .ok:
                read.insert(service.id)
                episodes[service.id] = nil
                if let identifier = announced.removeValue(forKey: service.id) { back.insert(identifier) }
            case .notRunning, .unavailable:
                // Closed, or nothing to read it with: quiet states, which end no episode.
                episodes[service.id] = nil
            case .notSignedIn, .error:
                guard announced[service.id] == nil, read.contains(service.id) || service.isRetained else { continue }
                var episode = episodes[service.id] ?? Episode(since: now)
                episode.polls += 1
                episodes[service.id] = episode
                out.append(service)
                if episode.polls >= Self.polls, now.timeIntervalSince(episode.since) >= Self.settle { isDue = true }
            }
        }

        let stillOut = announced.filter { shown.contains($0.key) }.values
        var step = Step(withdrawn: back.subtracting(stillOut).sorted())
        // One notification for everything that is out: a lost network loses every provider at once.
        if speaks, isDue, let banner = ProviderProblemCopy.banner(for: out, at: now) {
            for service in out {
                announced[service.id] = banner.identifier
                episodes[service.id] = nil
            }
            step.banner = banner
        }
        return step
    }
}
