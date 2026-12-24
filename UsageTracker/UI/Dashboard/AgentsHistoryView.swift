import SwiftUI

/// The dashboard's Agents tab: how many sessions finished inside the selected range,
/// and what is running right now. Live rows come from `AgentSessionStore`; the count
/// comes from `agent-sessions.jsonl` via `DashboardState.agentRecords`. The finished
/// sessions themselves are listed in History (liquid-glass spec § Removals).
struct AgentsHistoryView: View {
    @ObservedObject var dashboard: DashboardState
    @ObservedObject private var agents = AgentSessionStore.shared
    /// Each live session's CPU and memory, and the scale to print them on (spec 2026-11-19 agent
    /// resources § Where it shows).
    @ObservedObject private var monitor: AgentResourceMonitor
    @ObservedObject private var settings = SettingsStore.shared
    /// The log the finished sessions are counted from.
    private let historyURL: URL

    /// The app passes the dashboard alone. A test hosts the whole tab over a monitor and a log of
    /// its own, so it reads neither the real process table nor the real history.
    init(
        dashboard: DashboardState,
        monitor: AgentResourceMonitor = .shared,
        historyURL: URL = AgentPaths.historyURL
    ) {
        self.dashboard = dashboard
        self.monitor = monitor
        self.historyURL = historyURL
    }

    nonisolated static let sourceKey = "agentsHistorySource"

    @AppStorage(AgentsHistoryView.sourceKey, store: AppDefaults.store) private var storedSource: String = "all"
    /// The window's tab. Writing it is how any view switches tabs; the window follows.
    @AppStorage(DashboardTab.storageKey, store: AppDefaults.store) private var storedTab: String = DashboardTab.overview.rawValue

    /// nil = every source. An unknown stored value (a provider that never shipped, a
    /// hand-edited plist) reads as All rather than filtering everything away.
    nonisolated static func selectedSource(_ stored: String) -> AgentSource? {
        stored == "all" ? nil : AgentSource(rawValue: stored)
    }

    /// Which list the Live card shows, for its frozen order (`AgentRowHold`): each choice of the
    /// filter is another one.
    nonisolated static func listScope(_ source: AgentSource?) -> String {
        source?.rawValue ?? "all"
    }

    /// What `.task(id:)` watches. The session count alone misses every same-count
    /// transition — one session ending as another starts, or a session archived and
    /// revived by `claude --resume` — and each of those appends to the log. Nothing else does,
    /// so nothing else reads it again.
    nonisolated static func historyReloadKey(sessions: Int, ended: Int) -> String {
        "\(sessions)-\(ended)"
    }

    private var source: AgentSource? { Self.selectedSource(storedSource) }

    private var liveSessions: [AgentSession] {
        guard let source else { return agents.sessions }
        return agents.sessions.filter { $0.source == source }
    }

    var body: some View {
        let summary = AgentHistorySummary.make(
            records: dashboard.agentRecords, source: source, range: dashboard.range, now: Date()
        )

        return ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                DashboardHeader(
                    title: AgentsCopy.title,
                    trailing: AnyView(headerControls),
                    showsServicePicker: false
                )

                VStack(alignment: .leading, spacing: DashboardCardLayout.spacing) {
                    AgentsStatsCard(tiles: AgentsStatsRules.tiles(summary))

                    AgentsLiveCard(
                        sessions: liveSessions,
                        figures: monitor.bySession,
                        scale: settings.agentsCPUScale,
                        cores: ProcessInfo.processInfo.activeProcessorCount,
                        scope: Self.listScope(source),
                        onShowHistory: { showHistory() }
                    )
                }
                // The mockup's column, whose side gutters the header already sits on.
                .padding(.top, DashboardCardLayout.headerGap)
                .padding(.leading, DashboardShellLayout.columnLeading)
                .padding(.trailing, DashboardShellLayout.columnTrailing)
                .padding(.bottom, DashboardCardLayout.columnBottom)
            }
        }
        // A session ending is what appends to the log, so the live store changing is
        // the cheapest signal that the count is stale. Also runs on first appearance.
        .task(id: Self.historyReloadKey(sessions: agents.sessions.count, ended: agents.endedCount)) {
            await dashboard.refreshAgentHistory(historyURL: historyURL)
        }
        .modifier(ResourceWatch(monitor: monitor))
    }

    /// CPU and memory every 5 s while this tab is on screen (spec 2026-11-19 agent resources
    /// § Sampling). A closed dashboard is hidden, not gone, so the window's own visibility says
    /// when; leaving the tab removes the view. The token is this view instance's own: the
    /// dashboard rebuilds the view when its window shows again, and the old instance's late
    /// "gone" must not switch off the new one.
    struct ResourceWatch: ViewModifier {
        let monitor: AgentResourceMonitor
        @State private var token = UUID()

        func body(content: Content) -> some View {
            content
                .background(WindowVisibilityReader { visible in
                    monitor.setWatching(.agentsTab, by: token, visible)
                })
                .onDisappear { monitor.setWatching(.agentsTab, by: token, false) }
        }
    }

    /// All, then one segment per agent source; the ids are what `selectedSource` reads.
    nonisolated static let sourceItems = [
        OMSegmentItem(id: "all", title: "All"),
        OMSegmentItem(id: "claude", title: "Claude", serviceID: "claude"),
        OMSegmentItem(id: "codex", title: "Codex", serviceID: "codex", sfFallback: "terminal"),
    ]

    /// The mockup's title row: the source filter, then the range, 12 pt apart, in the
    /// header's trailing slot (its provider row stays hidden: this tab is not about one
    /// provider). Neither has number keys: ⌘1–⌘5 are the Dashboard's tabs.
    private var headerControls: some View {
        HStack(spacing: AgentsLayout.headerControlsSpacing) {
            OMSegmentedControl(
                items: Self.sourceItems,
                selection: $storedSource,
                keyboardShortcuts: false,
                accessibilityLabel: AgentsCopy.sourcePickerName
            )
            // The header is a flexible HStack; without this the capsule would stretch
            // across whatever the title leaves free.
            .fixedSize()
            RangePicker(range: $dashboard.range)
        }
    }

    /// "All chats in History ›": History, on the provider the source filter names
    /// (`AgentsLinkRules`); All leaves the provider as it is. The provider goes through
    /// `selectedService`, which stores it under `DashboardState.selectionKey` and also
    /// clears and reloads the provider's numbers. A bare write to that key would leave the
    /// old provider's figures on screen under the new name.
    private func showHistory() {
        let target = AgentsLinkRules.target(source: source)
        if let serviceID = target.serviceID {
            dashboard.selectedService = serviceID
        }
        storedTab = target.tab.rawValue
    }
}
