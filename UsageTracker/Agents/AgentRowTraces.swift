import Combine
import Foundation

/// What became of a request or of a jump, said on the session's row for a moment (UX pass 2026-12-23 § U1, O21, O25).
struct AgentRowTrace: Equatable, Sendable {
    enum Kind: Equatable, Sendable {
        case allowed, denied, backInTerminal
        /// A jump that did not reach the session's window.
        case openedFolder(SessionActivator.LostTerminal), nothingToOpen(SessionActivator.LostTerminal)
        case stayedBehind, withoutTab
    }

    let kind: Kind
    /// The request the line is about: the row keeps showing it, so nothing shrinks under the
    /// pointer that has just pressed Allow. nil for a jump.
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

    /// nil when it landed: the window in front says it.
    static func kind(_ outcome: SessionActivator.JumpOutcome) -> AgentRowTrace.Kind? {
        switch outcome {
        case .landed: nil
        case .openedFolder(let lost): .openedFolder(lost)
        case .nothingToOpen(let lost): .nothingToOpen(lost)
        case .stayedBehind: .stayedBehind
        case .withoutTab: .withoutTab
        }
    }

    /// A decision's line takes the buttons' place; a jump's can stand under them.
    static func endsAHold(_ kind: AgentRowTrace.Kind) -> Bool {
        switch kind {
        case .allowed, .denied, .backInTerminal: true
        case .openedFolder, .nothingToOpen, .stayedBehind, .withoutTab: false
        }
    }

    /// "Gone" only of a terminal that was known and no longer runs. The other words are the
    /// tooltip's (`AgentRowText.jumpHelp`).
    private static func terminal(_ lost: SessionActivator.LostTerminal) -> String {
        switch lost {
        case .gone: "Its terminal is gone"
        case .unknown: "Its terminal isn't known"
        }
    }

    static func text(_ kind: AgentRowTrace.Kind) -> String {
        switch kind {
        case .allowed: "Allowed"
        case .denied: "Denied"
        case .backInTerminal: "Back in the terminal"
        case .openedFolder(let lost): "\(terminal(lost)) — opened the folder"
        case .nothingToOpen(let lost): "\(terminal(lost)) — nothing to open"
        // Refused by macOS, or still behind after the last look: it runs, so it is not gone.
        case .stayedBehind: "Its terminal did not come to the front"
        case .withoutTab: "cmux came to the front but did not select the tab"
        }
    }

    /// Two seconds for a decision the user just made. Six for a jump, whose line has to outlast
    /// the Finder window that opened over it.
    static func duration(_ kind: AgentRowTrace.Kind) -> TimeInterval {
        endsAHold(kind) ? 2 : 6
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

    /// A jump's end. One that landed takes an earlier jump's line away and leaves a decision's.
    func jumpEnded(_ outcome: SessionActivator.JumpOutcome, for sessionID: String) {
        if let kind = AgentRowTraceRules.kind(outcome) {
            show(AgentRowTrace(kind: kind, request: nil), for: sessionID)
        } else if let standing = bySession[sessionID], !AgentRowTraceRules.endsAHold(standing.kind) {
            clear(sessionID)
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
