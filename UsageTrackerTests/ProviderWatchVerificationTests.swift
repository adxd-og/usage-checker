import XCTest
@testable import Omelette

/// Spec 2026-12-23 UX pass § U2, O12, the watch rule: "never for one that is switched off" and
/// "the third failing poll in a row". A provider that was switched off was not asked, so the polls
/// it missed break the row, though its last-known numbers come back with it.
final class ProviderWatchVerificationTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_798_034_700)

    private func claude(_ state: ServiceState) -> ServiceSnapshot {
        let window = Fixture.bucket(id: "five_hour", label: "Current session", percent: 40, kind: .session)
        return Fixture.snapshot(id: "claude", buckets: [window], state: state, at: start)
    }

    func testAProviderSwitchedOffAndOnAgainIsCountedFromTheStart() {
        var watch = ProviderWatch()
        var sent: [Int] = []
        for poll in 0...60 {
            let services: [ServiceSnapshot]
            switch poll {
            case 0: services = [claude(.ok)]
            case 1...4: services = [claude(.error)]
            case 5...40: services = []
            default: services = [claude(.error)]
            }
            let step = watch.take(
                services, now: start.addingTimeInterval(TimeInterval(poll) * 60), isOnline: true, speaks: true
            )
            if step.banner != nil { sent.append(poll) }
        }
        XCTAssertEqual(sent, [47], "six minutes after the first failing poll since it was switched on again")
    }
}
