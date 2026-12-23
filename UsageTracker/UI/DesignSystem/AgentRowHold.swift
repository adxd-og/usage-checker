import Foundation

/// The agents list under the pointer (UX pass 2026-12-23 § U1, O2). A row carries Allow and Deny,
/// so none may take another's place between the look and the click: from the pointer's arrival to
/// its leaving the order stands, whatever the sessions do, and no row gets shorter. A row may grow,
/// so a new request is seen. Each row shows what its session is doing now.
struct AgentRowHold: Equatable {
    /// The rows as last shown under the pointer; empty while it is elsewhere.
    private var frozen: [AgentSession] = []
    private var pointerInside = false
    /// Which list was frozen (`AgentsSection.scope`): another one is not shown in its order.
    private var scope = ""
    /// The least each row is drawn at under the pointer, by session id: its height when the pointer
    /// came, or what it has grown to since.
    private var floors: [String: CGFloat] = [:]
    /// What a row's floor was before its text was opened, to go back to when it is closed.
    private var closedFloors: [String: CGFloat] = [:]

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
        row.turnEnd = nil
        return row
    }

    func rows(live: [AgentSession], scope: String) -> [AgentSession] {
        Self.shown(live: live, frozen: scope == self.scope ? frozen : [], pointerInside: pointerInside)
    }

    mutating func pointer(
        inside: Bool, live: [AgentSession], scope: String, heights: [String: CGFloat] = [:]
    ) {
        guard inside != pointerInside else { return }
        pointerInside = inside
        frozen = inside ? live : []
        floors = inside ? heights : [:]
        closedFloors = [:]
        self.scope = scope
    }

    /// The sessions changed: what is on screen now is what stands from here on. Another list
    /// starts with its own order and its own heights.
    mutating func changed(live: [AgentSession], scope: String, heights: [String: CGFloat] = [:]) {
        guard pointerInside else { return }
        frozen = rows(live: live, scope: scope)
        guard scope != self.scope else { return }
        floors = heights
        closedFloors = [:]
        self.scope = scope
    }

    /// The least to draw this row at; nil when it may take what it needs.
    func floor(_ id: String, scope: String) -> CGFloat? {
        pointerInside && scope == self.scope ? floors[id] : nil
    }

    /// A row was laid out at a new height. Only growth counts: while a row shrinks after its text
    /// was closed, every step of the way is a new height too.
    mutating func measured(_ id: String, from old: CGFloat?, to new: CGFloat) {
        guard pointerInside, new > old ?? 0, new > floors[id] ?? 0 else { return }
        floors[id] = new
    }

    /// The user opened or closed a row's text: the row goes back to the height it had before.
    mutating func disclosed(_ id: String, open: Bool) {
        guard pointerInside else { return }
        if open {
            closedFloors[id] = floors[id]
        } else {
            floors[id] = closedFloors.removeValue(forKey: id)
        }
    }
}
