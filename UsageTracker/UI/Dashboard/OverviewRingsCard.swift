import SwiftUI
import AppKit

/// Three concentric rings, one per window (the first three), with a window's figure and
/// short name in the middle (liquid-glass spec § Components, "Overview rings"). Draws what
/// it is given; `OverviewRingsCard` decides which window is emphasised.
struct OverviewRings: View {
    let windows: [OverviewRingWindow]
    let mode: PercentDisplay.Mode
    /// One per window (`OverviewRingsRules.lastKnown`): a last-known one is dimmed and has no pace dot.
    let lastKnown: [Bool]
    /// One per window; a ring past the end of the list draws at full strength.
    let opacities: [Double]
    let centre: OverviewRingsRules.Centre?
    /// How strong the middle's figure is drawn: as the window it speaks for.
    let centreStrength: Double
    let now: Date

    var body: some View {
        ZStack {
            ForEach(Array(windows.prefix(OverviewRingsRules.radii.count).enumerated()), id: \.element.id) { index, window in
                ring(window, radius: OverviewRingsRules.radii[index], isLastKnown: lastKnown[index])
                    .opacity(index < opacities.count ? opacities[index] : 1)
                    .opacity(OverviewRingsRules.strength(isLastKnown: lastKnown[index]))
            }
            if let centre {
                VStack(spacing: 0) {
                    OMFigureText(
                        text: centre.percent,
                        size: OverviewRingsRules.centreFigureSize,
                        unitSize: OverviewRingsRules.centreUnitSize
                    )
                    Text(centre.name)
                        .font(.system(size: OverviewRingsRules.centreLabelSize))
                        .foregroundStyle(.om(.secondary))
                        .multilineTextAlignment(.center)
                        .lineLimit(2)
                }
                .frame(width: OverviewRingsRules.centreWidth)
                .omFigureStrength(centreStrength)
                .allowsHitTesting(false)
            }
        }
        .frame(width: OverviewRingsRules.diameter, height: OverviewRingsRules.diameter)
        // The legend rows say all of this in words.
        .accessibilityHidden(true)
    }

