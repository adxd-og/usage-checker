import XCTest
@testable import Omelette

/// Spec 2026-12-23 features 4.5 § F7, with the session's ruling on the note under the answer switch:
/// "No new request waits here while … is off". With the switch above it off nothing is ever asked of
/// macOS, so the usual state is that no key was refused.
final class HotkeyCopyVerificationTests: XCTestCase {
    func testWithRequestsNotHeldTheSwitchSaysSoAlsoWhenMacOSRefusedNothing() {
        XCTAssertEqual(
            HotkeyCopy.answersNote(isOn: true, requestsAreHeld: false, refusals: [:]),
            SettingsCaption(
                text: "No new request waits here while Answer permission requests from Brioche is off.",
                token: .warning
            )
        )
    }
}
