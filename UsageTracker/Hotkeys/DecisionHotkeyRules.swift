import CoreGraphics
import Foundation

/// What a press of Allow's or Deny's key does (features 4.5 § F7). The person pressing it may not be
/// looking at the request, so in every doubtful case it answers nothing.
enum DecisionHotkeyRules {
    /// Why a press answers nothing.
    enum Reason: Equatable, Sendable {
        case locked, nothingWaits
        /// In the half second after the waiting requests or agents changed, or made before they did.
        case early
        /// The one request is past its end and still listed.
        case expired
    }

    enum Action: Equatable, Sendable {
        case nothing(Reason)
        case answer(id: String, decision: PermissionDecision)
        case openIsland
    }

    /// `pending` as the broker lists it, `waiting` the agents that need you (`waiting(in:)`).
    /// `sinceChange`: how long both had stood when the key went down; below zero for a press made before
    /// one of them changed. Two requests or more open the island, also when one is past its end, and so
    /// does another agent that needs you with none held (its terminal is in front, its hold ran out, it
    /// asks a question): which one was meant is not known.
    static func action(
        pending: [PendingPermission], waiting: Set<String>, isLocked: Bool, sinceChange: TimeInterval,
        decision: PermissionDecision, now: Date = Date()
    ) -> Action {
        if isLocked { return .nothing(.locked) }
        guard let request = pending.first else { return .nothing(.nothingWaits) }
        guard sinceChange >= AgentArmingRules.delay else { return .nothing(.early) }
        guard pending.count == 1, waiting.isSubset(of: [request.sessionID]) else { return .openIsland }
        return request.expiresAt > now ? .answer(id: request.id, decision: decision) : .nothing(.expired)
    }

    /// The agents that need you, by session, as the agents list and `WaitingAnnouncer` count them.
    static func waiting(in sessions: [AgentSession]) -> Set<String> {
        Set(sessions.filter { $0.state == .needsYou }.map(\.id))
    }

    /// `presence`: the lock and the sleep the app has heard of. `session`: this login's own state
    /// (`CGSessionCopyCurrentDictionary`), for a lock older than the app and for a desktop switched to
    /// another user. The lock's key is not documented and may be absent; a session that does not say
    /// it is on the screen counts as locked.
    static func isLocked(presence: Bool, session: [String: Any]?) -> Bool {
        guard !presence, let session else { return true }
        let isOnScreen = session[kCGSessionOnConsoleKey as String] as? Bool ?? false
        let screenIsLocked = session["CGSSessionScreenIsLocked"] as? Bool ?? false
        return !isOnScreen || screenIsLocked
    }

    /// The two keys are other apps' whenever nothing waits.
    static func shouldRegister(enabled: Bool, pending: [PendingPermission]) -> Bool {
        enabled && !pending.isEmpty
    }

    /// Three moments of one clock (`AgentArming.uptime`). A press is as old as its event, so one that
    /// waited for the main thread behind a replaced request does not answer the new one. An event
    /// without a time is dated as it arrives.
    static func sinceChange(pressedAt: TimeInterval, changedAt: TimeInterval, uptime: TimeInterval) -> TimeInterval {
        (pressedAt > 0 ? pressedAt : uptime) - changedAt
    }
}
