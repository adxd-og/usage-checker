import SwiftUI

struct MenuBarLabel: View {
    let snapshot: UsageSnapshot
    /// When the host drew this: a window Claude Code feeds turns last known an hour after its reading
    /// or at its reset, also when no poll has changed the snapshot since.
    let now: Date
    @ObservedObject private var settings = SettingsStore.shared

    private var displayServices: [ServiceSnapshot] {
        // A service earns a pill with rate windows OR (pay-as-you-go) a $ figure —
        // unless the user has taken it out of the menu bar.
        snapshot.services.filter {
            (!$0.buckets.isEmpty || $0.weekCost != nil) && settings.isShownInMenuBar($0.id)
        }
    }

    /// Several pills with numbers turn the menu bar into a ruler — the colored bars
    /// carry the signal on their own — so a lone provider keeps its number by default.
    /// Overridable both ways.
    private var showsNumber: Bool {
        switch settings.menuBarNumberMode {
        case .always: return true
        case .never: return false
        case .auto: return displayServices.count == 1
        }
    }

    var body: some View {
        let isStale = Self.isStale(snapshot, shown: displayServices, now: now)
        HStack(spacing: 4) {
            leadingSlot
            if displayServices.isEmpty {
                Image(systemName: "chart.bar")
                    .imageScale(.small)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(displayServices) { service in
                    if service.buckets.isEmpty, let cost = service.weekCost {
                        MiniCostPill(service: service, weekCost: cost, isStale: isStale)
                    } else {
                        MiniServiceBar(service: service, isLastKnown: Self.isLastKnown(service, now: now),
                                       isStale: isStale,
                                       showsNumber: showsNumber, mode: settings.percentMode,
                                       finalWarning: settings.finalWarningPercent)
                    }
                }
            }
        }
        .padding(.horizontal, 2)
        .frame(height: 18)
        .omAnimation(.easeInOut(duration: 0.45), value: snapshot.headlinePercent)
    }

    /// Whether a pill's number is last known: by the window behind it, not by its provider. A session
    /// Claude Code feeds is current while Claude's own fetch fails.
    nonisolated static func isLastKnown(_ service: ServiceSnapshot, now: Date) -> Bool {
        service.headlineLastKnownAt(now: now) != nil
    }

    /// How strong a pill's bar and number are drawn: the app's one dimming, once, whichever of the
    /// two reasons there is. The agents' pill beside them is live and never dimmed.
    nonisolated static func strength(isLastKnown: Bool, isStale: Bool) -> Double {
        OMDimming.strength(dimmed: isLastKnown || isStale)
    }

    /// A number's ink: its bar's tone while it is live, plain text once it is last known.
    nonisolated static func numberToken(used: Double, isLastKnown: Bool) -> OMColorToken {
        isLastKnown ? .text : usageStatusColor(used).inWords
    }

    /// Whether every number on the label is last known: every provider failed and no pill shown has
    /// a window that is current all the same.
    nonisolated static func isStale(_ snapshot: UsageSnapshot, shown: [ServiceSnapshot], now: Date) -> Bool {
        snapshot.isStale && !shown.contains { $0.isRetained && !isLastKnown($0, now: now) }
    }

    /// The line the status item's tooltip and VoiceOver read for one pill. Pure so
    /// the retained wording is tested: 22 points of bar and two digits can't say
    /// "these numbers are an hour old", and the dimming alone is easy to miss. The window
    /// behind the number decides; a failed provider's state stands beside a live one too.
    nonisolated static func text(
        for service: ServiceSnapshot,
        mode: PercentDisplay.Mode = .used,
        now: Date = Date(),
        calendar: Calendar = .current,
        locale: Locale = .current
    ) -> String {
        let phrase = PercentDisplay.percentPhrase(service.headlinePercent, mode: mode)
        let state = service.isRetained ? " — \(RetainedCopy.chipText(for: service.state))" : ""
        guard let at = service.headlineLastKnownAt(now: now) else {
            // "Claude usage 37%" counting up; "Claude 63% left" counting down, where
            // the word already carries what "usage" used to carry.
            return mode == .remaining
                ? "\(service.displayName) \(phrase)\(state)"
                : "\(service.displayName) usage \(phrase)\(state)"
        }
        let stamp = RelativeStamp.asOf(at, now: now, calendar: calendar, locale: locale)
        // A windowless pay-as-you-go account has no percentage: "last known 0%" would be
        // a number it never reported. What it last reported is the week's spend.
        let hasWindow = !service.buckets.isEmpty || service.extraUsage?.isEnabled == true
        let reading = hasWindow
            ? "last known \(phrase)"
            : "last known \(CostCopy.spendNoun(of: service)) \(MoneyCopy.cents(service.weekCost ?? 0))"
        return "\(service.displayName): \(reading) (as of \(stamp))\(state)"
    }

    /// What VoiceOver reads for a pay-as-you-go pill. A retained one says it is last
    /// known and since when; the dimming is invisible to a screen reader.
    nonisolated static func costPillText(
        for service: ServiceSnapshot,
        weekCost: Double,
        now: Date = Date(),
        calendar: Calendar = .current,
        locale: Locale = .current
    ) -> String {
        guard service.isRetained else {
            return "\(service.displayName) \(CostCopy.spendNoun(of: service)) \(MoneyCopy.spoken(weekCost)) this week"
        }
        return text(for: service, now: now, calendar: calendar, locale: locale)
    }

