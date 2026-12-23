import AppIntents
import SwiftUI
import WidgetKit

// MARK: - Provider selection intent

enum ProviderChoice: String, AppEnum {
    case claude
    case codex
    case antigravity
    case grok
    case mistral

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Provider"
    static let caseDisplayRepresentations: [ProviderChoice: DisplayRepresentation] = [
        .claude: "Claude",
        .codex: "Codex (OpenAI)",
        .antigravity: "Antigravity",
        .grok: "Grok",
        .mistral: "Mistral",
    ]

    var fallbackName: String {
        switch self {
        case .claude: return "Claude"
        case .codex: return "Codex"
        case .antigravity: return "Antigravity"
        case .grok: return "Grok"
        case .mistral: return "Mistral"
        }
    }

    var fallbackIcon: String {
        switch self {
        case .claude: return "sparkles"
        case .codex: return "chevron.left.forwardslash.chevron.right"
        case .antigravity: return "circle.grid.cross"
        case .grok: return "x.circle"
        case .mistral: return "cat"
        }
    }
}

struct SelectProviderIntent: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "Provider"
    static let description = IntentDescription("Choose which provider this widget tracks.")

    @Parameter(title: "Provider", default: .claude)
    var provider: ProviderChoice
}

// MARK: - Timelines

struct ProviderEntry: TimelineEntry {
    let date: Date
    let provider: ProviderChoice
    /// The provider's numbers, or the line to show instead (`WidgetEntryRules`).
    let content: WidgetEntryRules.ProviderContent
    let updatedAt: Date
    /// Which way this entry's numbers count. The extension cannot read the app's
    /// preferences, so the mode arrives with the snapshot it read off disk.
    let mode: PercentDisplay.Mode
}

private func timelineEntries<E>(now: Date, make: (Date) -> E) -> Timeline<E> {
    // Emit a few entries spaced 1 minute apart so "Updated Xm ago" text refreshes
    // even if the main app hasn't fetched new data yet; then ask for a new timeline
    // (the app's reloadAllTimelines() also triggers one whenever it polls).
    let entries = (0..<6).map { make(now.addingTimeInterval(Double($0) * 60)) }
    return Timeline(entries: entries, policy: .after(now.addingTimeInterval(6 * 60)))
}

struct ProviderTimelineProvider: AppIntentTimelineProvider {
    /// The one place sample numbers belong: WidgetKit draws this redacted while the
    /// real entry loads.
    func placeholder(in context: Context) -> ProviderEntry {
        entry(for: .claude, at: Date(), from: .placeholder)
    }

    func snapshot(for configuration: SelectProviderIntent, in context: Context) async -> ProviderEntry {
        let snap = WidgetEntryRules.snapshot(read: SharedWidgetStore.read(), isPreview: context.isPreview)
        return entry(for: configuration.provider, at: Date(), from: snap)
    }

    func timeline(for configuration: SelectProviderIntent, in context: Context) async -> Timeline<ProviderEntry> {
        let snap = WidgetEntryRules.snapshot(read: SharedWidgetStore.read(), isPreview: false)
        return timelineEntries(now: Date()) { entry(for: configuration.provider, at: $0, from: snap) }
    }

    private func entry(for provider: ProviderChoice, at date: Date, from snap: WidgetSnapshot?) -> ProviderEntry {
        ProviderEntry(
            date: date,
            provider: provider,
            content: WidgetEntryRules.providerContent(
                snap, providerID: provider.rawValue, providerName: provider.fallbackName
            ),
            updatedAt: snap?.updatedAt ?? date,
            mode: snap?.mode ?? .used
        )
    }
}

struct AllProvidersEntry: TimelineEntry {
    let date: Date
    /// nil when there is no file to read; the view says "Open Brioche".
    let snapshot: WidgetSnapshot?
}

struct AllProvidersTimelineProvider: TimelineProvider {
    func placeholder(in context: Context) -> AllProvidersEntry {
        AllProvidersEntry(date: Date(), snapshot: .placeholder)
    }

