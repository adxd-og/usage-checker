import XCTest
@testable import Omelette

/// Spec 2026-12-23 UX pass § U2, S8: which numbers on a provider's page are last known. The window
/// decides, by the widget's rule: Claude Code's status line may feed Claude's session while Claude's
/// own fetch fails.
final class LastKnownWindowTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_798_034_700)

    /// Claude with a session read so many minutes ago by the status line, and a week from its own
    /// last good answer, three hours old.
    private func claude(sessionFed minutes: Double, state: ServiceState = .error) -> ServiceSnapshot {
        Fixture.snapshot(
            id: "claude",
            buckets: [
                Fixture.bucket(
                    id: "five_hour", label: "Current session", percent: 92, kind: .session,
                    source: .statusLine, asOf: now.addingTimeInterval(-minutes * 60)
                ),
                Fixture.bucket(id: "seven_day", label: "All models", percent: 61, kind: .weekly),
            ],
            state: state, at: now.addingTimeInterval(-3 * 3_600)
        )
    }

    private func lastKnown(_ service: ServiceSnapshot) -> [Bool] {
        service.buckets.map { service.isLastKnown($0, now: now) }
    }

    func testAWindowTheStatusLineFedWithinTheHourIsLiveWhileItsProviderFails() {
        XCTAssertEqual(lastKnown(claude(sessionFed: 2)), [false, true])
        XCTAssertEqual(lastKnown(claude(sessionFed: 59)), [false, true])
        XCTAssertEqual(lastKnown(claude(sessionFed: 60)), [true, true], "an hour old, like the widget's")
        XCTAssertEqual(lastKnown(claude(sessionFed: 90, state: .ok)), [false, false], "a provider that answers has none")
    }

    /// A reading says nothing of the window after it: once the reset it names has passed, the number
    /// is last known at once, whenever it was read.
    func testAFedWindowIsLastKnownOnceItsResetHasPassed() {
        func sessionIsLastKnown(fed minutes: Double, resetIn resetMinutes: Double, state: ServiceState = .error) -> Bool {
            let session = Fixture.bucket(
                id: "five_hour", label: "Current session", percent: 99,
                resetsAt: now.addingTimeInterval(resetMinutes * 60), kind: .session,
                source: .statusLine, asOf: now.addingTimeInterval(-minutes * 60)
            )
            let service = Fixture.snapshot(id: "claude", buckets: [session], state: state, at: now.addingTimeInterval(-3 * 3_600))
            return service.isLastKnown(session, now: now)
        }
        XCTAssertFalse(sessionIsLastKnown(fed: 10, resetIn: 1), "a minute before its reset")
        XCTAssertTrue(sessionIsLastKnown(fed: 10, resetIn: 0), "at its reset")
        XCTAssertTrue(sessionIsLastKnown(fed: 10, resetIn: -1), "a minute after")
        XCTAssertTrue(sessionIsLastKnown(fed: 2, resetIn: -5), "read after the reset it still names")
        XCTAssertFalse(sessionIsLastKnown(fed: 10, resetIn: -1, state: .ok), "a provider that answers has none")
    }

    func testThePageAndTheWidgetCallTheSameWindowsLastKnown() throws {
        let moment = WidgetMoment(updatedAt: now, now: now)
        for state in [ServiceState.ok, .error, .notSignedIn, .notRunning, .unavailable] {
            for minutes in [0.0, 30, 59, 60, 300] {
                let service = claude(sessionFed: minutes, state: state)
                let widget = try XCTUnwrap(WidgetBridge.widgetServices(from: [service]).first)
                XCTAssertEqual(
                    lastKnown(service), widget.buckets.map { WidgetEntryRules.isLastKnown(widget, bucket: $0, at: moment) },
                    "\(state), \(minutes) minutes"
                )
            }
        }
    }
}
