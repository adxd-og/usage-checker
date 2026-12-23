import AppKit

extension HotkeyController {
    /// The app's own: macOS's keys, the broker, the island and the strip.
    static func live(island: IslandController) -> HotkeyController {
        let strip = HotkeyAnswerStrip()
        return HotkeyController(registrar: CarbonHotkeys(), status: .shared, ports: Ports(
            isLocked: {
                DecisionHotkeyRules.isLocked(
                    presence: PresenceMonitor.shared.isLockedOrAsleep,
                    session: CGSessionCopyCurrentDictionary() as? [String: Any]
                )
            },
            chordIsDown: { NSEvent.modifierFlags.isSuperset(of: Hotkey.modifiers) },
            uptime: { AgentArming.uptime },
            now: { Date() },
            answer: { request, decision in
                Self.answer(request, decision, broker: .shared, traces: .shared)
            },
            confirm: { trace in
                guard let request = trace.request else { return }
                let agent = AgentSessionStore.shared.sessions.first { $0.id == request.sessionID }
                Self.show(
                    HotkeyAnswerRules.line(
                        trace.kind, request: request, project: agent?.projectName, name: agent?.name
                    ),
                    on: strip
                )
            },
            notAnswered: { miss in
                Self.show(HotkeyAnswerRules.line(notAnswered: miss), on: strip)
            },
            openForRequests: { [weak island] in
                island?.openForRequests()
            },
            toggleIsland: { [weak island] in
                island?.handle(.hotkey(pointer: NSEvent.mouseLocation))
            }
        ))
    }

    /// On the display with the pointer, as a notification's click finds it (`IslandDisplayResolver`),
    /// whatever the island shows. Nothing else is decided here.
    private static func show(_ line: HotkeyAnswerLine, on strip: HotkeyAnswerStrip) {
        strip.show(line, on: IslandDisplayResolver.display(
            for: .notification(pointer: NSEvent.mouseLocation),
            screens: IslandScreen.current(), mainScreenID: CGMainDisplayID()
        ))
    }
}
