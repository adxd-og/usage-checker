import Combine
import Foundation

/// Asking macOS for Claude Code's keychain item (spec 2026-12-23 UX pass § U3, O11 and O17): one
/// request at a time, off the main thread, its answer shared by every place that has the button, so
/// it is still there when a click in the dialog closed the island. The words are
/// `AdvancedSettingsCopy.keychainNote`'s.
@MainActor
final class ClaudeKeychainAccessModel: ObservableObject {
    enum Phase: Equatable, Sendable {
        case idle
        /// macOS's dialog is up, or about to be.
        case asking
        case granted
        /// The read's own words.
        case failed(String)
    }

    static let shared = ClaudeKeychainAccessModel(
        grant: { try ClaudeOAuthProvider.forceKeychainRead() },
        readSilently: { ClaudeKeychainReader.readItemSilently() },
        refresh: { AppState.shared.refreshNow() },
        refused: { AppState.shared.runPendingRefresh() }
    )

    @Published private(set) var phase: Phase = .idle
    /// Whether Brioche can read the item now, without a dialog; nil until something looked.
    @Published private(set) var isReadable: Bool?
    /// Takes "Access granted" away after a beat.
    private(set) var clearing: Task<Void, Never>?

    private let grant: @Sendable () throws -> Void
    private let readSilently: @Sendable () -> ClaudeSourceRead
    private let refresh: @MainActor () -> Void
    /// The dialog was denied or dismissed: whatever waited for it may run.
    private let refused: @MainActor () -> Void
    private let grantedStays: Duration

    init(
        grant: @escaping @Sendable () throws -> Void,
        readSilently: @escaping @Sendable () -> ClaudeSourceRead,
        refresh: @escaping @MainActor () -> Void,
        refused: @escaping @MainActor () -> Void = {},
        grantedStays: Duration = .seconds(5)
    ) {
        self.grant = grant
        self.readSilently = readSilently
        self.refresh = refresh
        self.refused = refused
        self.grantedStays = grantedStays
    }

    /// While this is true no poll starts (`AppState.refreshCall`): the dialog holds the lock every
    /// keychain read of the app waits on, and a poll's first read is on the main thread.
    var isAsking: Bool { phase == .asking }

    /// The button. A press while the dialog is up does nothing.
    func requestAccess() async {
        guard !isAsking else { return }
        clearing?.cancel()
        phase = .asking
        let grant = grant
        let failure: String? = await Task.detached(priority: .userInitiated) {
            do {
                try grant()
                return nil
            } catch {
                return error.localizedDescription
            }
        }.value
        isReadable = failure == nil
        if let failure {
            phase = .failed(failure)
            refused()
            return
        }
        phase = .granted
        refresh()
        let stays = grantedStays
        clearing = Task { [weak self] in
            try? await Task.sleep(for: stays)
            guard !Task.isCancelled, self?.phase == .granted else { return }
            self?.phase = .idle
        }
    }

    /// Looks without a dialog, for the tour's card.
    func check() async {
        forgetFailure()
        let readSilently = readSilently
        let read = await Task.detached(priority: .userInitiated) { readSilently() }.value
        isReadable = Self.isReadable(read)
    }

    /// An old failure is not news to a page that has just opened.
    func forgetFailure() {
        if case .failed = phase { phase = .idle }
    }

    nonisolated static func isReadable(_ read: ClaudeSourceRead) -> Bool {
        if case .found = read { return true }
        return false
    }
}