    func getSnapshot(in context: Context, completion: @escaping (AllProvidersEntry) -> Void) {
        let snap = WidgetEntryRules.snapshot(read: SharedWidgetStore.read(), isPreview: context.isPreview)
        completion(AllProvidersEntry(date: Date(), snapshot: snap))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<AllProvidersEntry>) -> Void) {
        let snap = WidgetEntryRules.snapshot(read: SharedWidgetStore.read(), isPreview: false)
        completion(timelineEntries(now: Date()) { AllProvidersEntry(date: $0, snapshot: snap) })
    }
}

// MARK: - Widget definitions

@main
struct UsageTrackerWidgetBundle: WidgetBundle {
    var body: some Widget {
        ProviderWidget()
        AllProvidersWidget()
    }
}

/// Per-provider widget (the original kind, so existing placements keep working —
/// they default to Claude, which is exactly what they showed before).
struct ProviderWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(
            kind: SharedWidgetStore.providerWidgetKind,
            intent: SelectProviderIntent.self,
            provider: ProviderTimelineProvider()
        ) { entry in
            ProviderWidgetEntryView(entry: entry)
                .containerBackground(.regularMaterial, for: .widget)
        }
        .configurationDisplayName("Provider usage")
        .description("Limits for one provider — right-click the widget to pick which.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

/// Overview widget: every connected provider at a glance.
struct AllProvidersWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(
            kind: SharedWidgetStore.allProvidersWidgetKind,
            provider: AllProvidersTimelineProvider()
        ) { entry in
            AllProvidersWidgetView(snapshot: entry.snapshot)
                .containerBackground(.regularMaterial, for: .widget)
        }
        .configurationDisplayName("All providers")
        .description("Every connected provider's limits at a glance.")
        .supportedFamilies([.systemLarge])
    }
}

// MARK: - Per-provider entry view

struct ProviderWidgetEntryView: View {
    @Environment(\.widgetFamily) private var family
    let entry: ProviderEntry

    var body: some View {
        switch entry.content {
        case .service(let service):
            Group {
                switch family {
                case .systemSmall: SmallProviderView(service: service, mode: entry.mode)
                case .systemMedium: MediumProviderView(service: service, updatedAt: entry.updatedAt, mode: entry.mode)
                case .systemLarge: LargeProviderView(service: service, updatedAt: entry.updatedAt, mode: entry.mode)
                default: SmallProviderView(service: service, mode: entry.mode)
                }
            }
            // Last known, not current — same 55% the app uses.
            .opacity(service.isRetained ? 0.55 : 1)
        case .message(let message):
            NoDataView(provider: entry.provider, message: message)
        }
    }
}

/// Shown instead of numbers: the provider is not in the file (signed out, switched
/// off, forgotten), or there is no file yet. The line comes from `WidgetEntryRules`.
struct NoDataView: View {
    let provider: ProviderChoice
    let message: String

    var body: some View {
        VStack(spacing: 6) {
            ProviderIconView(serviceID: provider.rawValue, sfFallback: provider.fallbackIcon, size: 24)
                .foregroundStyle(.secondary)
            Text(provider.fallbackName)
                .font(.system(size: WidgetText.messageName.size, weight: .semibold))
                .widgetInk(.messageName)
            Text(message)
                .font(.system(size: WidgetText.messageBody.size))
                .widgetInk(.messageBody)
        }
    }
}

// MARK: - Small (158×158)

struct SmallProviderView: View {
    let service: WidgetService
    let mode: PercentDisplay.Mode

    var body: some View {
        ZStack {
            OMRing(used: service.headlineBucket?.percent, mode: mode, size: .widget, showsLabel: false)
            VStack(spacing: WidgetLook.smallStackSpacing) {
                Text(service.name)
                    .font(.system(size: WidgetText.smallName.size, weight: .medium))
                    .widgetInk(.smallName)
                    .lineLimit(1)
                Text(headlineText)
                    .font(.system(size: headline.size, weight: .bold, design: .rounded))
                    .widgetInk(headline)
                    .monospacedDigit()
                    .minimumScaleFactor(WidgetText.headlineScale)
                    .lineLimit(1)
                if let label = service.headlineBucket?.label {
                    Text(label)
                        .font(.system(size: WidgetText.smallWindow.size, weight: .medium))
                        .widgetInk(.smallWindow)
                        .lineLimit(1)
                        .frame(maxWidth: WidgetLook.smallWindowWidth)
                }
            }
            .padding(.horizontal, 22)
        }
    }

