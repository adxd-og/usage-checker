import SwiftUI
import AppKit

/// What a double-click on the dashboard's top strip does. The scene hides the title bar
/// (`.windowStyle(.hiddenTitleBar)` in `UsageTrackerApp`), and a window styled so moves
/// under a press on its top strip but does nothing on a double-click: the strip is the
/// content's, not AppKit's title bar. These rules give it the title bar's answer, the
/// one AppKit gives on an ordinary title bar (measured 2026-12-23): the Mac's
/// "Double-click a window's title bar to" setting says "Minimize" or "None", and any
/// other word, or none, zooms.
enum TitleBarDoubleClickRules {
    enum Action: Equatable {
        case zoom
        case minimize
        case nothing
    }

    /// The setting's key in the user's defaults, the one AppKit reads.
    static let settingKey = "AppleActionOnDoubleClick"

    /// What one press does; `.nothing` leaves the press to the window. Only the second
    /// press of a double-click counts, inside the strip (`distanceFromTop` runs down
    /// from the window's top edge), off the three window buttons and not in full
    /// screen, where there is no title bar.
    nonisolated static func action(
        clickCount: Int,
        distanceFromTop: CGFloat,
        stripHeight: CGFloat,
        isOnWindowButton: Bool,
        isFullScreen: Bool,
        setting: String?
    ) -> Action {
        guard clickCount == 2,
              distanceFromTop >= 0, distanceFromTop < stripHeight,
              !isOnWindowButton, !isFullScreen
        else { return .nothing }
        switch setting {
        case "Minimize": return .minimize
        case "None": return .nothing
        default: return .zoom
        }
    }
}

/// Gives the dashboard's top strip a title bar's double-click (`TitleBarDoubleClickRules`,
/// `DashboardShellLayout.titleStripHeight`). A press on the strip never reaches a view
/// placed there, so it is read where the app hands out its events, and answered for
/// this view's window alone. A single press goes on untouched: the window still moves
/// by its strip. Placed as a background, it takes no space.
struct TitleBarDoubleClick: NSViewRepresentable {
    func makeNSView(context: Context) -> MonitorView {
        MonitorView()
    }

    func updateNSView(_ nsView: MonitorView, context: Context) {}

    static func dismantleNSView(_ nsView: MonitorView, coordinator: ()) {
        nsView.stopMonitoring()
    }

    final class MonitorView: NSView {
        private var monitor: Any?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            stopMonitoring()
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { [weak self] event in
                guard let self else { return event }
                return self.passedOn(event)
            }
        }

        func stopMonitoring() {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
        }

        /// The event to hand on, or nil when the press was the strip's double-click and
        /// has been answered.
        private func passedOn(_ event: NSEvent) -> NSEvent? {
            guard let window, event.window === window else { return event }
            let point = event.locationInWindow
            let buttons: [NSWindow.ButtonType] = [.closeButton, .miniaturizeButton, .zoomButton]
            let isOnWindowButton = buttons.contains { type in
                guard let button = window.standardWindowButton(type) else { return false }
                return button.convert(button.bounds, to: nil).contains(point)
            }
            let action = TitleBarDoubleClickRules.action(
                clickCount: event.clickCount,
                distanceFromTop: window.frame.height - point.y,
                stripHeight: DashboardShellLayout.titleStripHeight(atX: point.x),
                isOnWindowButton: isOnWindowButton,
                isFullScreen: window.styleMask.contains(.fullScreen),
                setting: UserDefaults.standard.string(forKey: TitleBarDoubleClickRules.settingKey)
            )
            switch action {
            case .zoom:
                window.zoom(nil)
                return nil
            case .minimize:
                window.miniaturize(nil)
                return nil
            case .nothing:
                return event
            }
        }
    }
}
