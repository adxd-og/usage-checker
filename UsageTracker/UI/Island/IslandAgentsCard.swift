import SwiftUI

/// The agents list in the island's lower row. The one part of the island's body that observes the
/// agent store, so an agent's event redraws this card and not the rings, the tiles and the header
/// around it (UX pass 2026-12-23 § U1, O16). Its host puts it in a card and measures it.
struct IslandAgentsCard: View {
    /// nil on All: every session, grouped by state. On a provider's page, that provider's.
    let source: AgentSource?
    let hooksInstalled: Bool
    let maxListHeight: CGFloat
    let onListGeometry: (AgentsListGeometry?) -> Void
    let onJumpStarted: @MainActor () -> (@MainActor @Sendable () -> Void)
    let onEnable: () -> Void

    @ObservedObject private var agents = AgentSessionStore.shared

    nonisolated static func sessions(_ all: [AgentSession], source: AgentSource?) -> [AgentSession] {
        guard let source else { return all }
        return all.filter { $0.source == source }
    }

    var body: some View {
        AgentsSection(
            sessions: Self.sessions(agents.sessions, source: source),
            grouped: source == nil,
            hooksInstalled: hooksInstalled,
            embedded: true,
            source: source,
            maxListHeight: maxListHeight,
            onListGeometry: onListGeometry,
            onJumpStarted: onJumpStarted,
            onEnable: onEnable
        )
    }
}
