import AppKit
import SwiftUI

/// When a window that outlives its close is opened: at the first time it turns key, and at the first
/// time after each close. Turning key again in between is a click on it.
struct WindowOpenings {
    enum Event { case becameKey, closed }

    private var isOpen = false

    mutating func isOpening(_ event: Event) -> Bool {
        let opens = event == .becameKey && !isOpen
        isOpen = event == .becameKey
        return opens
    }
}

/// Calls `onOpen` each time the window this view sits in is opened. SwiftUI keeps a closed window
/// and its views, so `.task` and `.onAppear` run for the first opening alone. Placed as a
/// background, it takes no space.
struct WindowOpeningReader: NSViewRepresentable {
    let onOpen: @MainActor () -> Void

    func makeNSView(context: Context) -> ObserverView {
        let view = ObserverView()
        view.onOpen = onOpen
        return view
    }

    func updateNSView(_ nsView: ObserverView, context: Context) {
        nsView.onOpen = onOpen
    }

    static func dismantleNSView(_ nsView: ObserverView, coordinator: ()) {
        nsView.stopObserving()
    }

    final class ObserverView: NSView {
        var onOpen: (@MainActor () -> Void)?
        private var openings = WindowOpenings()
        private var observers: [NSObjectProtocol] = []

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            stopObserving()
            guard let window else { return }
            openings = WindowOpenings()
            observe(NSWindow.didBecomeKeyNotification, of: window, as: .becameKey)
            observe(NSWindow.willCloseNotification, of: window, as: .closed)
            if window.isKeyWindow { take(.becameKey) }
        }

        func stopObserving() {
            for observer in observers { NotificationCenter.default.removeObserver(observer) }
            observers = []
        }

        private func observe(_ name: Notification.Name, of window: NSWindow, as event: WindowOpenings.Event) {
            observers.append(NotificationCenter.default.addObserver(
                forName: name, object: window, queue: .main
            ) { [weak self] _ in
                // Delivered on the main queue by contract; say so to the compiler.
                MainActor.assumeIsolated { self?.take(event) }
            })
        }

        private func take(_ event: WindowOpenings.Event) {
            if openings.isOpening(event) { onOpen?() }
        }
    }
}
