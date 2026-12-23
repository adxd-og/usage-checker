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
    /// What every time in the entry is measured from: its own date.
    var moment: WidgetMoment { WidgetMoment(updatedAt: updatedAt, now: date) }
}

private func timelineEntries<E>(now: Date, updatedAt: Date?, turns: [Date], make: (Date) -> E) -> Timeline<E> {
    // The entries keep the ages true until the file turns old, and past it
    // (`WidgetEntryRules.entryDates`). The policy asks for a new timeline sooner, in case the
    // file has moved on without a reload reaching us (the app's reloadAllTimelines() asks for
    // one whenever it polls); entries past the policy's date stand until WidgetKit grants it.
    let entries = WidgetEntryRules.entryDates(now: now, updatedAt: updatedAt, turns: turns).map(make)
    return Timeline(entries: entries, policy: .after(now.addingTimeInterval(6 * 60)))
}

struct ProviderTimelineProvider: AppIntentTimelineProvider {
    /// The one place sample numbers belong: WidgetKit draws this redacted while the
    /// real entry loads.
    func placeholder(in context: Context) -> ProviderEntry {
        entry(for: .claude, at: WidgetSnapshot.placeholder.updatedAt, from: .placeholder)
    }

    func snapshot(for configuration: SelectProviderIntent, in context: Context) async -> ProviderEntry {
        let read = SharedWidgetStore.read()
        let snap = WidgetEntryRules.snapshot(read: read, isPreview: context.isPreview)
        let date = WidgetEntryRules.entryDate(read: read, isPreview: context.isPreview, now: Date())
        return entry(for: configuration.provider, at: date, from: snap)
    }

    func timeline(for configuration: SelectProviderIntent, in context: Context) async -> Timeline<ProviderEntry> {
        let snap = WidgetEntryRules.snapshot(read: SharedWidgetStore.read(), isPreview: false)
        let shown = snap?.service(id: configuration.provider.rawValue).map { [$0] } ?? []
        return timelineEntries(now: Date(), updatedAt: snap?.ageFrom, turns: WidgetEntryRules.turns(shown)) {
            entry(for: configuration.provider, at: $0, from: snap)
        }
    }

