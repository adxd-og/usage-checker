import Foundation

/// How current the numbers on screen are, as the last poll left them.
enum UpdatedStatus: Equatable, Sendable {
    /// At least one provider answered on the last poll.
    case live
    /// Every provider failed on the last poll: the numbers on screen are the last ones
    /// that came through (`UsageSnapshot.isStale`).
    case stale
    /// Nothing has been read yet, neither this launch nor from `LastKnownStore`.
    case never
}

/// "Updated 7s ago" and its status dot: the dashboard sidebar's footnote (liquid-glass
/// spec § Removals) and the age in the popover header's meta line
/// (`PopoverCopy.metaLine`), one rule for both surfaces.
enum UpdatedCopy {
    /// The age of `fetchedAt` at `now`. A clock that runs behind the reading counts as
    /// no age at all.
    static func text(fetchedAt: Date, now: Date) -> String {
        guard fetchedAt.timeIntervalSince1970 >= 1 else { return "Never updated" }
        let age = DurationCopy.ago(fetchedAt, now: now)
        return age == DurationCopy.justNow ? "Just updated" : "Updated \(age)"
    }

    static func status(of snapshot: UsageSnapshot) -> UpdatedStatus {
        guard snapshot.fetchedAt.timeIntervalSince1970 >= 1 else { return .never }
        return snapshot.isStale ? .stale : .live
    }

    /// The dot: the ok green while polls land (the mockups' dot), the warning of the popover's
    /// stale notice when none did, secondary before the first reading.
    static func dot(for status: UpdatedStatus) -> OMColorToken {
        switch status {
        case .live: .ok
        case .stale: .warning
        case .never: .secondary
        }
    }

    /// What VoiceOver reads: the line, plus what the dot says when it says more.
    static func accessibilityLabel(text: String, status: UpdatedStatus) -> String {
        status == .stale ? "\(text), can't refresh" : text
    }
}