    /// One ring: its track in its own colour at 16 %, the arc with round caps from twelve
    /// o'clock and the pace dot on the arc's centre line. `OMRing`'s geometry, so this ring
    /// and the popover's agree on the same window in either percent mode.
    private func ring(_ window: OverviewRingWindow, radius: CGFloat, isLastKnown: Bool) -> some View {
        let token = window.series ?? .muted
        let geometry = OMRing.geometry(
            used: window.bucket.clampedPercent,
            mode: mode,
            pace: window.bucket.elapsedFraction(now: now)
        )
        return ZStack {
            Circle()
                .stroke(OMColor(token).opacity(OverviewRingsRules.trackOpacity), lineWidth: OverviewRingsRules.lineWidth)
            Circle()
                .trim(from: 0, to: geometry.trim)
                .stroke(OMColor(token), style: StrokeStyle(lineWidth: OverviewRingsRules.lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
            if OverviewRingsRules.showsPaceDot(pace: geometry.pace, retained: isLastKnown), let pace = geometry.pace {
                Circle()
                    .fill(.om(.paceMarker))
                    .frame(width: OverviewRingsRules.paceDotDiameter, height: OverviewRingsRules.paceDotDiameter)
                    .offset(y: -radius)
                    .rotationEffect(.degrees(pace * 360))
            }
        }
        .frame(width: radius * 2, height: radius * 2)
    }
}

/// The Overview's first card (spec § Screens, "Overview"): the rings beside a legend that
/// names each window, when it resets and how full it is (the rows the 2.x Overview listed
/// under its hero), titled with the worst limit's verdict and closed by the burn rate.
///
/// Hovering a ring or a legend row, or moving keyboard focus onto a row, dims the other
/// windows to 22 % and puts that window's figure and name in the middle. The hover and the
/// focus are this view's state and are never stored.
struct OverviewRingsCard: View {
    let service: ServiceSnapshot
    let mode: PercentDisplay.Mode
    /// `SettingsStore.finalWarningPercent`: where the verdict says "Almost at the limit".
    let finalWarning: Double
    /// The legend's last line: the burn verdict, or "Burn rate: idle".
    let footer: OverviewLine
    /// Last-known numbers: when they were true and why they stopped (`RetainedCopy`).
    let retainedCaption: String?
    /// A link at the end of the legend's last line: History's, for a provider with no CLI
    /// card to carry it (`OverviewLink.onFirstCard`).
    var link: OverviewLink? = nil
    var onLink: (OverviewLink) -> Void = { _ in }

    /// The window under the pointer, on a ring or a legend row.
    @State private var hovered: Int? = nil
    /// The legend row holding keyboard focus.
    @FocusState private var focusedRow: Int?
    /// Whether the user is moving through the rows with the keyboard: on with Tab or an
    /// arrow key, or when a key press moved focus in; off with a click.
    @State private var keyboardNavigation = false

    var body: some View {
        let now = Date()
        let windows = OverviewRingsRules.windows(for: service)
        let emphasised = OverviewRingsRules.emphasised(
            hovered: hovered, focused: focusedRow, keyboardNavigation: keyboardNavigation
        )
        let opacities = OverviewRingsRules.emphasis(hovered: emphasised, count: windows.count)
        let lastKnown = OverviewRingsRules.lastKnown(windows, of: service, now: now)
        let centreIndex = OverviewRingsRules.centreIndex(count: windows.count, emphasised: emphasised)
        HStack(alignment: .center, spacing: OverviewRingsRules.ringLegendSpacing) {
            OverviewRings(
                windows: windows,
                mode: mode,
                lastKnown: lastKnown,
                opacities: opacities,
                centre: OverviewRingsRules.centre(windows: windows, emphasised: emphasised, mode: mode),
                centreStrength: centreIndex.map { OverviewRingsRules.strength(isLastKnown: lastKnown[$0]) } ?? 1,
                now: now
            )
            .contentShape(Circle())
            .onContinuousHover { phase in
                switch phase {
                case .active(let location):
                    hovered = OverviewRingsRules.ring(at: location, count: windows.count)
                case .ended:
                    hovered = nil
                }
            }
            legend(windows, lastKnown: lastKnown, opacities: opacities, now: now)
        }
        .omAnimation(.easeInOut(duration: OverviewRingsRules.emphasisAnimation), value: opacities)
        .padding(.vertical, OverviewRingsRules.cardVerticalPadding)
        .padding(.horizontal, OverviewRingsRules.cardHorizontalPadding)
        .frame(maxHeight: .infinity, alignment: .center)
        .dashboardCard(padding: 0)
    }

    private func legend(
        _ windows: [OverviewRingWindow], lastKnown: [Bool], opacities: [Double], now: Date
    ) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(OverviewCopy.legendTitle)
                    .font(.system(size: OverviewRingsRules.legendTitleSize, weight: .semibold))
                    .foregroundStyle(.om(.text))
                Spacer(minLength: 0)
                if let status = OverviewRingsRules.status(for: service, finalWarning: finalWarning, now: now) {
                    Text(status.text)
                        .font(.system(size: OverviewRingsRules.statusSize, weight: .semibold))
                        .foregroundStyle(.omWords(status.token))
                }
            }
            .padding(.bottom, OverviewRingsRules.legendTitleBottomPadding)
            VStack(alignment: .leading, spacing: 0) {
                // A last-known window dims its figure, not its name nor its reset.
                ForEach(Array(windows.enumerated()), id: \.element.id) { index, window in
                    Group {
                        if index > 0 {
                            Rectangle()
                                .fill(.om(.hairline))
                                .frame(height: 1)
                        }
                        row(window, index: index, now: now)
                            .opacity(index < opacities.count ? opacities[index] : 1)
                    }
                    .omFigureStrength(OverviewRingsRules.strength(isLastKnown: lastKnown[index]))
                }
                // The dollar rows after the windows (extra usage, then each credit pool):
                // dollars where a window shows its percent, no ring, and no part in the
                // hover or focus emphasis. Inside this stack, so they take the separators.
                // Only the provider reports them, so they are last known when it fails.
                ForEach(Array(OverviewRingsRules.dollarRows(for: service, now: now).enumerated()), id: \.element.id) { index, dollars in
                    Group {
                        if !windows.isEmpty || index > 0 {
                            Rectangle()
                                .fill(.om(.hairline))
                                .frame(height: 1)
                        }
                        dollarRow(dollars)
                    }
                    .omFigureStrength(OverviewRingsRules.strength(isLastKnown: service.isRetained))
                }
            }
            // The ring follows the input, as on the segmented control and the sidebar: Tab
            // or an arrow turns it on (ignored, so the system still moves focus), focus a
            // key press moved in turns it on, a click turns it off.
            .onKeyPress(keys: OMFocusRing.navigationKeys) { _ in
                keyboardNavigation = true
                return .ignored
            }
            .onChange(of: focusedRow) { _, focused in
                keyboardNavigation = OMFocusRing.keyboardNavigation(
                    afterFocusMovedTo: focused != nil,
                    byKeyPress: NSApp.currentEvent?.type == .keyDown
                )
            }
            .simultaneousGesture(TapGesture().onEnded { keyboardNavigation = false })
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(footer.text)
                    .font(.system(size: OverviewRingsRules.footerSize))
                    .foregroundStyle(.omWords(footer.token))
                Spacer(minLength: 0)
                if let link {
                    Button(link.title) { onLink(link) }
                        .buttonStyle(.omLink)
                }
            }
            .padding(.top, OverviewRingsRules.footerTopPadding)
            if let retainedCaption {
                Text(retainedCaption)
                    .font(.system(size: OverviewRingsRules.footerSize))
                    .foregroundStyle(.om(.secondary))
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, OverviewRingsRules.footerTopPadding)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func row(_ window: OverviewRingWindow, index: Int, now: Date) -> some View {
        let subline = OverviewRingsRules.subline(for: window.bucket, service: service, now: now)
        return HStack(alignment: .center, spacing: OverviewRingsRules.rowSpacing) {
            Circle()
                .fill(OMColor(window.series ?? .muted))
                .frame(width: OverviewRingsRules.rowDotDiameter, height: OverviewRingsRules.rowDotDiameter)
            VStack(alignment: .leading, spacing: 1) {
                Text(window.bucket.label)
                    .font(.system(size: OverviewRingsRules.rowNameSize, weight: .semibold))
                    .foregroundStyle(.om(.text))
                    .lineLimit(1)
                if let subline {
                    Text(subline)
                        .font(.system(size: OverviewRingsRules.rowSublineSize))
                        .foregroundStyle(.om(.secondary))
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 8)
            OMFigureText(
                text: PercentDisplay.percentText(window.bucket.clampedPercent, mode: mode),
                size: OverviewRingsRules.rowFigureSize,
                unitSize: OverviewRingsRules.rowUnitSize
            )
        }
        .padding(.vertical, OverviewRingsRules.rowVerticalPadding)
        .contentShape(Rectangle())
        .onHover { inside in
            hovered = OverviewRingsRules.hover(inside: inside, row: index, current: hovered)
        }
        .focusable()
        // The system's ring is an accent rectangle; the yolk ring below replaces it.
        .focusEffectDisabled()
        .focused($focusedRow, equals: index)
        .overlay {
            if OMFocusRing.isVisible(isFocused: focusedRow == index, keyboardNavigation: keyboardNavigation) {
                RoundedRectangle(cornerRadius: OMRadius.row, style: .continuous)
                    .strokeBorder(.om(.focusRing), lineWidth: OMFocusRing.width)
                    .padding(-OMFocusRing.width)
                    .allowsHitTesting(false)
            }
        }
        .help(OverviewRingsRules.help(for: window.bucket, now: now))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(OverviewRingsRules.accessibilityLabel(for: window.bucket, subline: subline, mode: mode))
    }

    /// A dollar row in the legend (cloud session credits spec § Design, "Overview legend
    /// row"): a window row's geometry with its own dot, amber for extra usage and teal for
    /// a credit pool, "expires …" under a dated pool and "$231 / $250" as the figure. It
    /// takes no hover and no focus, so it never dims the rings or the other rows, and
    /// their emphasis never dims it.
    private func dollarRow(_ row: OverviewDollarRow) -> some View {
        HStack(alignment: .center, spacing: OverviewRingsRules.rowSpacing) {
            Circle()
                .fill(OMColor(row.token))
                .frame(width: OverviewRingsRules.rowDotDiameter, height: OverviewRingsRules.rowDotDiameter)
            VStack(alignment: .leading, spacing: 1) {
                Text(row.label)
                    .font(.system(size: OverviewRingsRules.rowNameSize, weight: .semibold))
                    .foregroundStyle(.om(.text))
                    .lineLimit(1)
                if let subline = row.subline {
                    Text(subline)
                        .font(.system(size: OverviewRingsRules.rowSublineSize))
                        .foregroundStyle(.om(.secondary))
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 8)
            OMFigureText(
                text: row.figure,
                size: OverviewRingsRules.rowFigureSize,
                unitSize: OverviewRingsRules.rowUnitSize
            )
        }
        .padding(.vertical, OverviewRingsRules.rowVerticalPadding)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(row.accessibilityLabel)
    }
}
