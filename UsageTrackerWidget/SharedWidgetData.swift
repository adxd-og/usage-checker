import Foundation

/// One usage window of a service, as shown by the widget.
struct WidgetBucket: Codable, Equatable, Sendable, Identifiable {
    let id: String
    let label: String
    let percent: Double
    /// nil when the provider reports no reset time (or it's unknown).
    var resetsAt: Date? = nil
    /// "session" / "weekly" / "modelSpecific" / "other" — mirrors BucketKind.rawValue.
    var kind: String? = nil
    /// When this window's own number was read, where Claude Code's status line fed it
    /// (`UsageBucket.asOf`). nil for the provider's own fetch, which the provider's date or the
    /// file's dates, and in a file 4.4.0 or older wrote. An optional, so the synthesized decoder
    /// takes an absent key for nil; an older widget ignores the key.
    var asOf: Date? = nil

    var isSession: Bool { kind == "session" }
    /// Promo pools stay visible in rows but never drive the widget's headline ring.
    var isPromo: Bool { id.lowercased().contains("promo") || label.lowercased().contains("promo") }
}

/// One provider ("Claude", "Codex", …) with its usage windows.
struct WidgetService: Codable, Equatable, Sendable, Identifiable {
    let id: String
    let name: String
    let icon: String
    let plan: String?
    let buckets: [WidgetBucket]
    /// Pay-as-you-go accounts get no rate-limit windows at all — their whole story is
    /// a dollar figure. Optional (and defaulted) so a file written by an older build
    /// still decodes. nil for subscription accounts.
    var spendLabel: String? = nil
    /// The provider stopped reporting and these are its last known numbers, so the
    /// widget dims its figures, rings and bars (a window Claude Code fed within the hour
    /// stays live). A property default is not a
    /// *decoding* default for a non-optional field — the synthesized `init(from:)`
    /// would throw `keyNotFound` on a file an older build wrote — so the decoder
    /// below is what actually makes an old snapshot readable.
    var isRetained: Bool = false
    /// When a retained provider's numbers were true (`ServiceSnapshot.retainedAt`). nil for a
    /// live provider and in a file 4.4.0 or older wrote; decoded below as absent for the reason
    /// `isRetained` is, and an older widget ignores the key.
    var retainedAt: Date? = nil
    /// Why they stopped, in the app's own word (`RetainedCopy.chipText`: "Not running"). The word
    /// and not the state's raw value, so a state or a wording the app gains needs nothing here.
    /// nil where `retainedAt` is.
    var stateWord: String? = nil

    /// Spelled out rather than synthesized: the custom decoder below needs them, and
    /// pinning the names here means a renamed property can't silently orphan a key
    /// that is already on disk.
    enum CodingKeys: String, CodingKey {
        case id, name, icon, plan, buckets, spendLabel, isRetained, retainedAt, stateWord
    }

    /// A provider with neither windows nor spend has nothing to draw.
    var hasContent: Bool { !buckets.isEmpty || spendLabel != nil }

    /// The window the small widget's ring shows: the session window when the
    /// provider has one, otherwise whichever non-promo window is closest to its
    /// limit (promo pools only lead when they're all there is).
    /// Model-scoped windows don't lead the ring either.
    var headlineBucket: WidgetBucket? {
        if let session = buckets.first(where: { $0.isSession && !$0.isPromo }) { return session }
        let core = buckets.filter { !$0.isPromo && $0.kind != "modelSpecific" }
        let real = core.isEmpty ? buckets.filter { !$0.isPromo } : core
        return (real.isEmpty ? buckets : real).max(by: { $0.percent < $1.percent })
    }

    var sessionBuckets: [WidgetBucket] { buckets.filter(\.isSession) }
    var nonSessionBuckets: [WidgetBucket] { buckets.filter { !$0.isSession } }
}

