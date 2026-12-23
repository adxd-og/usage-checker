import AppKit
import SwiftUI

/// The tour's window (spec 2026-12-23 UX pass § U3, O13). Every way out — Skip, Start tracking,
/// Esc, the red button — is the window closing, and the close alone marks the tour seen, asks for
/// notifications where nobody has, and lets the window go. Quitting Brioche with the tour open
/// closes nothing, so the tour comes back.
@MainActor
final class OnboardingWindowController: NSObject, NSWindowDelegate {
    private(set) var window: NSWindow?
    private let markSeen: @MainActor () -> Void
    private let askForNotifications: @MainActor () -> Void
    private let makeWindow: @MainActor (_ onFinish: @escaping () -> Void) -> NSWindow

    init(
        markSeen: @escaping @MainActor () -> Void = { SettingsStore.shared.hasSeenOnboarding = true },
        askForNotifications: @escaping @MainActor () -> Void = {
            Task { await NotificationLaunch.tourEnded(client: .live) }
        },
        makeWindow: @escaping @MainActor (_ onFinish: @escaping () -> Void) -> NSWindow = {
            OnboardingWindowController.tourWindow(onFinish: $0)
        }
    ) {
        self.markSeen = markSeen
        self.askForNotifications = askForNotifications
        self.makeWindow = makeWindow
    }

    func show() {
        NSApp.activate(ignoringOtherApps: true)
        currentWindow().makeKeyAndOrderFront(nil)
    }

    /// The tour that is open, or a new one from its first page.
    func currentWindow() -> NSWindow {
        if let window { return window }
        let window = makeWindow { [weak self] in self?.window?.close() }
        window.delegate = self
        self.window = window
        return window
    }

    func windowWillClose(_ notification: Notification) {
        guard let closing = notification.object as? NSWindow, closing === window else { return }
        markSeen()
        askForNotifications()
        window = nil
    }

    private static func tourWindow(onFinish: @escaping () -> Void) -> NSWindow {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 520, height: 480),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.title = "Welcome to Brioche"
        window.identifier = NSUserInterfaceItemIdentifier("onboarding")
        window.isReleasedWhenClosed = false
        window.contentViewController = NSHostingController(rootView: OnboardingView(onFinish: onFinish))
        window.center()
        return window
    }
}
