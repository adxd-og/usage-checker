import SwiftUI
import AppKit

@MainActor
final class FloatingWindowController: NSObject, NSWindowDelegate {
    static let shared = FloatingWindowController()

    private var window: NSWindow?
    private var hostingView: NSHostingView<FloatingMiniView>?

    private override init() { super.init() }

    var isOpen: Bool { window != nil && window?.isVisible == true }

    func toggle() {
        if isOpen { close() } else { open() }
    }

    func open() {
        window = window ?? makeWindow()
        FloatingWindowRules.remember(isOpen: true, in: AppDefaults.store)
        window?.makeKeyAndOrderFront(nil)
    }

    /// At launch: back if it was open when Brioche quit, without taking the keyboard from the app
    /// in front.
    func reopenIfItWasOpen() {
        guard FloatingWindowRules.wasOpen(in: AppDefaults.store) else { return }
        window = window ?? makeWindow()
        window?.orderFrontRegardless()
    }

    func close() {
        window?.close()
    }

    /// Its own ✕, the title bar's button and the island's toggle all end here. Quitting closes no
    /// window, so a window that was open is remembered as open.
    func windowWillClose(_ notification: Notification) {
        FloatingWindowRules.remember(isOpen: false, in: AppDefaults.store)
        // Frees the name for the next window.
        window?.setFrameAutosaveName("")
        window = nil
        hostingView = nil
    }

    private func makeWindow() -> NSWindow {
        let size = FloatingWindowRules.size
        let win = NSPanel(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.titled, .closable, .nonactivatingPanel, .fullSizeContentView, .hudWindow],
            backing: .buffered,
            defer: false
        )
        win.titleVisibility = .hidden
        win.titlebarAppearsTransparent = true
        win.isMovableByWindowBackground = true
        win.level = .floating
        win.collectionBehavior = [.canJoinAllSpaces, .stationary]
        win.hidesOnDeactivate = false
        win.canHide = false
        win.isReleasedWhenClosed = false
        win.backgroundColor = .clear
        win.isOpaque = false
        win.hasShadow = true
        win.delegate = self

        let host = NSHostingView(rootView: FloatingMiniView(state: AppState.shared) { [weak self] in
            self?.close()
        })
        host.frame = NSRect(origin: .zero, size: size)
        host.autoresizingMask = [.width, .height]
        win.contentView = host
        hostingView = host

        // The name goes on before the frame is set: naming a window applies the frame saved under
        // the name, a display that is gone included.
        // `force`: without it AppKit does not promise the frame of a window that has no resize.
        let saved = win.setFrameUsingName(FloatingWindowRules.frameName, force: true) ? win.frame.origin : nil
        win.setFrameAutosaveName(FloatingWindowRules.frameName)
        if let origin = FloatingWindowRules.origin(
            saved: saved, visibleFrames: NSScreen.screens.map(\.visibleFrame), main: NSScreen.main?.visibleFrame
        ) {
            let frame = win.frameRect(forContentRect: NSRect(origin: .zero, size: size))
            win.setFrame(NSRect(origin: origin, size: frame.size), display: false)
        } else {
            win.center()
        }
        return win
    }
}

struct FloatingMiniView: View {
    @ObservedObject var state: AppState
    @ObservedObject private var dashboard = DashboardState.shared
    @ObservedObject private var settings = SettingsStore.shared
    /// Observed here rather than in a slot view: the whole window is four rows,
    /// so re-evaluating it on a hook event costs less than the extra view does.
    @ObservedObject private var agents = AgentSessionStore.shared
    let onClose: () -> Void

    init(state: AppState, onClose: @escaping () -> Void) {
        self.state = state
        self.onClose = onClose
    }

    /// Follows the dashboard's provider selection, so the two windows never
    /// disagree about whose numbers are on screen.
    private var service: ServiceSnapshot? {
        state.snapshot.services.first(where: { $0.id == dashboard.selectedService })
            ?? state.snapshot.services.first
    }

    var body: some View {
        FloatingMiniContent(
            service: service,
            mode: settings.percentMode,
            agents: FloatingMiniLayout.agents(agents.sessions),
            pollsNothing: state.pollsNothing,
            onClose: onClose
        )
        .contextMenu {
            ForEach(FloatingMiniLayout.menuItems(
                services: state.snapshot.services, selectable: dashboard.availableServices, shownID: service?.id
            )) { item in
                Toggle(item.title, isOn: Binding(
                    get: { item.isShown },
                    set: { _ in dashboard.selectedService = item.id }
                ))
            }
        }
    }
}