/// Reading a file an older build wrote. The widget extension and the app ship
/// together, but the shared file outlives both across an update: the extension can
/// be asked for a timeline before the new app has ever published, and the snapshot
/// it finds is whatever the previous version left there. Anything added to
/// `WidgetService` therefore has to decode as absent, not as a failure — one
/// `keyNotFound` empties every widget on the user's desktop.
///
/// The extension is deliberately in place of the property default: `var isRetained:
/// Bool = false` only supplies a value to the *memberwise* initializer, and the
/// synthesized `init(from:)` still calls `decode(Bool.self, forKey: .isRetained)`.
/// Declaring this in an extension rather than in the struct body keeps the
/// memberwise initializer that `WidgetBridge` builds services with.
extension WidgetService {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try c.decode(String.self, forKey: .id)
        self.name = try c.decode(String.self, forKey: .name)
        self.icon = try c.decode(String.self, forKey: .icon)
        self.plan = try c.decodeIfPresent(String.self, forKey: .plan)
        self.buckets = try c.decodeIfPresent([WidgetBucket].self, forKey: .buckets) ?? []
        self.spendLabel = try c.decodeIfPresent(String.self, forKey: .spendLabel)
        self.isRetained = try c.decodeIfPresent(Bool.self, forKey: .isRetained) ?? false
        self.retainedAt = try c.decodeIfPresent(Date.self, forKey: .retainedAt)
        self.stateWord = try c.decodeIfPresent(String.self, forKey: .stateWord)
    }
}

/// Shared between the main app (writer) and the widget extension (reader).
/// Stored in the App Group container so both processes can access it.
struct WidgetSnapshot: Codable, Equatable, Sendable {
    let services: [WidgetService]
    let updatedAt: Date
    /// The user's "show remaining instead of used" switch. The extension is a
    /// separate process and cannot read the app's preferences, so the mode rides in
    /// the file next to the numbers — which stay "used" either way. Defaulted, and
    /// decoded through the extension below for the same reason
    /// `WidgetService.isRetained` is: a property default is not a *decoding*
    /// default, and one `keyNotFound` empties every widget on the desktop.
    var showsRemaining: Bool = false
    /// How many providers the app polls: every switch that is on, plus the Admin API
    /// organisation while its key is set (spec 2026-10-25 § Package 1). 0 tells "every
    /// provider is off" from "every provider that is on is signed out", which an empty
    /// `services` cannot. nil in a file an older build wrote and before the app's first
    /// poll has started. Optional and decoded through the extension below for the reason
    /// `showsRemaining` is; an older extension ignores the key.
    var enabledProviders: Int? = nil
    /// Which providers the app polls, sorted — the set `enabledProviders` counts. Lets a
    /// provider widget tell "switched off" from "not reporting". nil in a file an older
    /// build wrote and before the first poll; decoded through the extension below for the
    /// reason `showsRemaining` is.
    var enabledProviderIDs: [String]? = nil
    /// When the app wrote the file. Not `updatedAt`, which is the poll's date while any provider
    /// answers and the newest kept reading when none does (`AppState.mergingPoll`). nil in a file
    /// 4.4.0 or older wrote; decoded through the extension below for the reason `showsRemaining`
    /// is, and an older extension ignores the key.
    var writtenAt: Date? = nil

    /// Spelled out because the decoder below needs them.
    enum CodingKeys: String, CodingKey {
        case services, updatedAt, showsRemaining, enabledProviders, enabledProviderIDs, writtenAt
    }

    /// What the file's age counts from: the write, or its numbers' date where it does not say.
    var ageFrom: Date { writtenAt ?? updatedAt }

    /// What every ring and number in the extension reads.
    var mode: PercentDisplay.Mode { showsRemaining ? .remaining : .used }

    /// The app polls nothing: every provider is off (spec 2026-10-25 § Package 1). A file
    /// that does not say is not.
    var isNothingOn: Bool { enabledProviders == 0 }

    /// The app polls other providers but not this one. A file that does not say is not.
    func isSwitchedOff(_ providerID: String) -> Bool {
        enabledProviderIDs.map { !$0.contains(providerID) } ?? false
    }

    func service(id: String) -> WidgetService? {
        services.first(where: { $0.id == id })
    }

