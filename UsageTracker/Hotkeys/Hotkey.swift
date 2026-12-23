import AppKit

/// The three fixed keys (features 4.5 § F7), by key code, so no keyboard layout moves them. The
/// numbers are Carbon's, written out: only `CarbonHotkeys` imports it, and a test compares them.
enum Hotkey: UInt32, CaseIterable, Sendable {
    /// The raw value is the id macOS hands back with a press.
    case allow = 1, deny, island

    /// The two that answer a request.
    static let answers: [Hotkey] = [.allow, .deny]

    var keyCode: UInt32 {
        switch self {
        case .allow: 36  // kVK_Return
        case .deny: 51  // kVK_Delete
        case .island: 49  // kVK_Space
        }
    }

    /// ⌃⌥⌘ as Carbon counts it: `controlKey | optionKey | cmdKey`.
    static let carbonModifiers: UInt32 = 0x1900
    /// The same three as AppKit reports them.
    static let modifiers: NSEvent.ModifierFlags = [.control, .option, .command]
    /// `eventHotKeyExistsErr`: another process holds the combination for itself.
    static let takenStatus: OSStatus = -9878

    var symbols: String {
        switch self {
        case .allow: "⌃⌥⌘↩"
        case .deny: "⌃⌥⌘⌫"
        case .island: "⌃⌥⌘Space"
        }
    }

    /// What the key answers a request with; nil for the island's.
    var decision: PermissionDecision? {
        switch self {
        case .allow: .allow
        case .deny: .deny
        case .island: nil
        }
    }
}

enum HotkeyPhase: Sendable {
    case pressed, released
}
