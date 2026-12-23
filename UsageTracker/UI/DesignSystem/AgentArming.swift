import SwiftUI

/// When Allow and Deny answer (UX pass 2026-12-23 § U1, O2): not in the half second after their
/// request appeared or after something moved them, so a click meant for what stood there before does
/// nothing.
enum AgentArmingRules {
    static let delay: TimeInterval = 0.5

    /// `moments`: when the request appeared, and when its place last changed. They and `now` are
    /// seconds of one clock that only goes forward (`AgentArming.uptime`), so setting the Mac's
    /// time neither arms a button nor keeps it dead.
    static func isArmed(since moments: [TimeInterval], now: TimeInterval) -> Bool {
        moments.allSatisfy { now - $0 >= delay }
    }

    /// How strongly the two buttons are drawn.
    static func opacity(isArmed: Bool) -> Double { isArmed ? 1 : 0.4 }

    /// What VoiceOver adds to a button drawn faint. SwiftUI has it say "dimmed" only for a disabled
    /// button, and a disabled button would not answer, whatever the rule says.
    static func spokenState(isArmed: Bool) -> String { isArmed ? "" : "Not ready yet" }
}

/// Which of one list's requests are armed. Told the rows as they are drawn, it remembers when each
/// request appeared and when anything over its buttons last changed its height or its order.
struct AgentArming: Equatable {
    struct Row: Equatable {
        let id: String
        /// The request its buttons answer; nil without buttons.
        let requestID: String?
        let height: CGFloat
    }

    private struct Place: Equatable {
        let id: String
        let height: CGFloat
    }

    private struct Standing: Equatable {
        /// The rows over the buttons, their own included: its text stands over them.
        let above: [Place]
        let appeared: TimeInterval
        let moved: TimeInterval
    }

    private var standing: [String: Standing] = [:]
    /// The moment the buttons are drawn for.
    private var clock: TimeInterval = 0

    static var uptime: TimeInterval { ProcessInfo.processInfo.systemUptime }

    static func rows(_ sessions: [AgentSession], heights: [String: CGFloat]) -> [Row] {
        sessions.map { Row(id: $0.id, requestID: $0.pendingPermissionID, height: heights[$0.id] ?? 0) }
    }

    /// Whole points: a layout pass that moves a row by less moves nobody's click.
    mutating func update(_ rows: [Row], now: TimeInterval) {
        var above: [Place] = []
        var next: [String: Standing] = [:]
        for row in rows {
            above.append(Place(id: row.id, height: row.height.rounded()))
            guard let request = row.requestID else { continue }
            let known = standing[request]
            next[request] = known?.above == above
                ? known
                : Standing(above: above, appeared: known?.appeared ?? now, moved: now)
        }
        guard next != standing else { return }
        standing = next
        clock = now
    }

    mutating func tick(now: TimeInterval) { clock = now }

    /// As the button is drawn.
    func isArmed(_ requestID: String?) -> Bool { isArmed(requestID, now: clock) }

    /// A request nobody has reported is not armed.
    func isArmed(_ requestID: String?, now: TimeInterval) -> Bool {
        guard let requestID, let known = standing[requestID] else { return false }
        return AgentArmingRules.isArmed(since: [known.appeared, known.moved], now: now)
    }

    /// Whether a press at `now` answers. It asks the moments and never what was drawn, so a late
    /// drawing leaves no dead button. A request nobody has reported is met by the press itself:
    /// this one does nothing, and one half a second later answers.
    mutating func press(_ requestID: String, now: TimeInterval) -> Bool {
        guard standing[requestID] != nil else {
            standing[requestID] = Standing(above: [], appeared: now, moved: now)
            return false
        }
        return isArmed(requestID, now: now)
    }

    /// When the last button moved; what the clock waits from.
    var lastChange: TimeInterval { standing.values.map(\.moved).max() ?? 0 }

    /// Every button is lit: nothing to wait for.
    var isSettled: Bool { standing.keys.allSatisfy { isArmed($0, now: clock) } }
}

/// Tells `arming` how the rows stand, and lights the buttons once their half second is over. The
/// timer runs only while a button waits, and only for the look: a press asks `AgentArming.press`.
struct AgentArmingClock: ViewModifier {
    let rows: [AgentArming.Row]
    @Binding var arming: AgentArming

    func body(content: Content) -> some View {
        content
            .onChange(of: rows, initial: true) { _, rows in arming.update(rows, now: AgentArming.uptime) }
            .task(id: arming.lastChange) {
                while !arming.isSettled {
                    // A little over, so the first look finds the half second gone.
                    try? await Task.sleep(for: .seconds(AgentArmingRules.delay + 0.02))
                    guard !Task.isCancelled else { return }
                    arming.tick(now: AgentArming.uptime)
                }
            }
    }
}