    static let placeholder = WidgetSnapshot(
        services: [
            WidgetService(
                id: "claude", name: "Claude", icon: "sparkles", plan: "Max 5x",
                buckets: [
                    WidgetBucket(id: "five_hour", label: "5h session", percent: 42,
                                 resetsAt: Date().addingTimeInterval(2 * 3600 + 17 * 60), kind: "session"),
                    WidgetBucket(id: "seven_day", label: "All models", percent: 18,
                                 resetsAt: Date().addingTimeInterval(2 * 24 * 3600), kind: "weekly"),
                    WidgetBucket(id: "seven_day_fable", label: "Fable only", percent: 24, kind: "modelSpecific"),
                ]
            ),
            WidgetService(
                id: "antigravity", name: "Antigravity", icon: "circle.grid.cross", plan: "Pro",
                buckets: [
                    WidgetBucket(id: "antigravity_gemini", label: "Gemini models", percent: 31,
                                 resetsAt: Date().addingTimeInterval(5 * 3600), kind: "weekly"),
                    WidgetBucket(id: "antigravity_claude_gpt", label: "Claude & GPT models", percent: 12, kind: "weekly"),
                ]
            ),
        ],
        updatedAt: Date()
    )
}

/// Reading a snapshot an older build wrote — see the note on `WidgetService`'s own
/// decoder above; this is the envelope's half of the same rule. In an extension, so
/// the memberwise initializer `WidgetBridge` builds snapshots with survives.
extension WidgetSnapshot {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.services = try c.decodeIfPresent([WidgetService].self, forKey: .services) ?? []
        self.updatedAt = try c.decode(Date.self, forKey: .updatedAt)
        self.showsRemaining = try c.decodeIfPresent(Bool.self, forKey: .showsRemaining) ?? false
        self.enabledProviders = try c.decodeIfPresent(Int.self, forKey: .enabledProviders)
        self.enabledProviderIDs = try c.decodeIfPresent([String].self, forKey: .enabledProviderIDs)
        self.writtenAt = try c.decodeIfPresent(Date.self, forKey: .writtenAt)
    }
}

enum SharedWidgetStore {
    static let appGroupID = "group.com.usagetracker.app"
    static let providerWidgetKind = "UsageTrackerWidget"
    static let allProvidersWidgetKind = "UsageTrackerAllProvidersWidget"
    /// v2: the multi-service shape. A file written by a pre-1.3 build has a
    /// different name, so stale single-service JSON can't half-decode.
    private static let fileName = "widget-snapshot-v2.json"

    private static var fileURL: URL? {
        guard let container = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroupID) else {
            return nil
        }
        return container.appendingPathComponent(fileName)
    }

    /// True once the file holds the snapshot; false when the container has no URL or
    /// the write failed, in which case the caller must not count it as delivered.
    @discardableResult
    static func write(_ snapshot: WidgetSnapshot) -> Bool {
        guard let url = fileURL else { return false }
        do {
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            let data = try encoder.encode(snapshot)
            try data.write(to: url, options: [.atomic])
            return true
        } catch {
            // Silent — the widget keeps showing the last good snapshot.
            return false
        }
    }

    static func read() -> WidgetSnapshot? {
        guard let url = fileURL, let data = try? Data(contentsOf: url) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(WidgetSnapshot.self, from: data)
    }
}

/// What a widget entry draws, decided here rather than in the extension's views: the
/// extension is its own module, and the app's test bundle can only reach code this
/// file shares with the app.
enum WidgetEntryRules {
    /// No file to read: the app has never published, or wrote one this build cannot
    /// decode (`SharedWidgetStore.read()` answers nil for both).
    static let openAppMessage = "Open Brioche"
    /// The chosen provider is not in the file: signed out, not reported yet, forgotten, or
    /// switched off in a file an older build wrote (no `enabledProviderIDs`).
    static let noDataMessage = "No data"
    /// A file that names no provider at all while some are on — the app published
    /// "nothing to show". With every provider off the line is `NothingOnCopy.widget`.
    static let nothingReportingMessage = "No provider is reporting"

    /// The snapshot an entry is built from. `.placeholder` is invented — Claude at 42%
    /// on a Mac that has never run Brioche — so it stands in only where WidgetKit asks
    /// for a preview (the widget gallery). A widget on the desktop with nothing to read
    /// says so instead.
    static func snapshot(read: WidgetSnapshot?, isPreview: Bool) -> WidgetSnapshot? {
        read ?? (isPreview ? .placeholder : nil)
    }

    /// The date of a single entry, for WidgetKit's snapshots. The sample's own when the sample
    /// stands in: it is dated once per process, so against the clock it would turn old while
    /// the gallery is open.
    static func entryDate(read: WidgetSnapshot?, isPreview: Bool, now: Date) -> Date {
        read == nil && isPreview ? WidgetSnapshot.placeholder.updatedAt : now
    }

