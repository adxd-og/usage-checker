import SwiftUI

/// The Agents tab's Live card (`Dashboard-Agents(-Light).dc.html`; liquid-glass spec
/// § Screens, "Agents", and § Components, "Agent row (dashboard)"). It shows "Live" and
/// how many sessions are running, then one row per session: the 3.0 agent row at the
/// dashboard's size, with the provider logo and a state dot at its bottom-right, Needs
/// you in the accent, Allow filled and Deny on glass. Hairlines split the rows. The card
/// is full width, and the page scrolls, so the list never does. Finished sessions are
/// listed in History, which the header's "All chats in History ›" opens. Every session
/// that runs in a terminal shows its CPU and memory beside the elapsed time (spec 2026-11-19
/// agent resources).
struct AgentsLiveCard: View {
    let sessions: [AgentSession]
    /// The figures each live session shows, by session id (`AgentResourceMonitor.bySession`):
    /// on a shared tty only the most recently active session has them.
    var figures: [String: AgentResourceRules.Figures] = [:]
    /// The scale Settings › Menu bar › Agents chose (`SettingsStore.agentsCPUScale`).
    var scale: AgentCPUScale = .perCore
    /// `ProcessInfo.activeProcessorCount`, read by the host: Whole Mac divides by it.
    var cores: Int = 1
    /// Which list this is (`AgentsHistoryView.listScope`): the frozen order belongs to one.
    var scope: String = "all"
    /// The link's action. The host owns it: it knows the source filter, and the provider
    /// switch goes through `DashboardState` (`AgentsLinkRules`).
    let onShowHistory: () -> Void

    /// The held requests, for the rows that offer Allow and Deny.
    @ObservedObject private var broker = PermissionBroker.shared
    /// What became of the last requests, for two seconds.
    @ObservedObject private var traces = AgentRowTraces.shared
    /// The rows' order while the pointer is over them. The source filter can change under a pointer
    /// that has not moved (from the keyboard or VoiceOver), and every choice of it starts with the
    /// live order (`scope`).
    @State private var hold = AgentRowHold()
    /// Each row's height as last laid out, by session id: what the row keeps under the pointer.
    @State private var rowHeights: [String: CGFloat] = [:]
    /// Which requests' buttons answer already.
    @State private var arming = AgentArming()

    /// Rows from both sources can mix here (the filter's All), so each wears its logo.
    nonisolated static let showsProviderIcon = true

    /// The mockup draws these rows a size up from the popover's (28 pt logo, 13.5 pt title).
    nonisolated static let rowMetrics: OMAgentRowMetrics = .dashboard

    /// State order (needs you with the longest wait first, then working, done, idle, each most
    /// recent first): the popover's All tab, whichever source the filter shows. The CPU and memory
    /// figures a row prints never move it.
    nonisolated static func rows(_ sessions: [AgentSession]) -> [AgentSession] {
        AgentsSection.rows(sessions, grouped: true)
    }

