/// One press does one thing (features 4.5 § F7). Which keys are down, as far as macOS has said: it may
/// repeat a held key, and it does not report the release of a key given back in the meantime.
struct HotkeyPresses: Equatable {
    enum Press: Equatable, Sendable {
        case new
        /// A held key told again. Its press has done, or said, what there was to do.
        case repeated
        /// Down since before the key was last asked for: held from one request to the next, or let go
        /// unseen and pressed again with ⌃⌥⌘ kept down. Which of the two is not known.
        case stillDown
    }

    /// The keys that are down, and what one more press of each is.
    private var down: [Hotkey: Press] = [:]

    mutating func pressed(_ key: Hotkey) -> Press {
        if let again = down[key] { return again }
        down[key] = .repeated
        return .new
    }

    mutating func released(_ key: Hotkey) { down[key] = nil }

    /// macOS has been asked for the key again. With ⌃⌥⌘ not all pressed it cannot be down.
    mutating func registered(_ key: Hotkey, chordIsDown: Bool) {
        guard down[key] != nil else { return }
        down[key] = chordIsDown ? .stillDown : nil
    }
}
