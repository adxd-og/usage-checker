import Foundation

/// The agents list under the pointer (UX pass 2026-12-23 § U1, O2). A row carries Allow and Deny,
/// so none may take another's place between the look and the click: from the pointer's arrival to
/// its leaving the order stands, whatever the sessions do, and no row gets shorter. A row may grow,
/// so a new request is seen. Each row shows what its session is doing now.
struct AgentRowHold: Equatable {
    /// The rows as last shown under the pointer; empty while it is elsewhere.
    private var frozen: [AgentSession] = []
    private var pointerInside = false
    /// What else holds the list, wherever the pointer is: a row's open menu, and the fields in which
    /// projects are being named, by session id (spec 2026-12-23 features 4.5 § F8).
    private enum Pin: Hashable { case menu, field(String) }
    private var pins: Set<Pin> = []
    private var isHeld: Bool { pointerInside || !pins.isEmpty }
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
        guard scope == self.scope else { return live }
        // The last session ended under an open field: its row stays while the name is typed.
        if live.isEmpty { return frozen.filter { pins.contains(.field($0.id)) }.map(Self.departed) }
        return Self.shown(live: live, frozen: frozen, pointerInside: isHeld)
    }

    mutating func pointer(
        inside: Bool, live: [AgentSession], scope: String, heights: [String: CGFloat] = [:]
    ) {
        hold(live: live, scope: scope, heights: heights) { $0.pointerInside = inside }
    }

    /// A menu opened or closed. macOS says so of every menu: only one opened with the pointer in the
    /// list can be a row's.
    mutating func menu(open: Bool, live: [AgentSession], scope: String, heights: [String: CGFloat] = [:]) {
        guard !open || pointerInside else { return }
        hold(live: live, scope: scope, heights: heights) {
            $0.pins = open ? $0.pins.union([.menu]) : $0.pins.subtracting([.menu])
        }
    }

    /// The field under a row opened or closed. It takes space and gives it back as the row's text does.
    mutating func naming(
        _ id: String, _ open: Bool, live: [AgentSession], scope: String, heights: [String: CGFloat] = [:]
    ) {
        if open {
            hold(live: live, scope: scope, heights: heights) { $0.pins.insert(.field(id)) }
            disclosed(id, open: true)
        } else {
            disclosed(id, open: false)
            hold(live: live, scope: scope, heights: heights) { $0.pins.remove(.field(id)) }
        }
    }

    /// The first reason to stand freezes the list as it is, and the last one to go lets it live.
    private mutating func hold(
        live: [AgentSession], scope: String, heights: [String: CGFloat], _ change: (inout AgentRowHold) -> Void
    ) {
        let wasHeld = isHeld
        change(&self)
        guard isHeld != wasHeld else { return }
        frozen = isHeld ? live : []
        floors = isHeld ? heights : [:]
        closedFloors = [:]
        self.scope = scope
    }

    /// The sessions changed: what is on screen now is what stands from here on. Another list
    /// starts with its own order and its own heights.
    mutating func changed(live: [AgentSession], scope: String, heights: [String: CGFloat] = [:]) {
        guard isHeld else { return }
        frozen = rows(live: live, scope: scope)
        guard scope != self.scope else { return }
        floors = heights
        closedFloors = [:]
        self.scope = scope
    }

    /// The least to draw this row at; nil when it may take what it needs.
    func floor(_ id: String, scope: String) -> CGFloat? {
        isHeld && scope == self.scope ? floors[id] : nil
    }

    /// A row was laid out at a new height. Only growth counts: while a row shrinks after its text
    /// was closed, every step of the way is a new height too.
    mutating func measured(_ id: String, from old: CGFloat?, to new: CGFloat) {
        guard isHeld, new > old ?? 0, new > floors[id] ?? 0 else { return }
        floors[id] = new
    }

    /// The user opened or closed a row's text: the row goes back to the height it had before.
    mutating func disclosed(_ id: String, open: Bool) {
        guard isHeld else { return }
        if open {
            // With the text and the field both open, the height before the first of them.
            closedFloors[id] = closedFloors[id] ?? floors[id]
        } else {
            floors[id] = closedFloors.removeValue(forKey: id)
        }
    }
}