    private func entry(for provider: ProviderChoice, at date: Date, from snap: WidgetSnapshot?) -> ProviderEntry {
        ProviderEntry(
            date: date,
            provider: provider,
            content: WidgetEntryRules.providerContent(
                snap, providerID: provider.rawValue, providerName: provider.fallbackName
            ),
            updatedAt: snap?.ageFrom ?? date,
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
        AllProvidersEntry(date: WidgetSnapshot.placeholder.updatedAt, snapshot: .placeholder)
    }

    func getSnapshot(in context: Context, completion: @escaping (AllProvidersEntry) -> Void) {
        let read = SharedWidgetStore.read()
        let snap = WidgetEntryRules.snapshot(read: read, isPreview: context.isPreview)
        let date = WidgetEntryRules.entryDate(read: read, isPreview: context.isPreview, now: Date())
        completion(AllProvidersEntry(date: date, snapshot: snap))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<AllProvidersEntry>) -> Void) {
        let snap = WidgetEntryRules.snapshot(read: SharedWidgetStore.read(), isPreview: false)
        let shown = snap.map(WidgetEntryRules.allProvidersShown) ?? []
        completion(timelineEntries(now: Date(), updatedAt: snap?.ageFrom, turns: WidgetEntryRules.turns(shown)) {
            AllProvidersEntry(date: $0, snapshot: snap)
        })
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
            AllProvidersWidgetView(snapshot: entry.snapshot, now: entry.date)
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
            switch family {
            case .systemSmall: SmallProviderView(service: service, moment: entry.moment, mode: entry.mode)
            case .systemMedium: MediumProviderView(service: service, moment: entry.moment, mode: entry.mode)
            case .systemLarge: LargeProviderView(service: service, moment: entry.moment, mode: entry.mode)
            default: SmallProviderView(service: service, moment: entry.moment, mode: entry.mode)
            }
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
    let moment: WidgetMoment
    let mode: PercentDisplay.Mode

    var body: some View {
        VStack(spacing: WidgetLook.smallNoteGap) {
            ring
                .padding(WidgetLook.smallRingOverhang)
            if let note = WidgetEntryRules.smallNote(service, at: moment) {
                WidgetNoteFit(note: note) { text in
                    if let text { WidgetNoteText(text: text) }
                }
            }
        }
    }

    private var ring: some View {
        ZStack {
            OMRing(used: service.headlineBucket?.percent, mode: mode, size: .widget, showsLabel: false)
                .opacity(WidgetLook.figureOpacity(dimmed: isDimmed))
            VStack(spacing: WidgetLook.smallStackSpacing) {
                Text(service.name)
                    .font(.system(size: WidgetText.smallName.size, weight: .medium))
                    .widgetInk(.smallName)
                    .lineLimit(1)
                Text(headlineText)
                    .font(.system(size: headline.size, weight: .bold, design: .rounded))
                    .widgetInk(headline, dimmed: isDimmed)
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

    private var isDimmed: Bool {
        WidgetEntryRules.isDimmed(service, bucket: service.headlineBucket, at: moment)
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
    let moment: WidgetMoment
    let mode: PercentDisplay.Mode

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ServiceHeader(service: service, line: WidgetEntryRules.updatedLine([service], at: moment))
            ForEach(displayBuckets) { bucket in
                WidgetBucketRow(
                    bucket: bucket, note: WidgetEntryRules.rowNote(service, bucket: bucket, at: moment), mode: mode,
                    dimmed: WidgetEntryRules.isDimmed(service, bucket: bucket, at: moment)
                )
            }
            if displayBuckets.isEmpty, let spend = service.spendLabel {
                SpendRow(
                    label: spend, note: WidgetEntryRules.rowNote(service, bucket: nil, at: moment),
                    dimmed: WidgetEntryRules.isDimmed(service, bucket: nil, at: moment)
                )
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
    let moment: WidgetMoment
    let mode: PercentDisplay.Mode

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ServiceHeader(service: service, line: nil)
            Divider()
            ForEach(service.sessionBuckets.prefix(2)) { bucket in
                WidgetBucketRow(
                    bucket: bucket, note: WidgetEntryRules.rowNote(service, bucket: bucket, at: moment), mode: mode,
                    dimmed: WidgetEntryRules.isDimmed(service, bucket: bucket, at: moment)
                )
            }
            ForEach(service.nonSessionBuckets.prefix(5)) { bucket in
                WidgetBucketRow(
                    bucket: bucket, note: WidgetEntryRules.rowNote(service, bucket: bucket, at: moment), mode: mode,
                    dimmed: WidgetEntryRules.isDimmed(service, bucket: bucket, at: moment)
                )
            }
            if service.buckets.isEmpty, let spend = service.spendLabel {
                SpendRow(
                    label: spend, note: WidgetEntryRules.rowNote(service, bucket: nil, at: moment),
                    dimmed: WidgetEntryRules.isDimmed(service, bucket: nil, at: moment)
                )
            }
            Spacer()
            if let line = WidgetEntryRules.updatedLine([service], at: moment) {
                WidgetNoteText(text: line)
            }
        }
        .padding(16)
    }
}

// MARK: - All providers (large)

struct AllProvidersWidgetView: View {
    let snapshot: WidgetSnapshot?
    let now: Date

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
        let moment = WidgetMoment(updatedAt: snapshot.ageFrom, now: now)
        return VStack(alignment: .leading, spacing: 10) {
            ForEach(shown) { service in
                VStack(alignment: .leading, spacing: 6) {
                    ServiceHeader(service: service, line: nil)
                    ForEach(WidgetEntryRules.windowRows(of: service, limit: windows, at: moment)) { bucket in
                        WidgetBucketRow(
                            bucket: bucket, note: WidgetEntryRules.rowNote(service, bucket: bucket, at: moment),
                            mode: snapshot.mode, dimmed: WidgetEntryRules.isDimmed(service, bucket: bucket, at: moment),
                            compact: true
                        )
                    }
                    if service.buckets.isEmpty, let spend = service.spendLabel {
                        SpendRow(
                            label: spend, note: WidgetEntryRules.rowNote(service, bucket: nil, at: moment),
                            dimmed: WidgetEntryRules.isDimmed(service, bucket: nil, at: moment), compact: true
                        )
                    }
                }
                if service.id != shown.last?.id {
                    Divider()
                }
            }
            Spacer()
            if let line = WidgetEntryRules.updatedLine(shown, at: moment) {
                WidgetNoteText(text: line)
            }
        }
        .padding(16)
    }
}

// MARK: - Shared pieces

/// A note in the widget's smallest line: a reset, a date, "Updated …". Never cut, never smaller,
/// never dimmed.
struct WidgetNoteText: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.system(size: WidgetText.note.size))
            .widgetInk(.note)
            .lineLimit(1)
            .fixedSize()
    }
}

/// Draws a line with the longest form of its note that fits the width.
struct WidgetNoteFit<Line: View>: View {
    let note: WidgetNote?
    @ViewBuilder let line: (String?) -> Line

