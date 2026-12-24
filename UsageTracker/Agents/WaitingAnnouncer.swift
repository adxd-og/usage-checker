import Foundation

/// What VoiceOver says when an agent begins to wait for you while the island is open (spec 2026-12-23
/// UX pass § U6, S17). Its row changes in place, which VoiceOver does not say by itself.
struct WaitingAnnouncer {
    /// Who waited at the last reading; nil before the first.
    private var waiting: Set<String>?

    /// The sentence for `sessions` as they come in, nil when nobody new waits. The first reading and
    /// whatever changes while the island is closed are only remembered: the rows say those.
    mutating func line(for sessions: [AgentSession], islandOpen: Bool) -> String? {
        let now = sessions.filter { $0.state == .needsYou }
        defer { waiting = Set(now.map(\.id)) }
        guard let waiting, islandOpen else { return nil }
        let new = now.filter { !waiting.contains($0.id) }
        guard let first = new.first else { return nil }
        // Several at once are counted with those that waited already: the sentence says who waits now.
        return new.count == 1 ? PetMoodCopy.waitingLine(project: first.projectName) : PetMoodCopy.waitingAgents(now.count)
    }
}
