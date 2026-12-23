import AppKit
import SwiftUI
import Combine

/// The status item: its pills, its tooltip, and its click, which opens and closes the island
/// (notch-island spec 2026-10-29 § 3.1, Entry points). Shown per Show in menu bar (§ 3.7,
/// D4). The island is `IslandController`'s.
@MainActor
final class StatusBarController: NSObject {
    /// The item while it is shown; nil while Show in menu bar hides it. Removed and made
    /// again rather than set invisible: `isVisible = false` is saved under the item's
    /// autosave name in the defaults domain a 3.x copy shares, which would then start with no
    /// item and no notch to open it from (ruling R9).
    private(set) var statusItem: NSStatusItem?
    private let island: IslandController
    nonisolated(unsafe) private var snapshotObserver: (any NSObjectProtocol)?
    /// The tooltip's keep-awake line follows the model, not only the snapshot.
    private var keepAwakeObserver: AnyCancellable?
    /// Show in menu bar, as `SettingsStore` publishes it.
    private var visibilityObserver: AnyCancellable?
    /// The pointer coming onto the item, which is when its tooltip is read.
    private var pointerEntry: PointerEntry?

    init(island: IslandController) {
        self.island = island
        super.init()
        // The tooltip is built when its data changes, once per poll, and again as the pointer comes
        // in (`configureButton`), which is when its age has to be right. No timer: a wall-clock tick
        // on top of the poll was pure waste (and was never invalidated).
        observeSnapshotForTooltip()
        observeKeepAwakeForTooltip()
        // A click on the item is its own toggle's, never also an outside click.
        island.statusItemWindow = { [weak self] in self?.statusItem?.button?.window }
        // Whenever the island's pills change their set (a space whose menu bar goes or comes back, a
        // click on a pill its display had left behind), the item follows.
        island.updateStatusItemVisibility = { [weak self] in
            self?.updateVisibility(setting: SettingsStore.shared.showInMenuBar)
        }
        observeVisibility()
    }

    deinit {
        if let observer = snapshotObserver {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    // MARK: - Shown or hidden (§ 3.7, D4)

    private func observeVisibility() {
        // `@Published` sends before the property changes, so the sent value is the new one;
        // the first send is the current value, which places the item at launch.
        visibilityObserver = SettingsStore.shared.$showInMenuBar
            .sink { [weak self] setting in
                self?.updateVisibility(setting: setting)
            }
        // A display gaining or losing the island (a lid, an external display, a menu bar that hides) moves the answer.
        NotificationCenter.default.addObserver(
            self, selector: #selector(screensChanged(_:)),
            name: NSApplication.didChangeScreenParametersNotification, object: nil
        )
        // A lid closed during sleep moves it too, the same signals `IslandController` re-reads on.
        let workspace = NSWorkspace.shared.notificationCenter
        for name in [
            NSWorkspace.didWakeNotification,
            NSWorkspace.screensDidSleepNotification,
            NSWorkspace.screensDidWakeNotification,
            NSWorkspace.sessionDidBecomeActiveNotification,
        ] {
            workspace.addObserver(self, selector: #selector(woke(_:)), name: name, object: nil)
        }
        DistributedNotificationCenter.default().addObserver(
            self, selector: #selector(woke(_:)),
            name: Notification.Name("com.apple.screenIsUnlocked"), object: nil
        )
    }

    @objc private func screensChanged(_ note: Notification) {
        updateVisibility(setting: SettingsStore.shared.showInMenuBar)
    }

    /// Read now and a second later, since the first read of the screens after these can be stale
    /// (`IslandController.woke`, P0 run 1). A stale "island display attached" would leave no item
    /// and no notch to open the island from.
    @objc private func woke(_ note: Notification) {
        updateVisibility(setting: SettingsStore.shared.showInMenuBar)
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(1))
            self?.updateVisibility(setting: SettingsStore.shared.showInMenuBar)
        }
    }

    private func updateVisibility(setting: Bool?) {
        let shown = StatusItemVisibilityRules.isShown(
            setting: setting,
            islandDisplayAttached: StatusItemVisibilityRules.islandDisplayAttached(IslandScreen.current())
        )
        if shown, statusItem == nil {
            let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
            // AppKit names the first item "Item-0" and keeps its menu-bar position under
            // that name in the defaults 3.x shares; a recreated item would get a new name
            // and lose the place the user dragged it to.
            item.autosaveName = "Item-0"
            statusItem = item
            configureButton(item)
        } else if !shown, let item = statusItem {
            NSStatusBar.system.removeStatusItem(item)
            statusItem = nil
            pointerEntry = nil
        }
    }

    private func configureButton(_ item: NSStatusItem) {
        guard let button = item.button else { return }
        button.action = #selector(toggleIsland)
        button.target = self

        let host = NSHostingView(rootView: MenuBarHostView(state: AppState.shared))
        host.translatesAutoresizingMaskIntoConstraints = false
        button.addSubview(host)
        NSLayoutConstraint.activate([
            host.leadingAnchor.constraint(equalTo: button.leadingAnchor, constant: 2),
            host.trailingAnchor.constraint(equalTo: button.trailingAnchor, constant: -2),
            host.centerYAnchor.constraint(equalTo: button.centerYAnchor),
        ])
        pointerEntry = PointerEntry(view: button) { [weak self] in self?.updateTooltip() }
        updateTooltip()
    }

    /// The item opens the island on its own display (a panel under it when that display has
    /// no island, spec 2026-11-03) and closes it when it is open (§ 3.1).
    @objc private func toggleIsland() {
        guard let frame = statusItem?.button?.window?.frame else { return }
        island.handle(.statusItem(buttonFrame: frame))
    }

    private func observeSnapshotForTooltip() {
        snapshotObserver = NotificationCenter.default.addObserver(
            forName: .snapshotUpdated,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.updateTooltip()
            }
        }
    }

