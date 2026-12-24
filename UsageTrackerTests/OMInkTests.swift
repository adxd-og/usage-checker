import XCTest
@testable import Omelette

/// Spec 2026-12-23 UX pass § U6, S3: a tone says how a line is meant, and words are painted in the
/// tone's ink.
final class OMInkTests: XCTestCase {
    func testAToneIsWrittenInItsInk() {
        XCTAssertEqual(OMColorToken.ok.inWords, .okText)
        XCTAssertEqual(OMColorToken.warning.inWords, .warningText)
        XCTAssertEqual(OMColorToken.critical.inWords, .criticalText)
        XCTAssertEqual(OMColorToken.accent.inWords, .accentText)
    }

    func testEveryOtherTokenIsItsOwnInk() {
        let tones: [OMColorToken] = [.ok, .warning, .critical, .accent]
        for token in OMColorToken.allCases where !tones.contains(token) {
            XCTAssertEqual(token.inWords, token, "\(token)")
        }
    }

    /// The tones the rules hand out for a line of words, one from each surface that has them.
    func testWhatTheRulesHandOutIsWrittenInAnInk() {
        let inks: Set<OMColorToken> = [.text, .secondary, .accentText, .okText, .warningText, .criticalText]
        let handed: [OMColorToken] = [
            SettingsRowRules.errorToken, SettingsRowRules.destructiveLabel,
            OMHero.verdictToken(BurnVerdict(willHit: true, text: "")),
            OMHero.verdictToken(BurnVerdict(willHit: false, text: "")),
        ]
            + [ServiceState.ok, .notSignedIn, .notRunning, .unavailable, .error].map { OMProviderTile.stateToken(for: $0) }
            + [0.0, 75, 95].map { OMHero.statusToken($0) }
        for token in handed {
            XCTAssertTrue(inks.contains(token.inWords), "\(token)")
        }
    }
}
