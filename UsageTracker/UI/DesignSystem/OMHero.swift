import SwiftUI

/// Provider-tab header (`Popover-Claude.dc.html`): the hero window as a large slim ring
/// next to its name, time to reset, the status phrase as coloured text ("On track",
/// `LimitStatusCopy`), and the burn verdict when there is one.
struct OMHero: View {
    let hero: UsageBucket
    let mode: PercentDisplay.Mode
    /// `SettingsStore.finalWarningPercent`. No default: every page asks the user's setting.
    let finalWarning: Double
    /// A last-known number (`ServiceSnapshot.isLastKnown`): a muted ring, no status phrase, "last
    /// known" for VoiceOver. No default: a page says which it draws.
    let muted: Bool
    /// When the provider can be used again, where the window is used up
    /// (`ServiceSnapshot.backAt(_:now:)`). No default: another window may keep it waiting longer.
    let back: Date
    var verdict: BurnVerdict? = nil

    /// The status phrase under the reset; nil for a last-known number, which says nothing about now.
    /// Without a `back` the window speaks for itself alone.
    nonisolated static func statusText(
        for hero: UsageBucket,
        back: Date? = nil,
        finalWarning: Double,
        muted: Bool,
        now: Date = Date(),
        calendar: Calendar = .current,
        locale: Locale = .current
    ) -> String? {
        guard !muted else { return nil }
        return LimitStatusCopy.phrase(
            for: hero, back: back ?? hero.resetsAt, finalWarning: finalWarning, now: now,
            calendar: calendar, locale: locale
        )
    }

    /// What VoiceOver reads for the hero: everything drawn beside the ring, in its order, the reset
    /// and the pace included. The phrase stays on the used value: "Almost at the limit" is the same
    /// warning whichever way the number counts.
    nonisolated static func accessibilityText(
        for hero: UsageBucket,
        back: Date? = nil,
        mode: PercentDisplay.Mode,
        finalWarning: Double,
        muted: Bool,
        verdict: BurnVerdict? = nil,
        now: Date = Date(),
        calendar: Calendar = .current,
        locale: Locale = .current
    ) -> String {
        let back = back ?? hero.resetsAt
        let usedUp = muted
            ? nil
            : LimitStatusCopy.usedUpSpoken(for: hero, back: back, now: now, calendar: calendar, locale: locale)
        let status = usedUp ?? statusText(
            for: hero, back: back, finalWarning: finalWarning, muted: muted, now: now,
            calendar: calendar, locale: locale
        ) ?? "last known"
        // "back at 13:00" has just named the moment; "resets in 1h 40m (13:00)" would say it again.
        // Another window's later return leaves this one's reset, drawn beside the ring, to be read.
        let saysReturn = usedUp != nil && hero.resetsAt > now && back == hero.resetsAt
        let reset = saysReturn ? nil : ResetCopy.both(
            resetsAt: hero.resetsAt, now: now, isRetained: muted, calendar: calendar, locale: locale
        )
        return [hero.label, PercentDisplay.spoken(hero.clampedPercent, mode: mode), status, reset, verdict?.text]
            .compactMap { $0 }
            .joined(separator: ", ")
    }

    /// The phrase's colour: the gauge tone's text token on the used value, the ring's own, so
    /// the words and the arc beside them never disagree.
    nonisolated static func statusToken(_ percent: Double) -> OMColorToken {
        OMGaugeTone.forUsed(percent).text
    }

    /// A verdict that says the limit will be hit is amber; one that says it won't is quiet.
    nonisolated static func verdictToken(_ verdict: BurnVerdict) -> OMColorToken {
        verdict.willHit ? .warning : .secondary
    }

    // MARK: - Metrics (`Popover-Claude.dc.html`)

    nonisolated static var ringStyle: OMRing.Style { .slim }
    nonisolated static let ringSpacing: CGFloat = 18
    nonisolated static let lineSpacing: CGFloat = 3
    nonisolated static let titleSize: CGFloat = 16
    nonisolated static let captionSize: CGFloat = 12.5
    nonisolated static let verdictSize: CGFloat = 11.5
    nonisolated static let topInset: CGFloat = 10
    nonisolated static let sideInset: CGFloat = 6
    nonisolated static let bottomInset: CGFloat = 6

    var body: some View {
        let now = Date()
        return HStack(spacing: Self.ringSpacing) {
            OMRing(
                used: hero.clampedPercent, mode: mode, size: .hero, pace: hero.elapsedFraction(),
                style: Self.ringStyle, muted: muted
            )
            VStack(alignment: .leading, spacing: Self.lineSpacing) {
                Text(hero.label)
                    .font(.system(size: Self.titleSize, weight: .semibold))
                    .foregroundStyle(.om(.text))
                if let reset = ResetCopy.both(resetsAt: hero.resetsAt, now: now, isRetained: muted) {
                    Text(reset)
                        .font(.system(size: Self.captionSize))
                        .foregroundStyle(.om(.secondary))
                        .lineLimit(1)
                        .help(ResetCopy.absolute(resetsAt: hero.resetsAt, now: now).map { "Resets \($0)" } ?? "")
                }
                if let status = Self.statusText(for: hero, back: back, finalWarning: finalWarning, muted: muted, now: now) {
                    Text(status)
                        .font(.system(size: Self.captionSize, weight: .semibold))
                        .foregroundStyle(.om(Self.statusToken(hero.clampedPercent)))
                }
                if let verdict {
                    HStack(spacing: 5) {
                        Image(systemName: verdict.willHit ? "flame.fill" : "checkmark.circle")
                            .font(.system(size: Self.verdictSize))
                            .foregroundStyle(.om(Self.verdictToken(verdict)))
                        Text(verdict.text)
                            .font(.system(size: Self.verdictSize))
                            .foregroundStyle(.om(verdict.willHit ? .text : .secondary))
                    }
                    .padding(.top, 2)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.top, Self.topInset)
        .padding(.horizontal, Self.sideInset)
        .padding(.bottom, Self.bottomInset)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Self.accessibilityText(
            for: hero, back: back, mode: mode, finalWarning: finalWarning, muted: muted, verdict: verdict, now: now
        ))
    }
}

#Preview("Hero") {
    let session = UsageBucket(id: "five_hour", label: "Current session", utilization: 53, resetsAt: Date().addingTimeInterval(900), kind: .session)
    return OMHero(
        hero: session, mode: .used, finalWarning: 95, muted: false, back: session.resetsAt,
        verdict: BurnVerdict(willHit: true, text: "At this pace, limit in ~1h 40m")
    )
        .padding().frame(width: 360)
}
