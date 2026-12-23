import Foundation

/// One service's last successful reading. Kept so a provider that is closed —
/// or a whole relaunch — doesn't blank the numbers it reported an hour ago.
struct LastKnownService: Codable, Equatable, Sendable {
    let displayName: String
    let icon: String
    let plan: String?
    let accountLabel: String?
    private(set) var buckets: [UsageBucket]
    let extraUsage: ExtraUsage?
    let weekCost: Double?
    let fetchedAt: Date
    /// Position in the poll that stored it, so a seeded popover lists providers in
    /// the same order the first real poll will — tiles that jump on launch read as
    /// a bug even when the numbers are right.
    let order: Int

    init(from service: ServiceSnapshot, order: Int) {
        self.displayName = service.displayName
        self.icon = service.icon
        self.plan = service.plan
        self.accountLabel = service.accountLabel
        self.buckets = service.buckets
        self.extraUsage = service.extraUsage
        self.weekCost = service.weekCost
        self.fetchedAt = service.fetchedAt
        self.order = order
    }

    /// A reading worth keeping: windows, or a windowless account's dollars — the same
    /// test as `ServiceSnapshot.hasContent`.
    var hasContent: Bool { !buckets.isEmpty || (weekCost ?? 0) > 0 }

    /// The same reading without the buckets `drop` picks out.
    func removingBuckets(where drop: (UsageBucket) -> Bool) -> LastKnownService {
        var copy = self
        copy.buckets.removeAll(where: drop)
        return copy
    }

    /// The same reading with its buckets put through `transform`.
    func mappingBuckets(_ transform: ([UsageBucket]) -> [UsageBucket]) -> LastKnownService {
        var copy = self
        copy.buckets = transform(buckets)
        return copy
    }

    /// The same reading after `ServerReadingRules.checked`: an older build stored what the
    /// server sent. `id` is the key the entry is stored under.
    func checked(id: String, now: Date) -> LastKnownService {
        let service = ServerReadingRules.checked(
            ServiceSnapshot(
                id: id,
                displayName: displayName,
                icon: icon,
                plan: plan,
                accountLabel: accountLabel,
                buckets: buckets,
                extraUsage: extraUsage,
                weekCost: weekCost,
                state: .ok,
                stateMessage: nil,
                fetchedAt: fetchedAt
            ),
            now: now
        )
        return LastKnownService(from: service, order: order)
    }

    /// The throttle's comparison: everything the file holds except `fetchedAt`,
    /// which moves on every poll and is not by itself a reason to rewrite. The
    /// labels are in here too — a renamed provider, a new icon or a signed-in
    /// account that only shows up after a relaunch reads as a bug.
    func hasSameValues(as other: LastKnownService) -> Bool {
        buckets == other.buckets
            && plan == other.plan
            && extraUsage == other.extraUsage
            && weekCost == other.weekCost
            && displayName == other.displayName
            && icon == other.icon
            && accountLabel == other.accountLabel
            && order == other.order
    }
}

