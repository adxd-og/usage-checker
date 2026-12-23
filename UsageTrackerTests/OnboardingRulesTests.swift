import SwiftUI
import XCTest
@testable import Omelette

/// Spec 2026-12-23 UX pass § U3, O13 and S16: which buttons a page of the tour has and which keys
/// press them.
final class OnboardingRulesTests: XCTestCase {
    func testEveryPageButTheLastOffersSkip() {
        XCTAssertEqual(OnboardingPage.allCases.filter(OnboardingRules.showsSkip), [.welcome, .permissions, .agents, .pet])
    }

    func testEveryPageButTheFirstOffersBack() {
        XCTAssertEqual(OnboardingPage.allCases.filter(OnboardingRules.showsBack), [.permissions, .agents, .pet, .ready])
    }

    /// `.keyboardShortcut(.return)` means ⌘Return: plain Return did nothing.
    func testReturnGoesForwardAndEscSkipsWithoutAModifier() {
        XCTAssertEqual(OnboardingRules.forwardShortcut, .defaultAction)
        XCTAssertTrue(OnboardingRules.forwardShortcut.modifiers.isEmpty)
        XCTAssertEqual(OnboardingRules.skipShortcut, .cancelAction)
        XCTAssertTrue(OnboardingRules.skipShortcut.modifiers.isEmpty)
    }
}
