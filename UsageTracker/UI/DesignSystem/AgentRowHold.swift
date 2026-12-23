import Foundation

/// The agents list under the pointer (UX pass 2026-12-23 § U1, O2). A row carries Allow and Deny,
/// so none may take another's place between the look and the click: from the pointer's arrival to
/// its leaving the order stands, whatever the sessions do. Only the order: each row shows what
/// its session is doing now.
struct AgentRowHold: Equatable {
    /// The rows as last shown under the pointer; empty while it is elsewhere.
    private var frozen: [AgentSession] = []
    private var pointerInside = false
    /// Which list was frozen (`AgentsSection.scope`): another one is not shown in its order.
    private var scope = ""

    /// The rows to draw. A new session goes under the ones that stand; one that has gone keeps
    /// its place (`departed`).
    static func shown(live: [AgentSession], frozen: [AgentSession], pointerInside: Bool) -> [AgentSession] {
        guard pointerInside, !live.isEmpty, !frozen.isEmpty else { return live }
        let now = Dictionary(live.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let standing = Set(frozen.map(\.id))
        return frozen.map { now[$0.id] ?? departed($0) } + live.filter { !standing.contains($0.id) }
    }

    /// A session that ended while its row was held in place: finished, with nothing to answer.
    static func departed(_ row: AgentSession) -> AgentSession {
        var row = row
        row.state = .done
        row.pendingPermissionID = nil
        row.attention = nil
        return row
    }

    func rows(live: [AgentSession], scope: String) -> [AgentSession] {
        Self.shown(live: live, frozen: scope == self.scope ? frozen : [], pointerInside: pointerInside)
    }

    mutating func pointer(inside: Bool, live: [AgentSession], scope: String) {
        guard inside != pointerInside else { return }
        pointerInside = inside
        frozen = inside ? live : []
        self.scope = scope
    }

    /// The sessions changed: what is on screen now is what stands from here on.
    mutating func changed(live: [AgentSession], scope: String) {
        guard pointerInside else { return }
        frozen = rows(live: live, scope: scope)
        self.scope = scope
    }
}