/// Everything the window draws, with no singletons in it — which is what lets
/// both colour schemes and every empty state be previewed without a running app.
struct FloatingMiniContent: View {
    let service: ServiceSnapshot?
    let mode: PercentDisplay.Mode
    var agents: OMAgentsPill.Appearance? = nil
    /// Every provider is off: the panel says so (`FloatingMiniLayout.content`).
    var pollsNothing: Bool = false
    /// The moment the window is drawn at: the poll, a setting or an agent's event makes this view
    /// again. One for the whole window, so the ring, its line and the header's date agree.
    var now: Date = Date()
    let onClose: () -> Void

    /// The panel is a fixed 260 × 130 (`FloatingWindowController.open`). A hero
    /// ring plus two bar rows fits at 6 pt; at `OMSpacing.s` the second row
    /// clips. This window is the one place where the token is too generous.
    private static let stackSpacing: CGFloat = 6
    /// Wide enough for "All models" shortened to "All" and for "Opus only" → "Opus".
    private static let rowLabelWidth: CGFloat = 62

    private var content: FloatingMiniLayout.Content {
        FloatingMiniLayout.content(for: service, pollsNothing: pollsNothing, now: now)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Self.stackSpacing) {
            header
            if let service, let hero = content.hero {
                heroRow(hero, of: service)
                ForEach(content.rows) { bucket in
                    windowRow(bucket)
                }
            } else if let weekCost = content.weekCost {
                Text(FloatingMiniLayout.spendText(weekCost, for: service))
                    .font(OMFont.bodyStrong)
                    .monospacedDigit()
                    .multilineTextAlignment(.center)
                    .opacity(FloatingMiniLayout.numbersOpacity(content))
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
            } else if let emptyText = content.emptyText {
                Text(emptyText)
                    .font(OMFont.caption)
                    .foregroundStyle(.secondary)
                    // A provider's message can be a whole response body; the panel is
                    // 130 pt tall and never scrolls.
                    .lineLimit(3)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, OMSpacing.m)
        .padding(.vertical, OMSpacing.s)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(
            RoundedRectangle(cornerRadius: OMRadius.tile, style: .continuous)
                .fill(.regularMaterial)
        )
        .overlay(
            RoundedRectangle(cornerRadius: OMRadius.tile, style: .continuous)
                .strokeBorder(OMSurface.hairline, lineWidth: 0.5)
        )
        .padding(2)
    }