    var body: some View {
        if let note {
            ViewThatFits(in: .horizontal) {
                line(note.full)
                line(note.short)
                line(note.shortest)
            }
        } else {
            line(nil)
        }
    }
}

/// Stands in for a usage bar on pay-as-you-go accounts, which have no window to fill.
struct SpendRow: View {
    let label: String
    let note: WidgetNote?
    /// `WidgetEntryRules.isDimmed`.
    let dimmed: Bool
    var compact: Bool = false

    var body: some View {
        WidgetNoteFit(note: note) { note in
            HStack(spacing: 8) {
                Text(label)
                    .font(.system(size: (compact ? WidgetText.compactSpend : WidgetText.spend).size, weight: .medium, design: .rounded))
                    .widgetInk(compact ? .compactSpend : .spend, dimmed: dimmed)
                    .monospacedDigit()
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if let note { WidgetNoteText(text: note) }
            }
        }
    }
}

struct ServiceHeader: View {
    let service: WidgetService
    /// `WidgetEntryRules.updatedLine`; nil where the widget says it at its foot, or not at all.
    let line: String?

    var body: some View {
        HStack(spacing: 6) {
            ProviderIconView(serviceID: service.id, sfFallback: service.icon, size: 13)
                .foregroundStyle(.tint)
            Text(service.name)
                .font(.system(size: WidgetText.headerName.size, weight: .semibold))
                .widgetInk(.headerName)
                .lineLimit(1)
                .layoutPriority(1)
            // Takes what is left, empty or not, so the plan is what a long line cuts.
            Text(service.plan ?? "")
                .font(.system(size: WidgetText.headerPlan.size))
                .widgetInk(.headerPlan)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
            if let line { WidgetNoteText(text: line) }
        }
    }
}

struct WidgetBucketRow: View {
    let bucket: WidgetBucket
    /// `WidgetEntryRules.rowNote`.
    let note: WidgetNote?
    let mode: PercentDisplay.Mode
    /// `WidgetEntryRules.isDimmed`.
    let dimmed: Bool
    var compact: Bool = false

    var body: some View {
        VStack(alignment: .leading, spacing: compact ? 2 : 4) {
            WidgetNoteFit(note: note) { line($0) }
            BarSegment(used: bucket.percent, mode: mode, height: compact ? 5 : 6)
                .opacity(WidgetLook.figureOpacity(dimmed: dimmed))
        }
    }

    private func line(_ note: String?) -> some View {
        HStack(spacing: 8) {
            Text(bucket.label)
                .font(.system(size: (compact ? WidgetText.compactWindowLabel : WidgetText.windowLabel).size, weight: .medium))
                .widgetInk(compact ? .compactWindowLabel : .windowLabel)
                .lineLimit(1)
                // The ideal width is what `ViewThatFits` counts; the row then gives the name
                // everything the figure and the note leave.
                .frame(minWidth: 0, idealWidth: WidgetLook.labelFloor, maxWidth: .infinity, alignment: .leading)
            Text(PercentDisplay.percentText(bucket.percent, mode: mode))
                .font(.system(size: (compact ? WidgetText.compactWindowFigure : WidgetText.windowFigure).size, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .widgetInk(compact ? .compactWindowFigure : .windowFigure, dimmed: dimmed)
                .fixedSize()
            if let note { WidgetNoteText(text: note) }
        }
    }
}

#Preview("All providers") {
    AllProvidersWidgetView(snapshot: .placeholder, now: WidgetSnapshot.placeholder.updatedAt)
        .frame(width: 338, height: 354)
        .background(.regularMaterial)
}

#Preview("Small") {
    SmallProviderView(service: WidgetSnapshot.placeholder.services[0], moment: WidgetMoment(updatedAt: Date(), now: Date()), mode: .used)
        .frame(width: 158, height: 158)
        .background(.regularMaterial)
}

#Preview("Small — dark") {
    SmallProviderView(service: WidgetSnapshot.placeholder.services[0], moment: WidgetMoment(updatedAt: Date(), now: Date()), mode: .used)
        .frame(width: 158, height: 158)
        .background(.regularMaterial)
        .preferredColorScheme(.dark)
}

#Preview("Medium") {
    MediumProviderView(service: WidgetSnapshot.placeholder.services[0], moment: WidgetMoment(updatedAt: Date(), now: Date()), mode: .used)
        .frame(width: 338, height: 158)
        .background(.regularMaterial)
}

#Preview("Medium — dark") {
    MediumProviderView(service: WidgetSnapshot.placeholder.services[0], moment: WidgetMoment(updatedAt: Date(), now: Date()), mode: .used)
        .frame(width: 338, height: 158)
        .background(.regularMaterial)
        .preferredColorScheme(.dark)
}