    /// The week's dollars on a pay-as-you-go pill: "$15.6", whole from a hundred up. "$–" for a
    /// figure no integer holds.
    nonisolated static func costPillFigure(_ weekCost: Double) -> String {
        MoneyCopy.pill(weekCost)
    }

    /// The figure as the pill prints it: "$15.6" for a bill, "≈$3.9" where the dollars are what the
    /// tokens would cost through the API (`CostCopy.marksDollars`).
    nonisolated static func costPillFigure(for service: ServiceSnapshot, weekCost: Double) -> String {
        CostCopy.marked(costPillFigure(weekCost), of: service)
    }

    /// Whether a pill pulses: near the limit as the notifications count it, the user's final
    /// warning. A frozen 96% is not an emergency: the provider stopped reporting, so the number
    /// isn't climbing and the pulse would be crying wolf.
    nonisolated static func pulses(
        used: Double, finalWarning: Double, isRetained: Bool, reduceMotion: Bool
    ) -> Bool {
        LimitStatusCopy.isNearLimit(used, finalWarning: finalWarning) && !isRetained && !reduceMotion
    }

    /// The agents pill. A separate view, not an `@ObservedObject` on `MenuBarLabel`
    /// itself: see `AgentsPillSlot`.
    @ViewBuilder
    private var leadingSlot: some View {
        AgentsPillSlot()
    }
}

/// Pay-as-you-go pill: no rate windows to show, so the 7-day local spend is the number.
private struct MiniCostPill: View {
    let service: ServiceSnapshot
    let weekCost: Double
    let isStale: Bool

    var body: some View {
        Text(MenuBarLabel.costPillFigure(for: service, weekCost: weekCost))
            .font(OMFont.menuNumeral)
            .monospacedDigit()
            .foregroundStyle(.om(.text))
            .opacity(MenuBarLabel.strength(isLastKnown: service.isRetained, isStale: isStale))
            .accessibilityLabel(MenuBarLabel.costPillText(for: service, weekCost: weekCost))
    }
}

private struct MiniServiceBar: View {
    let service: ServiceSnapshot
    /// Its number is last known (`MenuBarLabel.isLastKnown`): dimmed, and it does not pulse.
    let isLastKnown: Bool
    let isStale: Bool
    let showsNumber: Bool
    let mode: PercentDisplay.Mode
    let finalWarning: Double
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// How full the window is. Colour, criticality and the pulse all read this and
    /// never the drawn number: a pill showing "4" because 4% is left is the same
    /// emergency as one showing "96".
    private var used: Double { service.headlinePercent }
    /// How much bar to draw, and what the digits say.
    private var shown: Double { PercentDisplay.shown(used, mode: mode) }
    private var barToken: OMColorToken { usageStatusColor(used) }
    private var shouldPulse: Bool {
        MenuBarLabel.pulses(
            used: used, finalWarning: finalWarning, isRetained: isLastKnown, reduceMotion: reduceMotion
        )
    }
    private var strength: Double { MenuBarLabel.strength(isLastKnown: isLastKnown, isStale: isStale) }

    var body: some View {
        // TimelineView(.animation) is a continuous redraw loop, so it only exists
        // while the critical-state pulse is actually needed — the status item's
        // hosting view never leaves the window, and a permanent timeline there
        // redraws the menu bar forever.
        if shouldPulse {
            TimelineView(.animation(minimumInterval: 0.05)) { ctx in
                // A gentle opacity pulse is the critical-state alert; no glow, and it
                // stays still when Reduce Motion is on.
                let t = ctx.date.timeIntervalSince1970
                content(pulse: 0.55 + 0.45 * abs(sin(t * 2.5)))
            }
        } else {
            content(pulse: 1.0)
        }
    }

    private func content(pulse: Double) -> some View {
        HStack(spacing: 4) {
            ZStack(alignment: .leading) {
                Capsule(style: .continuous)
                    .fill(.quaternary)
                    .frame(width: 22, height: 8)
                Capsule(style: .continuous)
                    .fill(.om(barToken))
                    .frame(width: max(2, 22 * shown / 100), height: 8)
            }
            .opacity(pulse * strength)

            if showsNumber {
                Text(PercentDisplay.bareNumber(used, mode: mode))
                    .font(OMFont.menuNumeral)
                    .monospacedDigit()
                    .foregroundStyle(.om(MenuBarLabel.numberToken(used: used, isLastKnown: isLastKnown || isStale)))
                    .opacity(pulse * strength)
            }
        }
        .omAnimation(.easeInOut(duration: 0.4), value: shown)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(MenuBarLabel.text(for: service, mode: mode))
    }
}

/// Bridges `AgentSessionStore` into the menu bar.
///
/// The observation lives here rather than on `MenuBarLabel` on purpose. The store
/// republishes whenever a row changes — a tool's new summary is a change — and observing
/// it one level up would re-evaluate every provider pill each time an agent ran `Read`.
/// Confined to this view, a change that moves none of the three counts re-evaluates
/// these four lines and stops: SwiftUI compares `OMAgentsPill`'s stored `Int`s,
/// finds them unchanged and skips its body, so nothing is redrawn. Nothing on this
/// path is driven by a timer.
private struct AgentsPillSlot: View {
    @ObservedObject private var store = AgentSessionStore.shared

    var body: some View {
        OMAgentsPill(
            needsYou: store.needsYouCount,
            working: store.workingCount,
            total: store.sessions.count
        )
    }
}
