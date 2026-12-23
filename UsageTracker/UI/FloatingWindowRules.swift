import AppKit

/// Where the floating window opens and whether it comes back after a relaunch (spec 2026-12-23 UX
/// pass § U3, O27). Its place and its being open are the window's own state, not settings: Reset
/// all settings leaves them.
enum FloatingWindowRules {
    static let size = NSSize(width: 260, height: 130)
    static let margin: CGFloat = 20
    /// AppKit keeps the frame under this name.
    static let frameName = "BriocheFloatingWindow"
    static let openKey = "floatingWindowWasOpen"

    /// The place it was left in while some display shows its middle, else the main display's
    /// bottom-right corner; nil with no display at all.
    static func origin(saved: NSPoint?, visibleFrames: [NSRect], main: NSRect?) -> NSPoint? {
        if let saved {
            let middle = NSPoint(x: saved.x + size.width / 2, y: saved.y + size.height / 2)
            if visibleFrames.contains(where: { $0.contains(middle) }) { return saved }
        }
        return main.map { NSPoint(x: $0.maxX - size.width - margin, y: $0.minY + margin) }
    }

    static func wasOpen(in defaults: UserDefaults) -> Bool {
        defaults.bool(forKey: openKey)
    }

    static func remember(isOpen: Bool, in defaults: UserDefaults) {
        defaults.set(isOpen, forKey: openKey)
    }
}
