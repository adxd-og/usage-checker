import SwiftUI

/// The two lines beside a tile's ring, or over its bar.
struct OMTileCaption: Equatable, Sendable {
    let title: String
    let value: String?
}

/// A line of text and the colour token it is drawn in.
struct OMColoredText: Equatable, Sendable {
    let text: String
    let token: OMColorToken
}

/// A provider's tile in the island's grid (`Main.dc.html`; notch-island spec 2026-10-29
/// § 3.3): logo, name and — on its own line — the plan, with the needs-you dot on the right
/// while one of its sessions waits; the hero window as a slim ring with its label and time
/// left; the all-models weekly as a thin bar between its label, in the column every tile in
/// the grid shares, and its figure. Captions shrink first and truncate at their tail last;
/// they never overflow.
///
/// A provider that can't report right now keeps whatever it last reported: the ring
/// stays, muted, with its figures dimmed, the line under the name says why ("Not running"), and the
/// ring's caption dates the numbers ("Last known 12:50"). A window that is current all the
/// same (`ServiceSnapshot.isLastKnown`) is drawn live beside that line. A provider with
/// nothing to show is its name and its state in colour. No chips (spec § Principles 2).
///
/// A button: a click opens the provider's page (§ 3.4). Under the pointer it rises a point,
/// lights up and shows a chevron, which keyboard focus shows too; VoiceOver hears its numbers,
/// a waiting agent and the hint "Opens details".
struct OMProviderTile: View {
    let service: ServiceSnapshot
    let mode: PercentDisplay.Mode
    /// The bar-label column every tile in the grid shares (`ProviderGridRules.barLabelWidth`).
    let barLabelWidth: CGFloat
    /// One of this provider's sessions waits for the user (`ProviderGridRules.showsWaitingDot`).
    var showsWaitingDot: Bool = false
    let action: () -> Void
    /// The pointer is over the tile.
    @State private var hovering = false
    /// The tile holds keyboard focus (Tab through the grid, § 3.8).
    @FocusState private var focused: Bool

    private var hero: UsageBucket? { WindowRanking.tileHero(for: service) }
    private var secondary: UsageBucket? { WindowRanking.secondaryBucket(for: service) }
    /// How strong the provider's dollars are drawn; each window has a strength of its own
    /// (`windowOpacity`). Its name, its state and every caption keep theirs (`omFigureStrength`).
    private var providerOpacity: Double { PopoverView.readingOpacity(isLastKnown: service.isRetained) }

    // MARK: - Metrics (`Main.dc.html`)

