import Carbon.HIToolbox
import Foundation

/// The only code that calls Carbon (features 4.5 § F7): AppKit has no global key without the
/// Accessibility permission, and `RegisterEventHotKey` needs none. It decides nothing; the numbers are
/// `Hotkey`'s and what a press does is `HotkeyController`'s.
///
/// Registered for Brioche alone: without that option macOS gives one combination to every app that
/// asks, so nothing is ever refused and two copies of Brioche would both act on one press.
@MainActor
final class CarbonHotkeys: HotkeyRegistering {
    var onEvent: (@MainActor (Hotkey, HotkeyPhase, TimeInterval) -> Void)?

    /// "BRCH": which hot keys of this process are these.
    private static let signature: OSType = 0x4252_4348
    private var handler: EventHandlerRef?
    private var references: [Hotkey: EventHotKeyRef] = [:]

    func register(_ key: Hotkey) -> OSStatus {
        guard references[key] == nil else { return noErr }
        let ready = installHandler()
        guard ready == noErr else { return ready }
        var reference: EventHotKeyRef?
        let status = RegisterEventHotKey(
            key.keyCode, Hotkey.carbonModifiers, EventHotKeyID(signature: Self.signature, id: key.rawValue),
            GetEventDispatcherTarget(), OptionBits(kEventHotKeyExclusive), &reference
        )
        if status == noErr { references[key] = reference }
        return status
    }

    func unregister(_ key: Hotkey) {
        guard let reference = references.removeValue(forKey: key) else { return }
        UnregisterEventHotKey(reference)
    }

    /// One handler for the three keys, down and up, from the first registration on. macOS keeps the
    /// pointer to this object, so the object is kept too.
    private func installHandler() -> OSStatus {
        guard handler == nil else { return noErr }
        let kinds = [kEventHotKeyPressed, kEventHotKeyReleased].map {
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32($0))
        }
        return InstallEventHandler(
            GetEventDispatcherTarget(),
            { _, event, owner in
                guard let event, let owner else { return OSStatus(eventNotHandledErr) }
                var id = EventHotKeyID()
                let status = GetEventParameter(
                    event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                    nil, MemoryLayout<EventHotKeyID>.size, nil, &id
                )
                guard status == noErr else { return status }
                let kind = Int(GetEventKind(event))
                let time = GetEventTime(event)
                let hotkeys = Unmanaged<CarbonHotkeys>.fromOpaque(owner).takeUnretainedValue()
                // The dispatcher hands events over on the main thread.
                return MainActor.assumeIsolated { hotkeys.handle(id, kind: kind, at: time) }
            },
            kinds.count, kinds, Unmanaged.passRetained(self).toOpaque(), &handler
        )
    }

    private func handle(_ id: EventHotKeyID, kind: Int, at time: TimeInterval) -> OSStatus {
        guard id.signature == Self.signature, let key = Hotkey(rawValue: id.id) else {
            return OSStatus(eventNotHandledErr)
        }
        onEvent?(key, kind == kEventHotKeyPressed ? .pressed : .released, time)
        return noErr
    }
}