    /// `@Published` sends before the property changes, so the tooltip is built from the
    /// value delivered here, not from `KeepAwakeModel.shared.state` (still the old one).
    /// The model is `@MainActor` like this controller: a plain call, as in `UsageNotifier`.
    private func observeKeepAwakeForTooltip() {
        keepAwakeObserver = KeepAwakeModel.shared.$state
            .removeDuplicates()
            .sink { [weak self] state in
                self?.updateTooltip(keepAwake: state)
            }
    }

    private func updateTooltip(keepAwake: KeepAwakeState? = nil) {
        statusItem?.button?.toolTip = Self.tooltipText(
            snapshot: AppState.shared.snapshot,
            mode: SettingsStore.shared.percentMode,
            keepAwake: keepAwake ?? KeepAwakeModel.shared.state,
            pollsNothing: AppState.shared.pollsNothing,
            week: AppState.shared.weekCosts
        )
    }

    /// Every line of the status item's tooltip, from the snapshot and the week's dollars. Pure, so
    /// the wording — and which way each number counts — is unit-tested rather than
    /// eyeballed on a hover.
    ///
    /// Every provider with data gets a block; a retained one is headed by the line
    /// that says why its numbers aren't moving, a healthy one by its name and plan. Under it a
    /// last-known window dates itself where its block also holds a current one. While keep
    /// awake is on, its line comes first (keep-awake spec 2026-10-26, § UI). With every
    /// provider off (`pollsNothing`) the usage part is `NothingOnCopy.tooltip` instead of
    /// "loading…" for good (spec 2026-10-25 § Package 1).
    nonisolated static func tooltipText(
        snapshot: UsageSnapshot,
        mode: PercentDisplay.Mode = .used,
        keepAwake: KeepAwakeState = .idle,
        pollsNothing: Bool = false,
        week: [String: Double] = [:],
        now: Date = Date(),
        calendar: Calendar = .current,
        locale: Locale = .current
    ) -> String {
        let usage = pollsNothing
            ? NothingOnCopy.tooltip
            : usageTooltip(snapshot: snapshot, mode: mode, week: week, now: now, calendar: calendar, locale: locale)
        guard let line = KeepAwakeCopy.tooltipLine(keepAwake, now: now, calendar: calendar, locale: locale) else {
            return usage
        }
        return "\(line)\n\n\(usage)"
    }

    /// The dollars of one provider's block: under windows what its page shows
    /// (`ProviderGridRules.weekRow`); without them the reading's own, which the heading dates.
    nonisolated private static func weekDollars(for service: ServiceSnapshot, week: [String: Double]) -> Double? {
        guard WindowRanking.detailHero(for: service) != nil else { return service.weekCost }
        return ProviderGridRules.weekRow(for: service, week: week)?.dollars
    }

