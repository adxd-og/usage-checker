import AppKit
import SwiftUI

/// The strip's window: over every app and every space as the island is, never key, and the mouse goes
/// through it. What it says and for how long is `HotkeyAnswerRules` and `HotkeyStripState`.
@MainActor
final class HotkeyAnswerStrip {
    private lazy var panel: NSPanel = {
        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 10, height: 10),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false
        )
        panel.configureAsOverlay()
        panel.ignoresMouseEvents = true
        // Black as the notch it hangs under, whatever the system's appearance.
        panel.appearance = NSAppearance(named: .darkAqua)
        return panel
    }()
    private var content: NSHostingController<HotkeyAnswerView>?
    private var state = HotkeyStripState()

    /// `screen` is nil with no display attached; the line is spoken all the same.
    func show(_ line: HotkeyAnswerLine, on screen: IslandScreen?) {
        let shown = state.show(line)
        if shown.isNew { AgentRowTraces.speak(line.spoken) }
        if let screen { draw(line, on: screen) }
        let number = shown.number
        AgentRowTraces.sleep(HotkeyAnswerRules.duration) { [weak self] in self?.end(number) }
    }

    private func draw(_ line: HotkeyAnswerLine, on screen: IslandScreen) {
        // Built for each line and dropped with it: nothing is redrawn while the window is away.
        let content = NSHostingController(rootView: HotkeyAnswerView(line: line))
        content.sizingOptions = []
        self.content = content
        panel.contentView = content.view
        panel.setFrame(
            HotkeyAnswerRules.frame(size: content.sizeThatFits(in: HotkeyAnswerRules.room), on: screen), display: true
        )
        panel.orderFrontRegardless()
    }

    private func end(_ number: Int) {
        guard state.ended(number) else { return }
        panel.orderOut(nil)
        panel.contentView = NSView()
        content = nil
    }
}

private struct HotkeyAnswerView: View {
    let line: HotkeyAnswerLine

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(line.title)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.om(.text))
                .lineLimit(1)
            Text(line.text)
                .font(.system(size: 12))
                .foregroundStyle(.om(.secondary))
                .lineLimit(2)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background(Color.black, in: OMCornerShape(.popoverGroup))
        .overlay {
            OMCornerShape(.popoverGroup).strokeBorder(.om(.contentBorder), lineWidth: 1)
        }
        // VoiceOver is told the line as it comes (`HotkeyAnswerLine.spoken`).
        .accessibilityHidden(true)
    }
}
