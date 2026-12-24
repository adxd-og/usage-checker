import SwiftUI

/// One "Needs you" / "Working" / … block, in the order the All tab lists them.
struct AgentGroup: Identifiable, Equatable {
    let state: AgentState
    let sessions: [AgentSession]
    var id: String { state.rawValue }
}

/// What the agents list tells its host (popover height budget spec 2026-10-27;
/// notch-island spec 2026-10-29 § 3.3): the list's frame as shown (its rows, up to the
/// cap), the height of its first two rows with the hairline between them, the least the
/// host may cap it to (`AgentsSection.minimumListHeight`), and the rows' own height,
/// which is what it would show under a larger cap.
struct AgentsListGeometry: Equatable, Sendable {
    let shownHeight: CGFloat
    let minimumHeight: CGFloat
    /// nil until the rows have measured themselves.
    var contentHeight: CGFloat? = nil
}

/// The popover's agent list (`Main.dc.html`): a sentence-case heading with the session
/// count over one group card of rows split by hairlines. On the All tab (`grouped`) the
/// rows run in state order — needs you, working, done, idle — with provider logos,
/// because rows from every provider mix there; on a provider tab (flat) whatever needs
/// you comes first, the longest wait on top, then the most recent. Each row says its own state, so there are no
/// uppercase group headings (spec § Principles 3). The list is the part that scrolls, so
/// the header, segments and footer stay put when an agent starts a long run — until even
/// two rows cannot fit and the island's whole right column scrolls instead (§ 3.3).
struct AgentsSection: View {
    let sessions: [AgentSession]
    let grouped: Bool
    let hooksInstalled: Bool
    var title: String = AgentsSection.defaultTitle
    /// Drawn inside a card its host draws around the whole section (the island's lower
    /// row, notch-island spec 2026-10-29 § 3.3): the list has no surface of its own, and the
    /// heading and the link line up with the rows' text.
    var embedded: Bool = false
    /// Whose page this list is on; nil for every session's. The rows cannot say it once the last of
    /// them has ended under an open field.
    var source: AgentSource? = nil
    /// `.infinity` means "grow to fit and never scroll" — what a host that already
    /// scrolls (the dashboard page) needs, since a scroll view inside a scroll view
    /// swallows the wheel.
    var maxListHeight: CGFloat = AgentsSection.defaultMaxListHeight
    /// Called with the list's shown height and its two-row floor whenever either
    /// changes, and with nil when the section has no sessions. The island sizes the
    /// list to the screen from it (`IslandLayoutModel`, `IslandHeightRules`); nil
    /// everywhere else.
    var onListGeometry: ((AgentsListGeometry?) -> Void)? = nil
    /// The island's: called as a row's jump starts, it hands back what to call once the session's
    /// window is in front — the island closes then, if it is still that open's latest jump
    /// (notch-island spec 2026-10-29 § 3.5, Jump from the island). nil elsewhere.
    var onJumpStarted: (@MainActor () -> (@MainActor @Sendable () -> Void))? = nil
    let onEnable: () -> Void

    nonisolated static let defaultTitle = "Agents"
    /// About five rows. Past this the list scrolls instead of growing the popover.
    nonisolated static let defaultMaxListHeight: CGFloat = 260
    /// The heading and the link sit 4 pt in from the card's edge.
    nonisolated static let headerInset: CGFloat = 4
    nonisolated static let surface: OMPopoverSurface = .group

    /// The 1 pt line between two rows.
    nonisolated static let hairlineHeight: CGFloat = 1
    /// Used only until the list has measured itself once, so the section never
    /// flashes at 1 pt on the first frame; also what a row not measured yet counts
    /// as in the popover's two-row floor (`minimumListHeight`).
    nonisolated static let estimatedRowHeight: CGFloat = 54

    @State private var listHeight: CGFloat = 0
    /// The list's frame as last laid out: its content, up to `maxListHeight`.
    @State private var shownHeight: CGFloat = 0
    /// Each row's height as last laid out, by session id, so the first two are known
    /// whichever sessions lead the list.
    @State private var rowHeights: [String: CGFloat] = [:]
    /// The rows' order while the pointer is over them.
    @State private var hold = AgentRowHold()
    /// Which requests' buttons answer already.
    @State private var arming = AgentArming()
    /// Each session's CPU and memory and the scale to print them on: a busy row's suffix (spec
    /// 2026-11-19 agent resources § Where it shows).
    @ObservedObject private var monitor = AgentResourceMonitor.shared
    @ObservedObject private var settings = SettingsStore.shared
    /// The held requests, for the rows that offer Allow and Deny.
    @ObservedObject private var broker = PermissionBroker.shared
    /// What became of the last requests, for two seconds.
    @ObservedObject private var traces = AgentRowTraces.shared

