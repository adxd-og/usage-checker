import Combine
import Foundation

/// What became of a request, said on the session's row for a moment (UX pass 2026-12-23 § U1, O21).
struct AgentRowTrace: Equatable, Sendable {
    enum Kind: Equatable, Sendable {
        case allowed, denied, backInTerminal
    }

    let kind: Kind
    /// The request the line is about: the row keeps showing it, so nothing shrinks under the
    /// pointer that has just pressed Allow.
    let request: PendingPermission?
}

enum AgentRowTraceRules {
    static func kind(_ resolution: PermissionResolution) -> AgentRowTrace.Kind {
        switch resolution {
        case .answered(.allow): .allowed
        case .answered(.deny): .denied
        case .releasedForPresence, .expired: .backInTerminal
        }
    }

    static func text(_ kind: AgentRowTrace.Kind) -> String {
        switch kind {
        case .allowed: "Allowed"
        case .denied: "Denied"
        case .backInTerminal: "Back in the terminal"
        }
    }

    static func duration(_ kind: AgentRowTrace.Kind) -> TimeInterval {
        switch kind {
        case .allowed, .denied, .backInTerminal: 2
        }
    }
}

/// The lines standing now, by session id. A model and not a view's state: the island can close
/// and reopen, and the Dashboard shows the same line. In memory only.
@MainActor
final class AgentRowTraces: ObservableObject {
    static let shared = AgentRowTraces()

    /// Runs a block after a delay; the tests hand in their own clock.
    typealias After = @MainActor (TimeInterval, @escaping @MainActor () -> Void) -> Void

    @Published private(set) var bySession: [String: AgentRowTrace] = [:]
    /// Which line each session's row shows, so a timer takes away only its own.
    private var tickets: [String: Int] = [:]
    private var lastTicket = 0
    private let after: After

    init(after: @escaping After = AgentRowTraces.sleep) {
        self.after = after
    }

    func show(_ trace: AgentRowTrace, for sessionID: String) {
        lastTicket += 1
        let ticket = lastTicket
        tickets[sessionID] = ticket
        bySession[sessionID] = trace
        after(AgentRowTraceRules.duration(trace.kind)) { [weak self] in
            guard let self, self.tickets[sessionID] == ticket else { return }
            self.clear(sessionID)
        }
    }

    func clear(_ sessionID: String) {
        tickets.removeValue(forKey: sessionID)
        guard bySession[sessionID] != nil else { return }
        bySession.removeValue(forKey: sessionID)
    }

    static func sleep(_ delay: TimeInterval, _ run: @escaping @MainActor () -> Void) {
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(delay))
            run()
        }
    }
}
