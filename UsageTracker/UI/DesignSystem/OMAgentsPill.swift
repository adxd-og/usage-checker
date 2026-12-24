import SwiftUI

/// Menu-bar capsule for agent sessions: a dot plus a count, in the accent and spelled out
/// while a session waits for you (approved mockup, option B).
///
/// Deliberately static in every state. The status item's hosting view never leaves
/// the screen, so anything that animates here animates forever — the one pulse in
/// the menu bar (`MiniServiceBar`) enters `TimelineView(.animation)` only while a
/// critical reading is on show, and even that is off under Reduce Motion. The pill
/// has no motion at all, which is why it needs no Reduce Motion branch.
struct OMAgentsPill: View {
    let needsYou: Int
    let working: Int
    let total: Int

    /// `SettingsStore` rather than an injected flag: the pill is the only thing the
    /// `agentsShowInMenuBar` switch controls, and observing it here keeps
    /// `MenuBarLabel` free of a second reason to re-render.
    @ObservedObject private var settings = SettingsStore.shared

    var body: some View {
        if settings.agentsShowInMenuBar,
           let look = Appearance.make(needsYou: needsYou, working: working, total: total) {
            HStack(spacing: 4) {
                Circle()
                    .fill(.om(look.dot))
                    .frame(width: 6, height: 6)
                Text(look.text)
                    .font(OMFont.menuNumeral)
                    .monospacedDigit()
                    .foregroundStyle(.om(look.textColor))
            }
            .padding(.horizontal, 6)
            .frame(height: 15)
            .background(Capsule(style: .continuous).fill(OMSurface.row))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(look.accessibilityLabel)
        }
    }
}

extension OMAgentsPill {
    /// The pill's entire appearance as data, so the selection rule is testable
    /// without a view hierarchy.
    struct Appearance: Equatable {
        /// The agent rows' own dot (`AgentRowText.dotToken`).
        let dot: OMColorToken
        /// The words' ink.
        let textColor: OMColorToken
        let text: String
        let accessibilityLabel: String

        /// `nil` means "draw nothing".
        ///
        /// Precedence is needs-you → working → quiet, and deliberately not
        /// "whichever count is biggest": one session blocked on an approval
        /// outranks nine that are merely busy.
        static func make(needsYou: Int, working: Int, total: Int) -> Appearance? {
            guard total > 0 else { return nil }
            let label = accessibilityText(needsYou: needsYou, total: total)
            if needsYou > 0 {
                return Appearance(
                    dot: AgentRowText.dotToken(.needsYou),
                    textColor: AgentRowText.dotToken(.needsYou).inWords,
                    text: NeedsYouCopy.count(needsYou),
                    accessibilityLabel: label
                )
            }
            if working > 0 {
                return Appearance(
                    dot: AgentRowText.dotToken(.working),
                    textColor: .text,
                    text: "\(working)",
                    accessibilityLabel: label
                )
            }
            return Appearance(
                dot: AgentRowText.dotToken(.idle),
                textColor: .secondary,
                text: "\(total)",
                accessibilityLabel: label
            )
        }

        /// "5 agents, 2 need you". The visible text is a bare number in two
        /// of the three states, so VoiceOver has to say what the number counts.
        static func accessibilityText(needsYou: Int, total: Int) -> String {
            let agents = AgentsSection.sessionsCaption(total)
            guard needsYou > 0 else { return agents }
            return "\(agents), \(NeedsYouCopy.count(needsYou))"
        }
    }
}

#Preview("Agents pill") {
    // The dark strip stands in for the menu bar; the pill is drawn on the system
    // material there, so a white canvas would flatter it dishonestly.
    VStack(alignment: .leading, spacing: 10) {
        OMAgentsPill(needsYou: 0, working: 0, total: 3)   // grey "3"
        OMAgentsPill(needsYou: 0, working: 2, total: 4)   // blue "2"
        OMAgentsPill(needsYou: 1, working: 2, total: 4)   // yolk "1 needs you"
        OMAgentsPill(needsYou: 0, working: 0, total: 0)   // nothing
    }
    .padding()
    .frame(width: 200, alignment: .leading)
    .background(Color.black.opacity(0.85))
}
