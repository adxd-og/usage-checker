import XCTest
@testable import Omelette

/// Issue #4: which build am I running, and where does this thing live? Both answers
/// belonged only to Settings. `AppVersion` is the one rule the dashboard sidebar and
/// Settings draw their label and their link from; the 3.0 popover footer has neither.
final class AppVersionTests: XCTestCase {
    func testTheLabelIsTheAppNameAndTheMarketingVersion() {
        XCTAssertEqual(AppVersion.label(version: "2.4.1", build: "39"), "Brioche 2.4.1")
    }

    /// Settings shows "2.4.1 (39)" because that row is for a bug report. A footer
    /// label is for recognition: the build number is noise there.
    func testTheLabelNeverCarriesTheBuildNumber() {
        let label = AppVersion.label(version: "2.4.1", build: "39")
        XCTAssertFalse(label.contains("39"))
        XCTAssertFalse(label.contains("("))
    }

    func testAMissingVersionLeavesJustTheName() {
        XCTAssertEqual(AppVersion.label(version: nil, build: "39"), "Brioche")
        XCTAssertEqual(AppVersion.label(version: "", build: "39"), "Brioche")
        XCTAssertEqual(AppVersion.label(version: "   ", build: nil), "Brioche")
    }

    func testAMissingBuildChangesNothing() {
        XCTAssertEqual(AppVersion.label(version: "2.4.1", build: nil), "Brioche 2.4.1")
    }

    func testTheLinkPointsAtThePublicRepository() {
        XCTAssertEqual(AppVersion.githubURL.absoluteString, "https://github.com/adxd-og/usage-checker")
    }

    /// `current` reads the running bundle, so the assertion is about its shape, not
    /// about a version number that changes with every release.
    func testTheCurrentLabelReadsTheRunningBundle() {
        XCTAssertTrue(AppVersion.current.hasPrefix("Brioche"), AppVersion.current)
        XCTAssertFalse(AppVersion.current.contains("("), AppVersion.current)
    }

    /// Features 4.5 § F9: What's new stores the running version and compares it.
    func testTheRunningVersionReadsAsARelease() throws {
        let running = try XCTUnwrap(AppVersion.running)
        XCTAssertNotNil(ReleaseVersion(running), running)
        XCTAssertEqual(AppVersion.current, "Brioche \(running)")
    }

    func testTheSettingsRowNamesTheSiteAndTheLinkOpensTheRepository() {
        XCTAssertEqual(AppVersion.githubLabel, "GitHub")
        XCTAssertEqual(AppVersion.githubURL.host, "github.com")
        XCTAssertEqual(AppVersion.githubURL.path, "/adxd-og/usage-checker")
        XCTAssertFalse(AppVersion.githubHelp.isEmpty)
    }
}