    private var headline: WidgetText { service.headlineBucket == nil ? .smallSpend : .smallPercent }

    /// Percent when there's a window; the dollar figure when there isn't.
    private var headlineText: String {
        if let bucket = service.headlineBucket { return PercentDisplay.percentText(bucket.percent, mode: mode) }
        return service.spendLabel.map { $0.replacingOccurrences(of: " last 7 days", with: "") } ?? "—"
    }
}

// MARK: - Medium (338×158)

struct MediumProviderView: View {
    let service: WidgetService
    let updatedAt: Date
    let mode: PercentDisplay.Mode

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ServiceHeader(service: service, updatedAt: updatedAt)
            ForEach(displayBuckets) { bucket in
                WidgetBucketRow(bucket: bucket, mode: mode)
            }
            if displayBuckets.isEmpty, let spend = service.spendLabel {
                SpendRow(label: spend)
            }
        }
        .padding(14)
    }

    /// Two rows fit: the session window plus the busiest other window.
    private var displayBuckets: [WidgetBucket] {
        var rows: [WidgetBucket] = []
        if let session = service.sessionBuckets.first { rows.append(session) }
        rows.append(contentsOf: service.nonSessionBuckets
            .sorted { $0.percent > $1.percent }
            .prefix(2 - rows.count))
        return rows
    }
}

// MARK: - Large per-provider (338×354)

struct LargeProviderView: View {
    let service: WidgetService
    let updatedAt: Date
    let mode: PercentDisplay.Mode

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ServiceHeader(service: service, updatedAt: nil)
            Divider()
            ForEach(service.sessionBuckets.prefix(2)) { bucket in
                WidgetBucketRow(bucket: bucket, mode: mode)
            }
            ForEach(service.nonSessionBuckets.prefix(5)) { bucket in
                WidgetBucketRow(bucket: bucket, mode: mode)
            }
            if service.buckets.isEmpty, let spend = service.spendLabel {
                SpendRow(label: spend)
            }
            Spacer()
            Text("Updated \(WidgetTime.ago(updatedAt))")
                .font(.system(size: WidgetText.note.size))
                .widgetInk(.note)
        }
        .padding(16)
    }
}

// MARK: - All providers (large)

struct AllProvidersWidgetView: View {
    let snapshot: WidgetSnapshot?

