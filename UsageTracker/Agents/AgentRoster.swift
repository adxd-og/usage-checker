import Combine

/// Which agents have sessions, and which of those have one that waits for the user: all the
/// island's own body draws from the agent store (the needs-you dots, whether there is an agents
/// card). It publishes when one of the two sets changes, so the island does not redraw for a tool
/// call (UX pass 2026-12-23 § U1, O16). The rows are `IslandAgentsCard`'s.
@MainActor
final class AgentRoster: ObservableObject {
    @Published private(set) var present: Set<AgentSource> = []
    @Published private(set) var waiting: Set<AgentSource> = []

    func update(_ sessions: [AgentSession]) {
        let present = Self.present(in: sessions)
        if present != self.present { self.present = present }
        let waiting = Self.waiting(in: sessions)
        if waiting != self.waiting { self.waiting = waiting }
    }

    nonisolated static func present(in sessions: [AgentSession]) -> Set<AgentSource> {
        Set(sessions.map(\.source))
    }

    nonisolated static func waiting(in sessions: [AgentSession]) -> Set<AgentSource> {
        Set(sessions.filter { $0.state == .needsYou }.map(\.source))
    }
}