    /// How far apart a fresh file's entries stand: the longest an age on screen can be behind.
    static let entryStep: TimeInterval = 5 * 60

    /// The most moments of the file's own that a timeline takes, the nearest first: with the
    /// fourteen entries of a fresh file, twenty-four in all.
    static let turnLimit = 10

    /// When rows of these providers change by what the file says: a window's reset ("in 5m"
    /// becomes "reset 13:00"), and the hour after a reading Claude Code fed for a provider that
    /// has stopped reporting, when that row turns last known.
    static func turns(_ services: [WidgetService]) -> [Date] {
        services.flatMap { service in
            service.buckets.flatMap { bucket -> [Date] in
                let fedUntil = service.isRetained ? bucket.asOf?.addingTimeInterval(WidgetMoment.oldAfter) : nil
                return [bucket.resetsAt, fedUntil].compactMap { $0 }
            }
        }
    }

    /// The dates at which a placed widget's picture changes with nobody to reload it: now, every
    /// five minutes of the file's age ("Updated 25 min ago", "in 2h"), the hour at which it turns
    /// old, and the next midnight, when "Last known 14:05" gains its day. Carried by the timeline
    /// because WidgetKit reloads on a budget, every 15 to 60 minutes. The marks are the file's,
    /// not the reload's, so the ages printed are round whenever the reload came. No file, nothing
    /// to move: one entry.
    /// `turns` are the file's own moments; those between now and the last entry join the marks.
    static func entryDates(
        now: Date, updatedAt: Date?, turns: [Date] = [], calendar: Calendar = .current
    ) -> [Date] {
        guard let updatedAt else { return [now] }
        var dates = [now]
        let turnsOld = updatedAt.addingTimeInterval(WidgetMoment.oldAfter)
        if turnsOld > now {
            dates += stride(from: entryStep, to: WidgetMoment.oldAfter, by: entryStep)
                .map { updatedAt.addingTimeInterval($0) }
                .filter { $0 > now }
            dates.append(turnsOld)
        }
        // Last, unless it falls inside the hour: a retained row's date changes at it either way.
        if let midnight = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now)),
           !dates.contains(midnight) {
            dates.append(midnight)
            dates.sort()
        }
        guard let last = dates.last else { return dates }
        let own = Set(turns).filter { $0 > now && $0 < last && !dates.contains($0) }.sorted()
        return (dates + own.prefix(turnLimit)).sorted()
    }

    /// One provider's widget: its numbers, or the line that says why there are none.
    enum ProviderContent: Equatable {
        case service(WidgetService)
        case message(String)
    }

    static func providerContent(_ snapshot: WidgetSnapshot?, providerID: String, providerName: String) -> ProviderContent {
        guard let snapshot else { return .message(openAppMessage) }
        // Before the provider lookup: with every provider off, "No data" would read as this
        // one provider's trouble.
        if snapshot.isNothingOn { return .message(NothingOnCopy.widget) }
        if snapshot.isSwitchedOff(providerID) { return .message(NothingOnCopy.providerOff(providerName)) }
        guard let service = snapshot.service(id: providerID) else { return .message(noDataMessage) }
        return .service(service)
    }

    /// The All providers widget: the rows, or the line that says why there are none.
    enum AllProvidersContent: Equatable {
        case snapshot(WidgetSnapshot)
        case message(String)
    }

    static func allProvidersContent(_ snapshot: WidgetSnapshot?) -> AllProvidersContent {
        guard let snapshot else { return .message(openAppMessage) }
        if snapshot.isNothingOn { return .message(NothingOnCopy.widget) }
        return snapshot.services.isEmpty ? .message(nothingReportingMessage) : .snapshot(snapshot)
    }

    /// How many providers the All providers widget lists: the four of 4.x and Mistral (plan
    /// R14 of spec 2026-11-10 Mistral provider).
    static let allProvidersLimit = 5

    /// The Admin API organisation's service, the one that waits when more than
    /// `allProvidersLimit` are listed. The widget cannot see the app's provider types; a test
    /// pins this to `AnthropicAdminProvider`'s `serviceID`.
    static let adminOrganisationServiceID = "anthropic-admin"

    /// The providers the All providers widget lists, in the app's order. With more than
    /// `allProvidersLimit`, the Admin API organisation is left out first and only then the list
    /// is cut to the limit, so the organisation beside all five leaves Mistral listed. At the
    /// limit or below, every provider is listed, the organisation included.
    static func allProvidersShown(_ snapshot: WidgetSnapshot) -> [WidgetService] {
        var services = snapshot.services
        if services.count > allProvidersLimit {
            services.removeAll { $0.id == adminOrganisationServiceID }
        }
        return Array(services.prefix(allProvidersLimit))
    }

    /// Window rows per provider there: two while four or fewer are listed, one at five, so five
    /// fit the large widget's height.
    static func windowRowsPerProvider(shown: Int) -> Int {
        shown > 4 ? 1 : 2
    }

    /// A provider's rows there: its session window first when it has one, then its fullest other
    /// windows, `limit` in all. The worst windows tell the story; details live in the app.
    /// A single row is the window nearest its limit, whichever kind it is (owner, 2026-11-19):
    /// a session at 10 % must not hide a week at 92 %. The session keeps the row on a tie.
    /// A promotional pool takes the single row only when the provider has nothing else.
    static func windowRows(of service: WidgetService, limit: Int) -> [WidgetBucket] {
        let session = service.sessionBuckets.first
        let others = service.nonSessionBuckets.sorted { $0.percent > $1.percent }
        if limit == 1 {
            // A promotional pool running dry costs nothing, so it never takes the one row from
            // a window that counts, whatever its kind: a promotional window of kind "session"
            // is a promotional pool too (`headlineBucket` keeps both out of the ring the same
            // way). With nothing but promotional pools, the session's leads, then the fullest.
            let counted = others.filter { !$0.isPromo }
            guard let countedSession = service.sessionBuckets.first(where: { !$0.isPromo }) else {
                if let fullest = counted.first { return [fullest] }
                return Array(((session.map { [$0] } ?? []) + others).prefix(1))
            }
            if let fullest = counted.first, fullest.percent > countedSession.percent { return [fullest] }
            return [countedSession]
        }
        var rows: [WidgetBucket] = []
        if let session { rows.append(session) }
        rows.append(contentsOf: others.prefix(max(0, limit - rows.count)))
        return Array(rows.prefix(limit))
    }

    /// The same rows at an entry's date. A single row prefers the windows whose reset is still
    /// ahead: the percent of one that has started over is from before, and it would hide a live
    /// week behind a session that has ended. With every counted window past its reset the rule
    /// above decides alone. Two rows keep both, the passed one reworded (`rowNote`).
    static func windowRows(of service: WidgetService, limit: Int, at moment: WidgetMoment) -> [WidgetBucket] {
        let ahead = service.buckets.filter { !$0.isPromo && !hasReset($0, at: moment) }
        guard limit == 1, !ahead.isEmpty else { return windowRows(of: service, limit: limit) }
        let running = WidgetService(
            id: service.id, name: service.name, icon: service.icon, plan: service.plan, buckets: ahead
        )
        return windowRows(of: running, limit: 1)
    }

    /// Whether a row's number is last known. A window that carries its own date (Claude Code's
    /// status line fed it) is as old as that reading, whatever became of the provider's own fetch:
    /// live for an hour. Any other row of a retained provider is last known. The popover's header
    /// (`PopoverCopy.metaLine`) and the MCP answer (`MCPSummary.advice`) date such a window so too.
    /// `bucket` is nil for a spend row.
    static func isLastKnown(_ service: WidgetService, bucket: WidgetBucket?, at moment: WidgetMoment) -> Bool {
        guard service.isRetained else { return false }
        guard let readAt = bucket?.asOf else { return true }
        return !moment.isRecent(readAt)
    }

    /// The window has started over since its number was read, at the entry's date. False for a
    /// window without a reset and for a spend row.
    static func hasReset(_ bucket: WidgetBucket?, at moment: WidgetMoment) -> Bool {
        guard let resetsAt = bucket?.resetsAt else { return false }
        return resetsAt <= moment.now
    }

    /// Whether a row's figure and bar, or the small widget's ring, are dimmed: its number is last
    /// known, its window has reset since, or the whole file is old.
    static func isDimmed(_ service: WidgetService, bucket: WidgetBucket?, at moment: WidgetMoment) -> Bool {
        moment.isOld || hasReset(bucket, at: moment) || isLastKnown(service, bucket: bucket, at: moment)
    }

    /// When a last-known row's number was true and why the provider stopped: the window's own
    /// date, or the provider's where it has none. nil while the row is live.
    static func retainedNote(
        _ service: WidgetService, bucket: WidgetBucket?, at moment: WidgetMoment,
        calendar: Calendar = .current, locale: Locale = .current
    ) -> WidgetNote? {
        guard isLastKnown(service, bucket: bucket, at: moment) else { return nil }
        return WidgetCopy.lastKnown(
            at: bucket?.asOf ?? service.retainedAt, state: service.stateWord, now: moment.now,
            calendar: calendar, locale: locale
        )
    }

    /// What a row prints at its end: the countdown to its window's reset, "reset 13:00" once that
    /// has passed (nil for a window without one and for a spend row), or, last known,
    /// `retainedNote` in the reset's place — a reset it can no longer see is not worth a line
    /// (spec 2026-12-23 § U4). An old file's rows print the same: a reset that is ahead is true
    /// however old the file is.
    static func rowNote(
        _ service: WidgetService, bucket: WidgetBucket?, at moment: WidgetMoment,
        calendar: Calendar = .current, locale: Locale = .current
    ) -> WidgetNote? {
        if let retained = retainedNote(service, bucket: bucket, at: moment, calendar: calendar, locale: locale) {
            return retained
        }
        guard let resetsAt = bucket?.resetsAt else { return nil }
        guard hasReset(bucket, at: moment) else { return WidgetNote(WidgetTime.until(resetsAt, now: moment.now)) }
        return WidgetNote(WidgetCopy.reset(at: resetsAt, now: moment.now, calendar: calendar, locale: locale))
    }

    /// The line under the small widget's ring, which has neither rows nor a header: a last-known
    /// number's date and reason; the file's own date once the file is old; "reset 13:00" once the
    /// ring's window has reset, after that date where both hold. nil while the ring is live.
    static func smallNote(
        _ service: WidgetService, at moment: WidgetMoment,
        calendar: Calendar = .current, locale: Locale = .current
    ) -> WidgetNote? {
        let bucket = service.headlineBucket
        if let retained = retainedNote(service, bucket: bucket, at: moment, calendar: calendar, locale: locale) {
            return retained
        }
        var reset: String?
        if let resetsAt = bucket?.resetsAt, hasReset(bucket, at: moment) {
            reset = WidgetCopy.reset(at: resetsAt, now: moment.now, calendar: calendar, locale: locale)
        }
        guard moment.isOld else { return reset.map { WidgetNote($0) } }
        return WidgetCopy.lastKnown(at: moment.updatedAt, state: reset, now: moment.now, calendar: calendar, locale: locale)
    }

    /// The line that dates a widget's live numbers: at the medium's header, at the foot of the
    /// large ones. nil when nothing listed is live: the file is written at each poll, so "Updated
    /// just now" would stand beside numbers from yesterday, and their rows carry their own date.
    /// In an old file it is "Last known 14:05": an age says less than the time of day.
    static func updatedLine(
        _ services: [WidgetService], at moment: WidgetMoment,
        calendar: Calendar = .current, locale: Locale = .current
    ) -> String? {
        guard let readAt = newestLiveReading(services, at: moment) else { return nil }
        guard moment.isOld else { return WidgetCopy.updated(WidgetMoment(updatedAt: readAt, now: moment.now)) }
        return WidgetCopy.lastKnown(at: readAt, state: nil, now: moment.now, calendar: calendar, locale: locale).full
    }

    /// The date of the newest live number among them: the file's while a provider is live, else
    /// that of the newest window Claude Code fed that is still fresh.
    private static func newestLiveReading(_ services: [WidgetService], at moment: WidgetMoment) -> Date? {
        if services.contains(where: { !$0.isRetained }) { return moment.updatedAt }
        return services.flatMap { service in
            service.buckets.filter { !isLastKnown(service, bucket: $0, at: moment) }.compactMap(\.asOf)
        }.max()
    }
}
