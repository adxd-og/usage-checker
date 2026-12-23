import XCTest
@testable import Omelette

/// Spec 2026-12-23 UX pass § U4: "Updated just now" is never printed beside old numbers. The
/// file is stamped at every poll while any provider answers, so a widget pinned to a closed one
/// said "Updated just now" over a reading of yesterday (finding S1).
final class WidgetUpdatedLineTests: XCTestCase {
    /// 2026-12-23 14:05:00 UTC.
    private let at = Date(timeIntervalSince1970: 1_798_034_700)
    private var moment: WidgetMoment { WidgetMoment(updatedAt: at, now: at.addingTimeInterval(120)) }

    private func service(_ id: String, retained: Bool) -> WidgetService {
        WidgetService(
            id: id, name: id.capitalized, icon: "circle", plan: nil,
            buckets: [WidgetBucket(id: "\(id)_session", label: "Current session", percent: 40, kind: "session")],
            isRetained: retained, retainedAt: retained ? at.addingTimeInterval(-86_400) : nil
        )
    }

    func testALiveProviderIsDatedByTheFile() {
        XCTAssertEqual(WidgetEntryRules.updatedLine([service("claude", retained: false)], at: moment), "Updated 2 min ago")
    }

    func testAWidgetOfOnlyRetainedProvidersHasNoUpdatedLine() {
        XCTAssertNil(WidgetEntryRules.updatedLine([service("claude", retained: true)], at: moment))
        XCTAssertNil(WidgetEntryRules.updatedLine(
            [service("claude", retained: true), service("antigravity", retained: true)], at: moment
        ))
    }

    func testOneLiveProviderAmongRetainedOnesKeepsTheLine() {
        // It speaks for the live one; the retained one's rows carry their own date.
        XCTAssertEqual(
            WidgetEntryRules.updatedLine([service("antigravity", retained: true), service("claude", retained: false)], at: moment),
            "Updated 2 min ago"
        )
    }

    func testARetainedProvidersFedWindowIsDatedByItsOwnReading() {
        // The popover's header says the same of it: "Updated 3m ago from Claude Code".
        func claude(readAt: Date) -> WidgetService {
            WidgetService(
                id: "claude", name: "Claude", icon: "sparkles", plan: nil,
                buckets: [
                    WidgetBucket(id: "five_hour", label: "Current session", percent: 40, kind: "session", asOf: readAt),
                    WidgetBucket(id: "seven_day_opus", label: "Opus only", percent: 70, kind: "modelSpecific"),
                ],
                isRetained: true, retainedAt: at.addingTimeInterval(-3 * 3_600), stateWord: "Sign in"
            )
        }
        XCTAssertEqual(
            WidgetEntryRules.updatedLine([claude(readAt: at.addingTimeInterval(-60))], at: moment), "Updated 3 min ago"
        )
        XCTAssertNil(WidgetEntryRules.updatedLine([claude(readAt: at.addingTimeInterval(-3_600))], at: moment))
    }
}
