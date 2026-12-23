import XCTest
@testable import Omelette

/// Notch-island spec 2026-10-29 § 3.6, § 3.7: Settings › Pet's words. Ears exist only beside the
/// island's notch, physical or virtual (spec 2026-11-03), and the switch says so when no display
/// shows the island.
final class PetSettingsCopyTests: XCTestCase {
    func testTheEarsCaptionSaysWhatTheyShowOrWhyTheyDoNot() {
        XCTAssertEqual(
            PetSettingsCopy.earsCaption(islandDisplayAttached: true, finalWarning: 95),
            "With the island closed: a waiting agent, a signed-out Claude, a limit at 95% used, keep awake."
        )
        // Spec 2026-12-23 UX pass § U2, O31: the final warning the user set.
        XCTAssertTrue(
            PetSettingsCopy.earsCaption(islandDisplayAttached: true, finalWarning: 85).contains("a limit at 85% used")
        )
        XCTAssertEqual(
            PetSettingsCopy.earsCaption(islandDisplayAttached: false, finalWarning: 95),
            "Only while a display shows the island."
        )
    }

    func testOnboardingPointsToTheTabByItsName() {
        XCTAssertEqual(SettingsTab.pet.rawValue, "Pet")
        XCTAssertTrue(PetSettingsCopy.onboardingCaption.contains("Settings › \(SettingsTab.pet.rawValue)"))
    }
}
