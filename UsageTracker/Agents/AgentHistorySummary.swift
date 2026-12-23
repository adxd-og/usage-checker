import Foundation

/// What the dashboard's Agents tab says about finished sessions: the summary figures
/// for a range and a source. The sessions themselves are listed in History
/// (liquid-glass spec § Removals).
///
/// Pure and static on purpose — the screen is a renderer, and every rule here
/// ("did this end inside the range", "does a tie go to alpha or beta") is a decision
/// that deserves a test rather than a preview.
struct AgentHistorySummary: Equatable {
    let sessions: Int
    let agentTime: TimeInterval
    let approvalsWaited: Int
    /// nil when nothing is in range. A tuple, so `Equatable` is written by hand below.
    let busiestProject: (name: String, sessions: Int)?

    static func == (lhs: AgentHistorySummary, rhs: AgentHistorySummary) -> Bool {
        lhs.sessions == rhs.sessions
            && lhs.agentTime == rhs.agentTime
            && lhs.approvalsWaited == rhs.approvalsWaited
            && lhs.busiestProject?.name == rhs.busiestProject?.name
            && lhs.busiestProject?.sessions == rhs.busiestProject?.sessions
    }

    /// Records the tab is about: ended inside the range, from the chosen source
    /// (`nil` = every source).
    ///
    /// The window is measured from `endedAt`, not `startedAt`: a run that began last
    /// week and finished ten minutes ago is something you did today. There is no upper
    /// bound — a record stamped slightly in the future by a clock adjustment should
    /// show up, not vanish.
    static func inRange(
        _ records: [AgentSessionRecord],
        source: AgentSource?,
        range: TimeRange,
        now: Date
    ) -> [AgentSessionRecord] {
        let cutoff = now.addingTimeInterval(-range.seconds)
        return records.filter { record in
            record.endedAt >= cutoff && (source == nil || record.source == source)
        }
    }

    static func make(
        records: [AgentSessionRecord],
        source: AgentSource?,
        range: TimeRange,
        now: Date
    ) -> AgentHistorySummary {
        let scoped = inRange(records, source: source, range: range, now: now)

        var time: TimeInterval = 0
        var approvals = 0
        // Counted in log order so a tie resolves to whichever project was seen first.
        var counts: [String: Int] = [:]
        var order: [String] = []
        for record in scoped {
            time += max(0, record.endedAt.timeIntervalSince(record.startedAt))
            approvals += record.needsYouCount
            if counts[record.project] == nil { order.append(record.project) }
            counts[record.project, default: 0] += 1
        }

        var busiest: (name: String, sessions: Int)?
        for name in order {
            let count = counts[name] ?? 0
            if count > (busiest?.sessions ?? 0) { busiest = (name, count) }
        }

        return AgentHistorySummary(
            sessions: scoped.count,
            agentTime: time,
            approvalsWaited: approvals,
            busiestProject: busiest
        )
    }
}