    var body: some View {
        VStack(alignment: .leading, spacing: OMSpacing.s) {
            OMSectionHeader(title: title, trailing: sessions.isEmpty ? nil : Self.sessionsCaption(sessions.count))
                .padding(.horizontal, textInset)
            Group {
                if shownRows.isEmpty {
                    emptyRow
                } else {
                    list
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .modifier(ListSurface(embedded: embedded))
            if !hooksInstalled {
                Button(AgentListCopy.installHooks, action: onEnable)
                    .buttonStyle(.omLink)
                    .help(AgentListCopy.installHooksLinkHelp)
                    .padding(.horizontal, textInset)
            }
        }
        // A section with no rows has no list to size: the host drops the last report.
        .onChange(of: shownRows.isEmpty, initial: true) { _, isEmpty in
            if isEmpty { onListGeometry?(nil) }
        }
        // The report, published whenever it changes and only then (ruling R2): a new
        // shown height, a row that measured itself again, or rows that moved into first
        // place without measuring again.
        .onChange(of: listGeometry, initial: true) { _, geometry in
            if let geometry { onListGeometry?(geometry) }
        }
        // The heights of sessions that have gone are never read again.
        .onChange(of: shownRows.map(\.id)) { _, ids in
            rowHeights = rowHeights.filter { ids.contains($0.key) }
        }
    }

    private var liveRows: [AgentSession] { Self.rows(sessions, grouped: grouped) }
    private var scope: String { source?.rawValue ?? Self.scope(sessions, grouped: grouped) }
    /// What the list draws, and what its geometry is reported for.
    private var shownRows: [AgentSession] { hold.rows(live: liveRows, scope: scope) }

    // MARK: - List

    private var list: some View {
        ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: 0) {
                let rows = shownRows
                ForEach(Array(rows.enumerated()), id: \.element.id) { index, session in
                    if index > 0 { hairline }
                    row(session)
                        // Under the pointer a row may grow and does not shrink (`AgentRowHold`).
                        .frame(minHeight: hold.floor(session.id, scope: scope), alignment: .top)
                        // Each row's own height, for the popover's two-row floor (C4); the
                        // report goes out through `listGeometry` (R2).
                        .onGeometryChange(for: CGFloat.self) { proxy in
                            proxy.size.height
                        } action: { height in
                            hold.measured(session.id, from: rowHeights[session.id], to: height)
                            rowHeights[session.id] = height
                        }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                // Self-sizing scroll view: measure the content, then take exactly
                // that height up to the cap. `.task(id:)` rather than a preference
                // key so the write to @State stays on the main actor under Swift 6.
                GeometryReader { proxy in
                    Color.clear.task(id: proxy.size.height) { listHeight = proxy.size.height }
                }
            }
        }
        // With an infinite cap all three collapse to "exactly the content height,
        // no indicators, no scrolling" — the list just grows.
        .frame(height: min(listHeight > 0 ? listHeight : estimatedHeight, maxListHeight))
        // The frame as shown, from the layout pass that produced it: the pass in which
        // the popover measures its own height, so the host's `popover − list` stays put
        // when the cap moves (spec 2026-10-27). Sent from here at once as well as through
        // `listGeometry`'s `.onChange`: through `.onChange` alone it would lag the
        // popover's height by an update and the cap would flip for ever (plan D2). The
        // re-send that follows carries the same value and is dropped by the host.
        .onGeometryChange(for: CGFloat.self) { proxy in
            proxy.size.height
        } action: { height in
            shownHeight = height
            if let geometry = listGeometry { onListGeometry?(geometry) }
        }
        .scrollIndicators(listHeight > maxListHeight ? .automatic : .never)
        .scrollDisabled(listHeight <= maxListHeight)
        // A scrolled row never paints past the card's corners.
        .clipShape(embedded ? AnyShape(Rectangle()) : AnyShape(OMCornerShape(Self.surface.corner)))
        .onHover { inside in hold.pointer(inside: inside, live: liveRows, scope: scope, heights: rowHeights) }
        // A row's menu reaches over the list's edge and takes the pointer with it.
        .onMenuTracking { hold.menu(open: $0, live: liveRows, scope: scope, heights: rowHeights) }
        .onChange(of: liveRows) { _, live in hold.changed(live: live, scope: scope, heights: rowHeights) }
        // Another page can hold the very same rows: its order is frozen under its own name.
        .onChange(of: scope) { _, scope in hold.changed(live: liveRows, scope: scope, heights: rowHeights) }
        .modifier(AgentArmingClock(rows: AgentArming.rows(shownRows, heights: rowHeights), arming: $arming))
        // The island closed under the pointer: it opens again in the live order.
        .onDisappear { hold = AgentRowHold() }
    }

    /// The 1 pt line between rows, inset to the rows' text edge.
    private var hairline: some View {
        Rectangle()
            .fill(.om(.hairline))
            .frame(height: Self.hairlineHeight)
            .padding(.horizontal, OMAgentRow.horizontalPadding)
    }

    /// Both list shapes go through here, so the grouped All tab and the flat
    /// provider tab get the same buttons from one place.
    private func row(_ session: AgentSession) -> some View {
        OMAgentRow(
            session: session,
            showsProviderIcon: grouped,
            resources: Self.resourceSuffix(
                for: session, figures: monitor.bySession, scale: settings.agentsCPUScale,
                cores: ProcessInfo.processInfo.activeProcessorCount
            ),
            held: broker.pending(for: session.id),
            trace: traces.bySession[session.id],
            isArmed: arming.isArmed(session.pendingPermissionID),
            missedTab: traces.missedTabs.contains(session.id),
            onAllow: { Self.answer(session, .allow, arming: &arming) },
            onDeny: { Self.answer(session, .deny, arming: &arming) },
            onDisclosure: { hold.disclosed(session.id, open: $0) },
            action: { Self.jump(to: session, onLanded: onJumpStarted?()) }
        )
        .opacity(Self.rowOpacity(for: session))
        .projectRenaming(session, inset: OMAgentRow.horizontalPadding) {
            hold.naming(session.id, $0, live: liveRows, scope: scope, heights: rowHeights)
        }
    }

    /// A row's jump; with `onLanded`, told once the session's app is in front, never on failure.
    static func jump(to session: AgentSession, onLanded: (@MainActor @Sendable () -> Void)?) {
        guard let onLanded else {
            SessionActivator.jump(to: session)
            return
        }
        SessionActivator.jump(to: session) { landed in
            if landed { onLanded() }
        }
    }

    /// A row can outlive the request it was drawn for — the hold expires, or you
    /// switched back to the terminal — so the id is re-read at click time and the
    /// broker ignores an id it has already answered. The half second is asked here, with the
    /// moment of the press: the button is only drawn from it.
    static func answer(_ session: AgentSession, _ decision: PermissionDecision, arming: inout AgentArming) {
        guard let id = session.pendingPermissionID, arming.press(id, now: AgentArming.uptime) else { return }
        PermissionBroker.shared.answer(id: id, decision)
    }

    private var emptyRow: some View {
        Text(AgentListCopy.empty)
            .font(.system(size: 12.5))
            .foregroundStyle(.om(.secondary))
            .padding(.horizontal, OMAgentRow.horizontalPadding)
            .padding(.vertical, OMAgentRow.verticalPadding)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var estimatedHeight: CGFloat {
        CGFloat(sessions.count) * Self.estimatedRowHeight + CGFloat(max(0, sessions.count - 1)) * Self.hairlineHeight
    }

    /// The heading's and the link's inset: the card's edge, or the rows' text when embedded.
    private var textInset: CGFloat {
        embedded ? OMAgentRow.horizontalPadding : Self.headerInset
    }

    /// The list's report as of this body (ruling R2): its shown height and the floor of
    /// the rows that lead it now. nil while there is nothing to list or the frame has
    /// not been laid out yet, so a section that just appeared never wipes a report the
    /// host already holds.
    private var listGeometry: AgentsListGeometry? {
        guard !shownRows.isEmpty, shownHeight > 0 else { return nil }
        return AgentsListGeometry(
            shownHeight: shownHeight,
            minimumHeight: Self.minimumListHeight(
                rowIDs: shownRows.map(\.id),
                rowHeights: rowHeights
            ),
            contentHeight: listHeight > 0 ? listHeight : nil
        )
    }
}

/// The list's own group card, unless the host draws one around the whole section.
private struct ListSurface: ViewModifier {
    let embedded: Bool

    func body(content: Content) -> some View {
        if embedded {
            content
        } else {
            content.popoverSurface(AgentsSection.surface)
        }
    }
}

// MARK: - Grouping and ordering (pure, unit-tested)

extension AgentsSection {
    /// Non-empty groups in state order (needs you → working → done → idle). The longest wait
    /// leads the first group, the most recently active session each of the others.
    nonisolated static func groups(_ sessions: [AgentSession]) -> [AgentGroup] {
        AgentState.allCases
            .sorted { $0.rank < $1.rank }
            .compactMap { state in
                let members = sessions
                    .filter { $0.state == state }
                    .sorted { state == .needsYou ? waitsLonger($0, $1) : $0.lastEventAt > $1.lastEventAt }
                return members.isEmpty ? nil : AgentGroup(state: state, sessions: members)
            }
    }

    /// Flat list for a provider tab: anything waiting for you first, the longest wait on top,
    /// then most recent activity first.
    nonisolated static func flat(_ sessions: [AgentSession]) -> [AgentSession] {
        sessions.sorted { a, b in
            let aWaits = a.state == .needsYou
            let bWaits = b.state == .needsYou
            if aWaits != bWaits { return aWaits }
            return aWaits ? waitsLonger(a, b) : a.lastEventAt > b.lastEventAt
        }
    }

    /// Since when it waits, not when it last said something: a second event of a waiting session
    /// must not move the row under a click. Two that began together stand by id.
    nonisolated static func waitsLonger(_ a: AgentSession, _ b: AgentSession) -> Bool {
        a.stateSince == b.stateSince ? a.id < b.id : a.stateSince < b.stateSince
    }

    /// The rows in list order. All tab: every state group in turn, in the order
    /// `groups` gives each — the order the headings used to carry, now one card with the state
    /// on each row. Provider tab: `flat`.
    nonisolated static func rows(_ sessions: [AgentSession], grouped: Bool) -> [AgentSession] {
        grouped ? groups(sessions).flatMap(\.sessions) : flat(sessions)
    }

    /// Which list this is, for the frozen order: every session's, or one agent's page.
    nonisolated static func scope(_ sessions: [AgentSession], grouped: Bool) -> String {
        grouped ? "all" : sessions.first?.source.rawValue ?? ""
    }

    nonisolated static func sessionsCaption(_ count: Int) -> String {
        count == 1 ? "1 agent" : "\(count) agents"
    }

    /// A turn that stopped on an error is news, not finished work.
    nonisolated static func rowOpacity(for session: AgentSession) -> Double {
        session.turnEnd?.reason == .error ? 1 : rowOpacity(session.state)
    }

    /// Finished work stays readable but stops competing with live rows.
    nonisolated static func rowOpacity(_ state: AgentState) -> Double {
        (state == .done || state == .idle) ? 0.7 : 1
    }

    /// A row's suffix: the figures the session shows, by session id
    /// (`AgentResourceMonitor.bySession`), from 50% CPU per core or 4 GB up
    /// (`AgentResourceCopy.islandSuffix`). Nothing for a row that needs the user
    /// (`AgentRowText.carriesAction`), whose badge and question keep the half column's width;
    /// nothing for a session without a tty (Decision 3), an older session on a shared tty or a
    /// session whose tty a newer tab reuses.
    nonisolated static func resourceSuffix(
        for session: AgentSession, figures: [String: AgentResourceRules.Figures], scale: AgentCPUScale, cores: Int
    ) -> String? {
        guard !AgentRowText.carriesAction(session) else { return nil }
        return AgentResourceCopy.islandSuffix(figures[session.id], scale: scale, cores: cores)
    }

    /// The least the popover may cap the list to (popover height budget spec
    /// 2026-10-27, Q2, plan rulings C4 and R2): the first two rows in list order as
    /// measured, with the hairline between them, so the second row is never clipped;
    /// the first row alone when it is the only one; 54 pt for a row not measured yet.
    nonisolated static func minimumListHeight(rowIDs: [String], rowHeights: [String: CGFloat]) -> CGFloat {
        guard let firstID = rowIDs.first else { return 0 }
        let first = rowHeights[firstID] ?? estimatedRowHeight
        guard rowIDs.count > 1 else { return first }
        return first + hairlineHeight + (rowHeights[rowIDs[1]] ?? estimatedRowHeight)
    }
}

#if DEBUG
#Preview("Agents — grouped, light") {
    AgentsSection(sessions: AgentPreviewData.mixed, grouped: true, hooksInstalled: true, onEnable: {})
        .padding().frame(width: 360)
}

#Preview("Agents — grouped, dark") {
    AgentsSection(sessions: AgentPreviewData.mixed, grouped: true, hooksInstalled: true, onEnable: {})
        .padding().frame(width: 360).preferredColorScheme(.dark)
}

#Preview("Agents — flat provider tab") {
    AgentsSection(
        sessions: AgentPreviewData.mixed.filter { $0.source == .claude },
        grouped: false,
        hooksInstalled: true,
        onEnable: {}
    )
    .padding().frame(width: 360)
}

#Preview("Agents — empty, hooks missing") {
    AgentsSection(sessions: [], grouped: true, hooksInstalled: false, onEnable: {})
        .padding().frame(width: 360)
}

#Preview("Agents — long list scrolls") {
    AgentsSection(
        sessions: AgentPreviewData.mixed + (1...6).map {
            AgentPreviewData.session("Project \($0)", .idle, minutes: Double($0) * 7)
        },
        grouped: true,
        hooksInstalled: true,
        onEnable: {}
    )
    .padding().frame(width: 360)
}
#endif
