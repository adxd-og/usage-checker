import Accessibility
import AppKit
import Combine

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

    /// Whether the island closes after a jump from it. A failed jump keeps it open, with its line.
    /// cmux in front without the session's tab does so once in a launch: with cmux's socket at its
    /// default setting every click ends that way.
    static func closesIsland(after outcome: SessionActivator.JumpOutcome, tabLineSaid: Bool) -> Bool {
        switch outcome {
        case .landed: true
        case .withoutTab: tabLineSaid
        case .openedFolder, .nothingToOpen, .stayedBehind: false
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

    /// What VoiceOver says as the line appears; nil for a jump's, which comes with another app.
    static func announcement(_ kind: AgentRowTrace.Kind) -> String? {
        endsAHold(kind) ? text(kind) : nil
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
    /// The sessions whose last jump brought cmux forward without their tab, for the rows' help.
    @Published private(set) var missedTabs: Set<String> = []
    /// The island has stayed open for that once since the app started.
    private var tabLineSaid = false
    private let after: After
    private let announce: Announce

    /// Says a line aloud; the tests hand in a list.
    typealias Announce = @MainActor (String) -> Void

    init(after: @escaping After = AgentRowTraces.sleep, announce: @escaping Announce = AgentRowTraces.speak) {
        self.after = after
        self.announce = announce
    }

    func show(_ trace: AgentRowTrace, for sessionID: String) {
        lastTicket += 1
        let ticket = lastTicket
        tickets[sessionID] = ticket
        bySession[sessionID] = trace
        if let words = AgentRowTraceRules.announcement(trace.kind) { announce(words) }
        after(AgentRowTraceRules.duration(trace.kind)) { [weak self] in
            guard let self, self.tickets[sessionID] == ticket else { return }
            self.clear(sessionID)
        }
    }

    /// A jump's end, for the row it began on.
    func jumpEnded(_ outcome: SessionActivator.JumpOutcome, for sessionID: String) {
        remember(outcome, for: sessionID)
        showLine(of: outcome, for: sessionID)
    }

    /// The end of a jump from the island (a row in it, the pet, an ear). Returns whether the island
    /// closes; when it closes on cmux without its tab, the row's help has the words.
    func islandJumpEnded(_ outcome: SessionActivator.JumpOutcome, for sessionID: String) -> Bool {
        let closes = AgentRowTraceRules.closesIsland(after: outcome, tabLineSaid: tabLineSaid)
        remember(outcome, for: sessionID)
        showLine(of: closes ? .landed : outcome, for: sessionID)
        if outcome == .withoutTab { tabLineSaid = true }
        return closes
    }

    /// A tab that a later jump did select is no longer missed. Any other end says nothing of it.
    private func remember(_ outcome: SessionActivator.JumpOutcome, for sessionID: String) {
        if outcome == .withoutTab, !missedTabs.contains(sessionID) {
            missedTabs.insert(sessionID)
        } else if outcome == .landed, missedTabs.contains(sessionID) {
            missedTabs.remove(sessionID)
        }
    }

    /// One that landed takes an earlier jump's line away and leaves a decision's.
    private func showLine(of outcome: SessionActivator.JumpOutcome, for sessionID: String) {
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

    /// High priority: the button that had the focus has just gone, and VoiceOver speaks about the
    /// next element at the same moment.
    static func speak(_ words: String) {
        guard NSWorkspace.shared.isVoiceOverEnabled else { return }
        var line = AttributedString(words)
        line.accessibilitySpeechAnnouncementPriority = .high
        AccessibilityNotification.Announcement(line).post()
    }
}