/// `~/Library/Application Support/UsageTracker/last-known.json`, next to the
/// history log and written the same way: whole-file, atomic, and a file that
/// won't decode is ignored rather than fatal — last-known data is a convenience,
/// never a reason to fail a launch.
actor LastKnownStore {
    static let shared = LastKnownStore()

    private let fileURL: URL
    /// The keys known as prepaid credit pools (`ClaudeOAuthProvider.creditPoolIDs`),
    /// injected the way `QuotaAnalytics.bucketInfos` takes them.
    private let creditPoolIDs: Set<String>
    /// Loaded once; this actor is the only writer, so the cache can't go stale.
    private var entries: [String: LastKnownService]?
    /// Set when a write fails and cleared only when one succeeds. The next poll
    /// usually carries the same numbers, so without this a transient failure — a
    /// full disk, a directory that isn't there yet — would lose the file until
    /// something actually changed.
    private var dirty = false

    private let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        return e
    }()
    private let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }()

    /// Not private: it is the default argument of an internal initializer, and a
    /// default argument may not reference a private member.
    static var defaultFileURL: URL {
        HistoryStore.defaultDirectory.appendingPathComponent("last-known.json")
    }

    /// Injectable location — the tests point it at a temp file.
    init(
        fileURL: URL = LastKnownStore.defaultFileURL,
        creditPoolIDs: Set<String> = ClaudeOAuthProvider.creditPoolIDs
    ) {
        self.fileURL = fileURL
        self.creditPoolIDs = creditPoolIDs
    }

    func load(now: Date = Date()) -> [String: LastKnownService] {
        if let entries { return entries }
        guard let data = try? Data(contentsOf: fileURL),
              let decoded = try? decoder.decode([String: LastKnownService].self, from: data)
        else {
            entries = [:]
            return [:]
        }
        let restored = Dictionary(uniqueKeysWithValues:
            Self.restorable(decoded, creditPoolIDs: creditPoolIDs)
                .map { ($0.key, $0.value.checked(id: $0.key, now: now)) }
        )
        entries = restored
        return restored
    }

    /// What a stored file may put back on screen. A `last-known.json` written by 3.0.1
    /// holds Claude's cloud session credits as a bare percent window under their
    /// codename, with no dollars: restored while the first poll after the update fails,
    /// it drove the headline to 92 % and showed "Iguana Necktie". A bucket under a
    /// known credit-pool key that carries no `credit` is dropped; the next good poll
    /// writes it back with its dollars.
    ///
    /// An Antigravity reading stored before Argon had its own row (3.0.2 and earlier)
    /// comes back in this build's shape (`AntigravityProvider.restoredBuckets`): as
    /// stored, a closed app's tab showed Argon twice beside the two aggregates, or let
    /// Argon's per-model placeholder rows drive the headline.
    static func restorable(
        _ entries: [String: LastKnownService], creditPoolIDs: Set<String>
    ) -> [String: LastKnownService] {
        var restored: [String: LastKnownService] = [:]
        for (serviceID, entry) in entries {
            let kept = entry.removingBuckets { creditPoolIDs.contains($0.id) && $0.credit == nil }
            restored[serviceID] = serviceID == "antigravity"
                ? kept.mappingBuckets(AntigravityProvider.restoredBuckets)
                : kept
        }
        return restored
    }

    /// The provider ids a stored file holds, without decoding the readings: for
    /// `ClaudeOAuthProvider.isClaudeInstalled`, which runs as settings load and asks only
    /// whether a Claude reading was ever kept. A missing or unreadable file holds none.
    static func storedServiceIDs(fileURL: URL) -> Set<String> {
        guard let data = try? Data(contentsOf: fileURL),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return [] }
        return Set(object.keys)
    }

    /// Stores every service that actually reported something. A failing service is
    /// skipped, not cleared: its old entry is the whole point of this file.
    func remember(_ services: [ServiceSnapshot]) {
        var current = load()
        var changed = false
        for (index, service) in services.enumerated() {
            guard service.state == .ok, service.hasContent else { continue }
            let entry = LastKnownService(from: service, order: index)
            if let existing = current[service.id], existing.hasSameValues(as: entry) { continue }
            current[service.id] = entry
            changed = true
        }
        entries = current
        guard changed || dirty else { return }
        write(current)
    }

    /// Drops one service's entry. The user asked for these numbers to go away, so a
    /// write that fails is remembered as `dirty` exactly like `remember`'s — the next
    /// poll retries it rather than leaving the file saying the opposite of the UI.
    func forget(serviceID: String) {
        var current = load()
        guard current.removeValue(forKey: serviceID) != nil else { return }
        entries = current
        write(current)
    }

    private func write(_ entries: [String: LastKnownService]) {
        do {
            try encoder.encode(entries).write(to: fileURL, options: [.atomic])
            dirty = false
        } catch {
            dirty = true
            NSLog("[UT] LastKnownStore write failed: %@", String(describing: error))
        }
    }
}