    private var header: some View {
        HStack(spacing: OMSpacing.xs) {
            if let service {
                ProviderIconView(serviceID: service.id, sfFallback: service.icon, size: 12)
                    .foregroundStyle(.tint)
                    .frame(width: 14)
                if FloatingMiniLayout.showsState(of: service, over: content) {
                    // The tile's word for the state. Which plan this is can wait; "this
                    // number stopped at 14:05" cannot, and the panel has no spare row.
                    SettingsStatusLabel(status: FloatingMiniLayout.status(of: service), size: FloatingMiniLayout.statusSize)
                        .layoutPriority(1)
                    if let suffix = FloatingMiniLayout.stampText(content, now: now) {
                        Text(suffix)
                            .font(OMFont.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                } else {
                    Text(PopoverCopy.nameLine(for: service))
                        .font(OMFont.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
            } else {
                Text("Brioche")
                    .font(OMFont.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: OMSpacing.xs)
            if let agents {
                HStack(spacing: OMSpacing.xs) {
                    Circle()
                        .fill(.om(agents.dot))
                        .frame(width: 6, height: 6)
                    Text(agents.text)
                        .font(OMFont.menuNumeral)
                        .monospacedDigit()
                        .foregroundStyle(.om(agents.textColor))
                        .lineLimit(1)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(agents.accessibilityLabel)
            }
            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.system(size: FloatingMiniLayout.closeSize, weight: .bold))
                    .foregroundStyle(.secondary)
                    .omHitOutset(OMHitTarget.outset(around: FloatingMiniLayout.closeSize))
            }
            // Plain, as the app's other bare marks: its label's content shape is what answers.
            .buttonStyle(.plain)
            .accessibilityLabel(FloatingMiniLayout.closeLabel)
        }
    }

    private func heroRow(_ hero: UsageBucket, of service: ServiceSnapshot) -> some View {
        HStack(spacing: OMSpacing.m) {
            OMRing(used: hero.clampedPercent, mode: mode, size: .medium,
                   pace: FloatingMiniLayout.pace(for: hero, in: content, now: now))
            VStack(alignment: .leading, spacing: 2) {
                Text(hero.label)
                    .font(OMFont.bodyStrong)
                    .lineLimit(1)
                if let line = FloatingMiniLayout.heroLine(for: service, hero: hero, now: now) {
                    // Words and a date: `omFigureStrength` below dims the ring and leaves them.
                    Text(line)
                        .font(OMFont.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 0)
        }
        .omFigureStrength(FloatingMiniLayout.numbersOpacity(for: hero, in: content))
        .accessibilityElement(children: .combine)
        .accessibilityLabel(FloatingMiniLayout.heroAccessibilityLabel(hero, mode: mode))
    }

    private func windowRow(_ bucket: UsageBucket) -> some View {
        HStack(spacing: OMSpacing.s) {
            Text(WindowRanking.shortWindowLabel(bucket.label))
                .font(OMFont.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .frame(width: Self.rowLabelWidth, alignment: .leading)
            BarSegment(
                used: bucket.clampedPercent,
                mode: mode,
                height: 4,
                showsLabel: false,
                pace: FloatingMiniLayout.pace(for: bucket, in: content, now: now)
            )
            Text(FloatingMiniLayout.rowPercentText(bucket, mode: mode))
                .font(OMFont.caption.weight(.semibold))
                .monospacedDigit()
                .opacity(FloatingMiniLayout.numbersOpacity(for: bucket, in: content))
                .frame(width: 32, alignment: .trailing)
        }
        .omFigureStrength(FloatingMiniLayout.numbersOpacity(for: bucket, in: content))
        .accessibilityElement(children: .combine)
        .accessibilityLabel(FloatingMiniLayout.rowAccessibilityLabel(bucket, mode: mode))
    }
}

#if DEBUG
private func floatingPreviewService(buckets: [UsageBucket]) -> ServiceSnapshot {
    ServiceSnapshot(
        id: "claude",
        displayName: "Claude",
        icon: "sparkles",
        plan: "Max 20x",
        accountLabel: nil,
        buckets: buckets,
        extraUsage: nil,
        weekCost: 12.4,
        state: .ok,
        stateMessage: nil,
        fetchedAt: Date()
    )
}

private var floatingPreviewBuckets: [UsageBucket] {
    [
        UsageBucket(id: "five_hour", label: "Current session", utilization: 37,
                    resetsAt: Date().addingTimeInterval(8100), kind: .session),
        UsageBucket(id: "seven_day", label: "All models", utilization: 76,
                    resetsAt: Date().addingTimeInterval(3 * 24 * 3600), kind: .weekly),
        UsageBucket(id: "seven_day_opus", label: "Opus only", utilization: 12,
                    resetsAt: Date().addingTimeInterval(3 * 24 * 3600), kind: .modelSpecific),
    ]
}

#Preview("Floating — two agents, light") {
    FloatingMiniContent(
        service: floatingPreviewService(buckets: floatingPreviewBuckets),
        mode: .used,
        agents: OMAgentsPill.Appearance.make(needsYou: 0, working: 2, total: 3),
        onClose: {}
    )
    .frame(width: 260, height: 130)
}

#Preview("Floating — two agents, dark") {
    FloatingMiniContent(
        service: floatingPreviewService(buckets: floatingPreviewBuckets),
        mode: .used,
        agents: OMAgentsPill.Appearance.make(needsYou: 0, working: 2, total: 3),
        onClose: {}
    )
    .frame(width: 260, height: 130)
    .preferredColorScheme(.dark)
}

#Preview("Floating — one needs you") {
    FloatingMiniContent(
        service: floatingPreviewService(buckets: floatingPreviewBuckets),
        mode: .used,
        agents: OMAgentsPill.Appearance.make(needsYou: 1, working: 2, total: 4),
        onClose: {}
    )
    .frame(width: 260, height: 130)
}

#Preview("Floating — no agents") {
    FloatingMiniContent(
        service: floatingPreviewService(buckets: floatingPreviewBuckets),
        mode: .used,
        agents: nil,
        onClose: {}
    )
    .frame(width: 260, height: 130)
}

#Preview("Floating — pay-as-you-go, no budget") {
    FloatingMiniContent(service: floatingPreviewService(buckets: []), mode: .used, agents: nil, onClose: {})
        .frame(width: 260, height: 130)
}
#endif