    /// A row's figures, "212% CPU · 3.4 GB", for every measured session; nothing for a session
    /// without a tty (Decision 3) or for an older session on a shared tty.
    nonisolated static func resourceText(
        for session: AgentSession, figures: [String: AgentResourceRules.Figures], scale: AgentCPUScale, cores: Int
    ) -> String? {
        AgentResourceCopy.dashboardText(figures[session.id], scale: scale, cores: cores)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
                .padding(.horizontal, AgentsLayout.cardHorizontalPadding)
            Color.clear
                .frame(height: AgentsLayout.liveHeaderGap)
                .accessibilityHidden(true)
            list
                .padding(.horizontal, AgentsLayout.liveRowsInset)
        }
        .padding(.top, AgentsLayout.cardVerticalPadding)
        .padding(.bottom, AgentsLayout.liveBottomPadding)
        .dashboardCard(padding: 0)
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline, spacing: AgentsLayout.liveTitleCountSpacing) {
            Text(AgentsCopy.liveTitle)
                .font(.system(size: AgentsLayout.liveTitleSize, weight: .semibold))
                .foregroundStyle(.om(.text))
                .accessibilityAddTraits(.isHeader)
            if let count = AgentsCopy.liveCount(sessions.count) {
                Text(count)
                    .font(.system(size: AgentsLayout.liveCountSize))
                    .monospacedDigit()
                    .foregroundStyle(.om(.secondary))
            }
            Spacer(minLength: OMSpacing.m)
            Button(AgentsCopy.historyLink, action: onShowHistory)
                .buttonStyle(.omLink)
        }
    }

    @ViewBuilder
    private var list: some View {
        let live = Self.rows(sessions)
        let rows = hold.rows(live: live, scope: scope)
        if rows.isEmpty {
            Text(AgentsCopy.liveEmpty)
                .font(.system(size: AgentsLayout.liveCountSize))
                .foregroundStyle(.om(.secondary))
                .padding(.horizontal, OMAgentRow.horizontalPadding)
                .padding(.vertical, AgentsLayout.liveRowPadding)
                .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(rows.enumerated()), id: \.element.id) { index, session in
                    if index > 0 { hairline }
                    row(session)
                        // Under the pointer a row may grow and does not shrink (`AgentRowHold`).
                        .frame(minHeight: hold.floor(session.id, scope: scope), alignment: .top)
                        .onGeometryChange(for: CGFloat.self) { proxy in
                            proxy.size.height
                        } action: { height in
                            hold.measured(session.id, from: rowHeights[session.id], to: height)
                            rowHeights[session.id] = height
                        }
                }
            }
            .onHover { inside in hold.pointer(inside: inside, live: live, scope: scope, heights: rowHeights) }
            // A row's menu reaches over the list's edge and takes the pointer with it.
            .onMenuTracking { hold.menu(open: $0, live: live, scope: scope, heights: rowHeights) }
            .onChange(of: live) { _, live in hold.changed(live: live, scope: scope, heights: rowHeights) }
            .onChange(of: scope) { _, scope in hold.changed(live: live, scope: scope, heights: rowHeights) }
            // The heights of sessions that have gone are never read again.
            .onChange(of: rows.map(\.id)) { _, ids in rowHeights = rowHeights.filter { ids.contains($0.key) } }
            .modifier(AgentArmingClock(rows: AgentArming.rows(rows, heights: rowHeights), arming: $arming))
            .onDisappear { hold = AgentRowHold() }
        }
    }

    /// The 1 pt line between rows, on the rows' text edge: the card's 24 pt inset.
    private var hairline: some View {
        Rectangle()
            .fill(.om(.hairline))
            .frame(height: 1)
            .padding(.horizontal, OMAgentRow.horizontalPadding)
    }

    /// Allow and Deny go through `AgentsSection.answer`, the popover's answer rule.
    private func row(_ session: AgentSession) -> some View {
        OMAgentRow(
            session: session,
            showsProviderIcon: Self.showsProviderIcon,
            metrics: Self.rowMetrics,
            resources: Self.resourceText(for: session, figures: figures, scale: scale, cores: cores),
            held: broker.pending(for: session.id),
            trace: traces.bySession[session.id],
            isArmed: arming.isArmed(session.pendingPermissionID),
            missedTab: traces.missedTabs.contains(session.id),
            onAllow: { AgentsSection.answer(session, .allow, arming: &arming) },
            onDeny: { AgentsSection.answer(session, .deny, arming: &arming) },
            onDisclosure: { hold.disclosed(session.id, open: $0) },
            action: { SessionActivator.jump(to: session) }
        )
        .padding(.vertical, AgentsLayout.liveRowOuterPadding)
        .opacity(AgentsSection.rowOpacity(for: session))
        .projectRenaming(session, inset: OMAgentRow.horizontalPadding) {
            hold.naming(session.id, $0, live: Self.rows(sessions), scope: scope, heights: rowHeights)
        }
    }
}

#if DEBUG
#Preview("Live card — dark") {
    AgentsLiveCard(sessions: AgentPreviewData.mixed, onShowHistory: {})
        .padding()
        .frame(width: 900)
        .preferredColorScheme(.dark)
}

#Preview("Live card — light") {
    AgentsLiveCard(sessions: AgentPreviewData.mixed, onShowHistory: {})
        .padding()
        .frame(width: 900)
}

#Preview("Live card — nothing running") {
    AgentsLiveCard(sessions: [], onShowHistory: {})
        .padding()
        .frame(width: 900)
}
#endif
