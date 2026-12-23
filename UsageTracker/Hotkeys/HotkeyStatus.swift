import Combine
import Foundation

/// The keys macOS would not give, for the rows in Settings (features 4.5 § F7). In memory: the next
/// launch asks again.
@MainActor
final class HotkeyStatus: ObservableObject {
    static let shared = HotkeyStatus()

    @Published private(set) var refusals: [Hotkey: OSStatus] = [:]

    /// macOS was asked for `key` and answered `status`.
    func tried(_ key: Hotkey, _ status: OSStatus) {
        let refusal = status == noErr ? nil : status
        if refusals[key] != refusal { refusals[key] = refusal }
    }

    /// Their switch went off.
    func forget(_ keys: [Hotkey]) {
        for key in keys where refusals[key] != nil { refusals[key] = nil }
    }
}