    nonisolated static let surface: OMPopoverSurface = .tile
    nonisolated static let padding: CGFloat = 12
    nonisolated static let sectionSpacing: CGFloat = 11
    nonisolated static let rowSpacing: CGFloat = 9
    nonisolated static let logoSize: CGFloat = 22
    nonisolated static let logoGlyph: CGFloat = 18
    nonisolated static let nameSize: CGFloat = 13
    nonisolated static let subtitleSize: CGFloat = 11
    nonisolated static let captionTitleSize: CGFloat = 11
    nonisolated static let captionValueSize: CGFloat = 13
    nonisolated static let captionUnitSize: CGFloat = 11.5
    nonisolated static let barLabelSize: CGFloat = 11.5
    nonisolated static let barHeight: CGFloat = 4
    /// The bar row (notch-island spec § 3.3): label, bar and figure, this far apart; the
    /// figure takes `barValueWidth`.
    nonisolated static let barGap: CGFloat = 8
    nonisolated static let barValueWidth: CGFloat = 36
    /// The needs-you dot in the tile's header (the prototype's 7 px dot).
    nonisolated static let waitingDotDiameter: CGFloat = 7
    /// How far a tile rises under the pointer (§ 3.4, tile hover; plan ruling R11).
    nonisolated static let hoverLift: CGFloat = 1
    /// The chevron right of the needs-you dot: a click opens the provider's page.
    nonisolated static let chevronSize: CGFloat = 10

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: Self.sectionSpacing) {
                header
                middle
                footer
            }
            .padding(Self.padding)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .popoverSurface(Self.surface)
            .contentShape(OMCornerShape(Self.surface.corner))
        }
        .buttonStyle(TileButtonStyle())
        .focusEffectDisabled()
        .focused($focused)
        // Inside the tile's edge: the island clips its stage.
        .omFocusRing(OMCornerShape(Self.surface.corner), isFocused: focused)
        .onHover { hovering = $0 }
        // Rises under the pointer; under Reduce Motion it switches without easing.
        .offset(y: Self.liftOffset(hovering: hovering))
        .omAnimation(.easeOut(duration: OMButtonRules.hoverFade), value: hovering)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Self.accessibilityText(for: service, hero: hero, mode: mode, waiting: showsWaitingDot))
        .accessibilityHint(IslandNavigationCopy.tileHint)
    }

    private var header: some View {
        HStack(spacing: Self.rowSpacing) {
            HStack(spacing: Self.rowSpacing) {
                ProviderIconView(serviceID: service.id, sfFallback: service.icon, size: Self.logoGlyph)
                    .foregroundStyle(.om(.text))
                    .frame(width: Self.logoSize, height: Self.logoSize)
                VStack(alignment: .leading, spacing: 0) {
                    Text(service.displayName)
                        .font(.system(size: Self.nameSize, weight: .semibold))
                        .foregroundStyle(.om(.text))
                    if let subtitle = Self.subtitle(for: service) {
                        Text(subtitle.text)
                            .font(.system(size: Self.subtitleSize))
                            .foregroundStyle(.omWords(subtitle.token))
                    }
                }
                .lineLimit(1)
            }
            Spacer(minLength: 0)
            if showsWaitingDot {
                Circle()
                    .fill(.om(OMSegmentedControl.needsYouDotToken))
                    .frame(width: Self.waitingDotDiameter, height: Self.waitingDotDiameter)
                    .accessibilityHidden(true)
            }
            // "Opens details": always laid out, so the header never shifts when it shows.
            Image(systemName: "chevron.right")
                .font(.system(size: Self.chevronSize, weight: .semibold))
                .foregroundStyle(.om(.secondary))
                .opacity(Self.showsChevron(hovering: hovering, focused: focused) ? 1 : 0)
                .accessibilityHidden(true)
        }
    }

    @ViewBuilder
    private var middle: some View {
        if let hero {
            let caption = Self.heroCaption(for: service, hero: hero)
            HStack(spacing: Self.rowSpacing) {
                OMRing(
                    used: hero.clampedPercent, mode: mode, size: .medium,
                    pace: hero.elapsedFraction(), style: .slim, muted: service.isLastKnown(hero)
                )
                captionStack(caption, figures: Self.windowOpacity(hero, of: service))
                Spacer(minLength: 0)
            }
            .omFigureStrength(Self.windowOpacity(hero, of: service))
        } else if let cost = service.spendHeadline {
            // Pay-as-you-go without windows: live, or last known and dimmed like any
            // retained number, dated by its title.
            captionStack(
                OMTileCaption(title: Self.spendTitle(for: service), value: MoneyCopy.cents(cost)),
                figures: providerOpacity
            )
        }
    }

    private func captionStack(_ caption: OMTileCaption, figures strength: Double) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(caption.title)
                .font(.system(size: Self.captionTitleSize))
                .foregroundStyle(.om(.secondary))
                .lineLimit(1)
                .truncationMode(.tail)
            if let value = caption.value {
                // Shrinks first, truncates last (§ 3.3: never overflow).
                OMFigureText(text: value, size: Self.captionValueSize, unitSize: Self.captionUnitSize, unitWeight: .medium)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .truncationMode(.tail)
                    .omFigureStrength(Self.captionStrength(caption, figures: strength))
            }
        }
    }

    /// The all-models weekly (or the next window) as "Week ▬▬▬ 41%" on one line: the label
    /// in the grid's shared column, so every tile's bar starts at the same x, then the bar,
    /// then the figure. For a live tile and for a retained one, dimmed when it is last known.
    @ViewBuilder
    private var footer: some View {
        if let secondary, service.state == .ok || service.isRetained {
            let line = Self.secondaryLine(secondary, mode: mode)
            HStack(spacing: Self.barGap) {
                Text(line.title)
                    .font(.system(size: Self.barLabelSize))
                    .foregroundStyle(.om(.secondary))
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(width: barLabelWidth, alignment: .leading)
                BarSegment(used: secondary.clampedPercent, mode: mode, height: Self.barHeight, style: .slim)
                Text(line.value ?? "")
                    .font(OMFont.numerals(size: Self.barLabelSize, weight: .semibold))
                    .foregroundStyle(.om(.text))
                    .opacity(Self.windowOpacity(secondary, of: service))
                    .lineLimit(1)
                    .frame(width: Self.barValueWidth, alignment: .trailing)
            }
            .omFigureStrength(Self.windowOpacity(secondary, of: service))
        }
    }

    // MARK: - Rules (pure, unit-tested)

    /// A window's name on a 160 pt tile: any session window is "Session", the
    /// all-models weekly "Week"; "Opus only" → "Opus" as before.
    nonisolated static func shortLabel(for bucket: UsageBucket) -> String {
        if bucket.kind == .session { return "Session" }
        if bucket.id == "seven_day" { return "Week" }
        return WindowRanking.shortWindowLabel(bucket.label)
    }

    /// The line under the name: the plan while the provider is live and has numbers;
    /// otherwise its state, in its colour ("Not running", "Needs agy", "Sign in needed",
    /// "Error", "No data").
    /// "Has numbers" is `WindowRanking`'s own answer — a hero exists, which counts an
    /// enabled extra-usage or spend limit — or a windowless account's week of dollars,
    /// so a tile that draws a ring never says "No data".
    nonisolated static func subtitle(for service: ServiceSnapshot) -> OMColoredText? {
        let hasNumbers = WindowRanking.detailHero(for: service) != nil || service.spendHeadline != nil
        if service.state != .ok || !hasNumbers {
            return OMColoredText(text: RetainedCopy.chipText(for: service.state), token: stateToken(for: service.state))
        }
        return PopoverCopy.planLine(plan: service.plan, displayName: service.displayName)
            .map { OMColoredText(text: $0, token: .secondary) }
    }

    /// How strong the tile draws one window, the ring with its caption or the bar: dimmed while its
    /// own number is last known, so a session Claude Code feeds stands live over a last-known week.
    nonisolated static func windowOpacity(
        _ bucket: UsageBucket, of service: ServiceSnapshot, now: Date = Date()
    ) -> Double {
        PopoverView.readingOpacity(isLastKnown: service.isLastKnown(bucket, now: now))
    }

    /// How strong a caption's second line is drawn: a figure as the window or the dollars it belongs
    /// to, the date of a last-known number at full strength.
    nonisolated static func captionStrength(_ caption: OMTileCaption, figures strength: Double) -> Double {
        caption.title == RetainedCopy.lastKnownTitle ? 1 : strength
    }

    /// A state's colour as text: amber when signing in would fix it, red for an error,
    /// secondary for a closed app, an open one that cannot be read, or an empty reply.
    nonisolated static func stateToken(for state: ServiceState) -> OMColorToken {
        switch state {
        case .notSignedIn: .warning
        case .error: .critical
        case .notRunning, .unavailable, .ok: .secondary
        }
    }

    /// "Week" and "41%" over the thin bar.
    nonisolated static func secondaryLine(_ bucket: UsageBucket, mode: PercentDisplay.Mode) -> OMTileCaption {
        OMTileCaption(title: shortLabel(for: bucket), value: PercentDisplay.percentText(bucket.clampedPercent, mode: mode))
    }

    /// The label left of the tile's bar ("Week", "Credits", "Opus"), which the grid's
    /// shared column is sized to; nil when the tile draws no bar: nothing under the hero,
    /// or a provider that is neither live nor retained.
    nonisolated static func barLabel(for service: ServiceSnapshot) -> String? {
        guard service.state == .ok || service.isRetained,
              let secondary = WindowRanking.secondaryBucket(for: service)
        else { return nil }
        return shortLabel(for: secondary)
    }

    /// A windowless account's headline title: "Last 7 days", dated when retained
    /// ("Last 7 days · as of 12:50").
    nonisolated static func spendTitle(
        for service: ServiceSnapshot,
        now: Date = Date(),
        calendar: Calendar = .current,
        locale: Locale = .current
    ) -> String {
        guard let suffix = RetainedCopy.chipSuffix(for: service, now: now, calendar: calendar, locale: locale)
        else { return "Last 7 days" }
        return "Last 7 days \(suffix)"
    }

    /// Pure so the wording is unit-tested: VoiceOver can't see that the ring is
    /// dimmed, so the label has to say its number is last known; nor the needs-you dot,
    /// so the label says an agent waits (§ 3.8). A failed provider's state comes last, beside a
    /// live number too.
    nonisolated static func accessibilityText(
        for service: ServiceSnapshot, hero: UsageBucket?, mode: PercentDisplay.Mode = .used, waiting: Bool = false,
        now: Date = Date(), calendar: Calendar = .current, locale: Locale = .current
    ) -> String {
        let state = RetainedCopy.chipText(for: service.state)
        let text: String
        if let hero {
            let reading = "\(hero.label) \(PercentDisplay.spoken(hero.clampedPercent, mode: mode))"
            let caption = captionSpoken(for: service, hero: hero, now: now, calendar: calendar, locale: locale)
            text = [service.displayName, reading, caption, service.isRetained ? state : nil]
                .compactMap { $0 }
                .joined(separator: ", ")
        } else if let cost = service.spendHeadline {
            // The figure the tile shows in a window's place, old exactly when the provider is.
            let stamp = RetainedCopy.lastKnownStamp(for: service, now: now, calendar: calendar, locale: locale)
            text = [
                service.displayName, CostCopy.lastSevenDays(cost),
                stamp.map(RetainedCopy.spokenStamp), service.isRetained ? state : nil,
            ]
            .compactMap { $0 }
            .joined(separator: ", ")
        } else {
            text = "\(service.displayName), \(state)"
        }
        return waiting ? "\(text), \(IslandNavigationCopy.waitingPhrase)" : text
    }

    /// The line beside the ring (`heroCaption`) for VoiceOver, after the percent: when a live window
    /// resets, or that it is used up and when it is back; a pool's days left; a spend limit's dollars;
    /// when a last-known number was true. nil where the tile shows the window's name alone.
    nonisolated static func captionSpoken(
        for service: ServiceSnapshot, hero: UsageBucket, now: Date, calendar: Calendar, locale: Locale
    ) -> String? {
        if let stamp = RetainedCopy.lastKnownStamp(for: hero, of: service, now: now, calendar: calendar, locale: locale) {
            return RetainedCopy.spokenStamp(stamp)
        }
        let back = service.backAt(hero, now: now)
        let usedUp = LimitStatusCopy.usedUpSpoken(for: hero, back: back, now: now, calendar: calendar, locale: locale)
        let rest: String?
        if hero.isBonusPool {
            rest = WindowRanking.remainingText(until: hero.resetsAt, now: now)
        } else if hero.id == WindowRanking.extraUsageBucketID(for: service) {
            rest = SpendLimitCopy.caption(service.extraUsage, compact: true)
        } else if usedUp != nil, back > now {
            // "back at 13:00" has just named the moment.
            rest = nil
        } else {
            rest = ResetCopy.both(resetsAt: hero.resetsAt, now: now, isRetained: false, calendar: calendar, locale: locale)
        }
        let said = [usedUp, rest].compactMap { $0 }
        return said.isEmpty ? nil : said.joined(separator: ", ")
    }

    /// Up by `hoverLift` under the pointer, in place otherwise.
    nonisolated static func liftOffset(hovering: Bool) -> CGFloat {
        hovering ? -hoverLift : 0
    }

    /// The chevron says a click opens the provider's page: shown under the pointer and while
    /// the tile holds keyboard focus.
    nonisolated static func showsChevron(hovering: Bool, focused: Bool) -> Bool {
        hovering || focused
    }

    /// The two lines beside the ring. A live window counts down ("Session / 11m
    /// left"); a spend limit, which never resets, shows the dollars its ring measures.
    /// A last-known window's number is old, and once its reset has passed the
    /// countdown read "resets now" — a closed Antigravity's tile said so for hours —
    /// so it dates the number instead: "Last known 12:50". A live window with nothing left
    /// says when it is back ("Limit reached / back at 14:05").
    nonisolated static func heroCaption(
        for service: ServiceSnapshot,
        hero: UsageBucket,
        now: Date = Date(),
        calendar: Calendar = .current,
        locale: Locale = .current
    ) -> OMTileCaption {
        if let stamp = RetainedCopy.lastKnownStamp(for: hero, of: service, now: now, calendar: calendar, locale: locale) {
            return OMTileCaption(title: RetainedCopy.lastKnownTitle, value: stamp)
        }
        let usedUp = LimitStatusCopy.isUsedUp(hero)
        let title = usedUp ? LimitStatusCopy.reached : shortLabel(for: hero)
        if usedUp, let back = LimitStatusCopy.backAt(
            resetsAt: service.backAt(hero, now: now), now: now, calendar: calendar, locale: locale
        ) {
            return OMTileCaption(title: title, value: back)
        }
        if let remaining = WindowRanking.remainingText(until: hero.resetsAt, now: now) {
            return OMTileCaption(title: title, value: remaining)
        }
        if hero.id == WindowRanking.extraUsageBucketID(for: service) {
            return OMTileCaption(title: title, value: SpendLimitCopy.caption(service.extraUsage, compact: true))
        }
        return OMTileCaption(title: title, value: nil)
    }
}

