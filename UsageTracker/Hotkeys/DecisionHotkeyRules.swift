import CoreGraphics
import Foundation

/// What a press of Allow's or Deny's key does (features 4.5 § F7). The person pressing it may not be
/// looking at the request, so in every doubtful case it answers nothing.
enum DecisionHotkeyRules {
    /// Why a press answers nothing.
    enum Reason: Equatable, Sendable {
        case locked, nothingWaits
        /// In the half second after the waiting requests changed, or made before they did.
        case early
        /// The one request is past its end and still listed.
        case expired
    }

    enum Action: Equatable, Sendable {
        case nothing(Reason)
        case answer(id: String, decision: PermissionDecision)
        case openIsland
    }

    /// `pending` as the broker lists it. `sinceChange`: how long that list had stood when the key went
    /// down; below zero for a press made before it changed. Two or more open the island, also when one
    /// is past its end: which one was meant is not known.
    static func action(
        pending: [PendingPermission], isLocked: Bool, sinceChange: TimeInterval,
        decision: PermissionDecision, now: Date = Date()
    ) -> Action {
        if isLocked { return .nothing(.locked) }
        guard let request = pending.first else { return .nothing(.nothingWaits) }
        guard sinceChange >= AgentArmingRules.delay else { return .nothing(.early) }
        guard pending.count == 1 else { return .openIsland }
        return request.expiresAt > now ? .answer(id: request.id, decision: decision) : .nothing(.expired)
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
