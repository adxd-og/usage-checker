import SwiftUI

/// Who opened the window, and with that which keys close it (features 4.5 § F9). Its button and ⌘W
/// close it either way.
enum WhatsNewOpener: Sendable {
    /// The first launch after an update.
    case launch
    /// The row in Settings › General.
    case settings

    /// None for a window that opened by itself: it can come up under a Return or an Esc meant for the
    /// app in front, and would be gone unread.
    var closingKeys: [KeyboardShortcut] {
        switch self {
        case .launch: return []
        case .settings: return [.defaultAction, .cancelAction]
        }
    }

    /// Whether a control has the keyboard as the window comes up. None in a window that opened by
    /// itself: with Keyboard navigation on, macOS hands the keyboard to a control, and a Space meant
    /// for the app in front would press it.
    var givesAControlTheKeyboard: Bool {
        switch self {
        case .launch: return false
        case .settings: return true
        }
    }
}

/// The window as its controller uses it, so that a test can hand it a plain object.
@MainActor
protocol WhatsNewWindowing: AnyObject {
    /// On screen, in front, with the keyboard.
    func bringForward()
}

/// Shows What's new (features 4.5 § F9): by itself at the first launch after an update, and from
/// Settings › General. One window at a time, dropped when it closes: a closed window is only hidden,
/// and on macOS 27 text made in a hidden one drew upside down.
@MainActor
final class WhatsNewWindowController {
    struct Ports {
        var storedVersion: @MainActor () -> String?
        var store: @MainActor (String) -> Void
        var runningVersion: @MainActor () -> String?
        /// The table, less the cards this Mac is not offered.
        var releases: @MainActor () -> [WhatsNewRelease]
        /// `onClose`: the window has closed, by any way out.
        var makeWindow: @MainActor (
            _ releases: [WhatsNewRelease], _ openedBy: WhatsNewOpener, _ onClose: @escaping @MainActor () -> Void
        ) -> any WhatsNewWindowing
    }

    private let ports: Ports
    private(set) var window: (any WhatsNewWindowing)?

    init(ports: Ports) {
        self.ports = ports
    }

    /// Once per launch, with the tour's state as the launch found it and whether the island opened
    /// by itself. `beat` lets the first numbers land, as the tour and the island do.
    func appLaunched(
        hasSeenOnboarding: Bool, islandOpened: Bool,
        beat: @MainActor () async -> Void = { try? await Task.sleep(for: .seconds(0.6)) }
    ) async {
        let action = WhatsNewRules.launch(
            stored: ports.storedVersion(), current: ports.runningVersion(),
            hasSeenOnboarding: hasSeenOnboarding, islandOpened: islandOpened, cards: ports.releases()
        )
        switch action {
        case .nothing:
            break
        case .markOnly:
            mark()
        case .show(let releases):
            await beat()
            show(releases, openedBy: .launch)
        }
    }

    /// The row in Settings: the newest cards of the table, whichever release is running.
    func showNewest() {
        show(WhatsNewRules.newest(in: ports.releases()), openedBy: .settings)
    }

    /// The window that is open comes forward with the cards and the keys it has.
    private func show(_ releases: [WhatsNewRelease], openedBy: WhatsNewOpener) {
        guard !releases.isEmpty else { return }
        if window == nil {
            window = ports.makeWindow(releases, openedBy) { [weak self] in self?.window = nil }
        }
        window?.bringForward()
        mark()
    }

    private func mark() {
        guard let version = WhatsNewRules.mark(stored: ports.storedVersion(), current: ports.runningVersion())
        else { return }
        ports.store(version)
    }
}