    /// What one window's line prints after its name: its figure; where the block's windows are not
    /// all as old as the heading says, a last-known one adds since when ("last known 40% (as of 13:05)").
    nonisolated private static func windowReading(
        _ figure: String, of bucket: UsageBucket, in service: ServiceSnapshot,
        now: Date, calendar: Calendar, locale: Locale
    ) -> String {
        let heading = service.headlineLastKnownAt(now: now)
        let headingSpeaksForAll = service.buckets.allSatisfy { service.lastKnownAt($0, now: now) == heading }
        guard !headingSpeaksForAll,
              let stamp = RetainedCopy.lastKnownStamp(for: bucket, of: service, now: now, calendar: calendar, locale: locale)
        else { return figure }
        return "last known \(figure) (as of \(stamp))"
    }

    /// The tooltip's usage part: one block per provider with data, then when it was updated.
    nonisolated private static func usageTooltip(
        snapshot: UsageSnapshot,
        mode: PercentDisplay.Mode,
        week: [String: Double],
        now: Date,
        calendar: Calendar,
        locale: Locale
    ) -> String {
        let services = snapshot.services.filter { !$0.buckets.isEmpty || $0.weekCost != nil }
        guard !services.isEmpty else { return "Brioche — loading…" }
        var lines: [String] = []
        for service in services {
            func reading(_ figure: String, of bucket: UsageBucket) -> String {
                windowReading(figure, of: bucket, in: service, now: now, calendar: calendar, locale: locale)
            }
            if !lines.isEmpty { lines.append("") }
            lines.append(service.isRetained
                         ? MenuBarLabel.text(for: service, mode: mode, now: now,
                                             calendar: calendar, locale: locale)
                         : PopoverCopy.nameLine(for: service))
            // Which windows appear is a question about usage, not about display: an
            // untouched window is hidden at 0% used, and it is still the untouched
            // window when the app is counting down from 100.
            for b in service.buckets where b.clampedPercent > 0 || b.kind == .session || b.id == "seven_day" {
                // A prepaid credit pool is money, not a window counting down: its line
                // says what the Claude tab's row says, "$231 / $250", in either mode.
                if let credit = b.credit {
                    let dollars = CreditCopy.value(
                        usedDollars: credit.usedDollars, limitDollars: credit.limitDollars
                    )
                    lines.append("  \(b.label): \(reading(dollars, of: b))")
                    continue
                }
                lines.append("  \(b.label): \(reading(PercentDisplay.percentPhrase(b.clampedPercent, mode: mode), of: b))")
            }
            if let cost = weekDollars(for: service, week: week) {
                lines.append("  Last 7 days: \(CostCopy.worded(MoneyCopy.cents(cost), of: service))")
            }
        }
        let updated = snapshot.fetchedAt
        if updated.timeIntervalSince1970 > 1 {
            lines.append("")
            lines.append("Updated \(DurationCopy.ago(updated, now: now))")
        }
        return lines.joined(separator: "\n")
    }
}

extension Notification.Name {
    static let snapshotUpdated = Notification.Name("com.usagetracker.snapshotUpdated")
    /// Posted when something outside the status item wants the island on screen: an agent
    /// notification the user acted on (`UsageNotifier`). Opens it on the display under the
    /// pointer and leaves an open island open (notch-island spec 2026-10-29 § 3.1). `object` may be
    /// a provider's id: the island then shows that provider's page.
    static let showPopover = Notification.Name("com.usagetracker.showPopover")
}

private struct MenuBarHostView: View {
    @ObservedObject var state: AppState

    var body: some View {
        HStack(spacing: 2) {
            KeepAwakeMarkerSlot()
            MenuBarLabel(snapshot: state.snapshot, now: Date())
        }
    }
}

/// The keep-awake marker before the label (spec 2026-10-26, § UI, Menu bar). Its own view
/// observing the model, as `AgentsPillSlot` observes the agent store, so a model change
/// redraws this glyph and not the provider pills; outside `MenuBarLabel`, so stale usage
/// does not dim it. VoiceOver reads the tooltip's line.
private struct KeepAwakeMarkerSlot: View {
    @ObservedObject private var model = KeepAwakeModel.shared

    var body: some View {
        let now = Date()
        if let marker = KeepAwakeCopy.menuBarMarker(model.state, now: now) {
            Text(marker)
                .font(.system(size: 13))
                .foregroundStyle(.primary)
                .padding(.leading, 2)
                .accessibilityLabel(KeepAwakeCopy.tooltipLine(model.state, now: now) ?? "")
        }
    }
}