/// The tile's button: the shared hover state layer in the tile's corner (`OMHoverHighlight`,
/// stronger while pressed), no chrome of its own.
private struct TileButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .modifier(OMHoverHighlight(
                shape: OMCornerShape(OMProviderTile.surface.corner),
                isPressed: configuration.isPressed
            ))
    }
}

#Preview("Tiles") {
    let session = UsageBucket(id: "five_hour", label: "Current session", utilization: 57, resetsAt: Date().addingTimeInterval(660), kind: .session)
    let weekly = UsageBucket(id: "seven_day", label: "All models", utilization: 41, resetsAt: Date().addingTimeInterval(86400 * 2), kind: .weekly)
    let ok = ServiceSnapshot(id: "claude", displayName: "Claude", icon: "sparkles", plan: "Max 20x", accountLabel: nil, buckets: [session, weekly], extraUsage: nil, weekCost: 15.6, state: .ok, stateMessage: nil, fetchedAt: Date())
    let retained = ServiceSnapshot(id: "antigravity", displayName: "Antigravity", icon: "circle.grid.cross", plan: "Antigravity Pro", accountLabel: nil, buckets: [session], extraUsage: nil, weekCost: nil, state: .notRunning, stateMessage: "Antigravity isn't running", fetchedAt: Date().addingTimeInterval(-3600))
    let signedOut = ServiceSnapshot(id: "codex", displayName: "Codex", icon: "terminal", plan: nil, accountLabel: nil, buckets: [], extraUsage: nil, weekCost: nil, state: .notSignedIn, stateMessage: "Sign in", fetchedAt: Date())
    return VStack(spacing: 10) {
        HStack(alignment: .top, spacing: 10) {
            OMProviderTile(service: ok, mode: .used, barLabelWidth: 40, showsWaitingDot: true) {}
            OMProviderTile(service: retained, mode: .used, barLabelWidth: 40) {}
        }
        .fixedSize(horizontal: false, vertical: true)
        HStack(alignment: .top, spacing: 10) {
            OMProviderTile(service: signedOut, mode: .used, barLabelWidth: 40) {}
            Color.clear.frame(maxWidth: .infinity, maxHeight: 0)
        }
        .fixedSize(horizontal: false, vertical: true)
    }
    .padding(14)
    .frame(width: 450)
    .background(OMWindowBackground())
}
