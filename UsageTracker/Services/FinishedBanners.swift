import Foundation

/// The "finished" banners that wait for their moment (spec 2026-12-23 features 4.5 § F5). A session
/// that works or asks again before it gets none.
@MainActor
final class FinishedBanners {
    private let after: AgentRowTraces.After
    private let send: @MainActor (AgentSession) -> Void
    /// Which banner each session waits for, so a timer sends only its own.
    private var tickets: [String: Int] = [:]
    private var lastTicket = 0

    init(
        after: @escaping AgentRowTraces.After = AgentRowTraces.sleep,
        send: @escaping @MainActor (AgentSession) -> Void
    ) {
        self.after = after
        self.send = send
    }

    func finished(_ session: AgentSession) {
        let delay = TurnEndRules.finishedDelay(for: session.source)
        guard delay > 0 else {
            send(session)
            return
        }
        lastTicket += 1
        let ticket = lastTicket
        tickets[session.id] = ticket
        after(delay) { [weak self] in
            guard let self, self.tickets[session.id] == ticket else { return }
            self.tickets.removeValue(forKey: session.id)
            self.send(session)
        }
    }

    /// The agents' list as it changes. A session that left it has finished all the same.
    func follow(_ sessions: [AgentSession]) {
        guard !tickets.isEmpty else { return }
        for session in sessions where session.state == .working || session.state == .needsYou {
            tickets.removeValue(forKey: session.id)
        }
    }
}