    var body: some View {
        switch WidgetEntryRules.allProvidersContent(snapshot) {
        case .snapshot(let snapshot):
            rows(snapshot)
        case .message(let message):
            VStack(spacing: 6) {
                Image(systemName: "chart.bar")
                    .font(.system(size: 22))
                    .foregroundStyle(.secondary)
                Text(message)
                    .font(.system(size: WidgetText.messageAlone.size, weight: .semibold))
                    .widgetInk(.messageAlone)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func rows(_ snapshot: WidgetSnapshot) -> some View {
        let shown = WidgetEntryRules.allProvidersShown(snapshot)
        let windows = WidgetEntryRules.windowRowsPerProvider(shown: shown.count)
        return VStack(alignment: .leading, spacing: 10) {
            ForEach(shown) { service in
                VStack(alignment: .leading, spacing: 6) {
                    ServiceHeader(service: service, updatedAt: nil)
                    ForEach(WidgetEntryRules.windowRows(of: service, limit: windows)) { bucket in
                        WidgetBucketRow(bucket: bucket, mode: snapshot.mode, compact: true)
                    }
                    if service.buckets.isEmpty, let spend = service.spendLabel {
                        SpendRow(label: spend, compact: true)
                    }
                }
                .opacity(service.isRetained ? 0.55 : 1)
                if service.id != shown.last?.id {
                    Divider()
                }
            }
            Spacer()
            Text("Updated \(WidgetTime.ago(snapshot.updatedAt))")
                .font(.system(size: WidgetText.note.size))
                .widgetInk(.note)
        }
        .padding(16)
    }
}

// MARK: - Shared pieces

/// Stands in for a usage bar on pay-as-you-go accounts, which have no window to fill.
struct SpendRow: View {
    let label: String
    var compact: Bool = false

    var body: some View {
        Text(label)
            .font(.system(size: (compact ? WidgetText.compactSpend : WidgetText.spend).size, weight: .medium, design: .rounded))
            .widgetInk(compact ? .compactSpend : .spend)
            .monospacedDigit()
            .lineLimit(1)
    }
}

struct ServiceHeader: View {
    let service: WidgetService
    let updatedAt: Date?

    var body: some View {
        HStack(spacing: 6) {
            ProviderIconView(serviceID: service.id, sfFallback: service.icon, size: 13)
                .foregroundStyle(.tint)
            Text(service.name)
                .font(.system(size: WidgetText.headerName.size, weight: .semibold))
                .widgetInk(.headerName)
            if let plan = service.plan {
                Text(plan)
                    .font(.system(size: WidgetText.headerPlan.size))
                    .widgetInk(.headerPlan)
                    .lineLimit(1)
            }
            Spacer()
            if let updatedAt {
                Text("Updated \(WidgetTime.ago(updatedAt))")
                    .font(.system(size: WidgetText.note.size))
                    .widgetInk(.note)
            }
        }
    }
}

struct WidgetBucketRow: View {
    let bucket: WidgetBucket
    let mode: PercentDisplay.Mode
    var compact: Bool = false

    var body: some View {
        VStack(alignment: .leading, spacing: compact ? 2 : 4) {
            HStack {
                Text(bucket.label)
                    .font(.system(size: (compact ? WidgetText.compactWindowLabel : WidgetText.windowLabel).size, weight: .medium))
                    .widgetInk(compact ? .compactWindowLabel : .windowLabel)
                    .lineLimit(1)
                Spacer()
                Text(PercentDisplay.percentText(bucket.percent, mode: mode))
                    .font(.system(size: (compact ? WidgetText.compactWindowFigure : WidgetText.windowFigure).size, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .widgetInk(compact ? .compactWindowFigure : .windowFigure)
                if let resets = bucket.resetsAt {
                    Text(WidgetTime.until(resets))
                        .font(.system(size: WidgetText.note.size))
                        .widgetInk(.note)
                }
            }
            BarSegment(used: bucket.percent, mode: mode, height: compact ? 5 : 6)
        }
    }
}

// MARK: - Helpers

enum WidgetTime {
    static func ago(_ date: Date) -> String {
        let delta = max(0, Date().timeIntervalSince(date))
        if delta < 5 { return "just now" }
        if delta < 60 { return "\(Int(delta)) sec ago" }
        if delta < 3600 {
            let m = Int(delta / 60)
            return "\(m) min ago"
        }
        if delta < 24 * 3600 {
            let h = Int(delta / 3600)
            return "\(h)h ago"
        }
        let d = Int(delta / (24 * 3600))
        return "\(d)d ago"
    }

    static func until(_ date: Date) -> String {
        let delta = date.timeIntervalSinceNow
        if delta <= 0 { return "now" }
        if delta < 3600 { return "in \(Int(delta / 60))m" }
        if delta < 24 * 3600 {
            let h = Int(delta / 3600)
            return "in \(h)h"
        }
        let d = Int(delta / (24 * 3600))
        return "in \(d)d"
    }
}

#Preview("All providers") {
    AllProvidersWidgetView(snapshot: .placeholder)
        .frame(width: 338, height: 354)
        .background(.regularMaterial)
}

#Preview("Small") {
    SmallProviderView(service: WidgetSnapshot.placeholder.services[0], mode: .used)
        .frame(width: 158, height: 158)
        .background(.regularMaterial)
}

#Preview("Small — dark") {
    SmallProviderView(service: WidgetSnapshot.placeholder.services[0], mode: .used)
        .frame(width: 158, height: 158)
        .background(.regularMaterial)
        .preferredColorScheme(.dark)
}

#Preview("Medium") {
    MediumProviderView(service: WidgetSnapshot.placeholder.services[0], updatedAt: Date(), mode: .used)
        .frame(width: 338, height: 158)
        .background(.regularMaterial)
}

#Preview("Medium — dark") {
    MediumProviderView(service: WidgetSnapshot.placeholder.services[0], updatedAt: Date(), mode: .used)
        .frame(width: 338, height: 158)
        .background(.regularMaterial)
        .preferredColorScheme(.dark)
}
