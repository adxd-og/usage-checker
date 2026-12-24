import SwiftUI
import XCTest
@testable import Omelette

/// Spec 2026-12-23 UX pass § U6, S23: "One `omAnimation(_:value:)` modifier returns no animation
/// under Reduce Motion". The modifier and the write below ask this one rule.
final class OMMotionTests: XCTestCase {
    func testAChangeEasesAsItsViewAsked() {
        XCTAssertEqual(OMMotion.animation(.smooth(duration: 0.35), reduceMotion: false), .smooth(duration: 0.35))
        XCTAssertEqual(OMMotion.animation(.easeOut(duration: 0.12), reduceMotion: false), .easeOut(duration: 0.12))
    }

    func testUnderReduceMotionAChangeIsThereAtOnce() {
        XCTAssertNil(OMMotion.animation(.smooth(duration: 0.35), reduceMotion: true))
        XCTAssertNil(OMMotion.animation(.default, reduceMotion: true))
    }

    func testAViewThatAskedForNoAnimationGetsNone() {
        XCTAssertNil(OMMotion.animation(nil, reduceMotion: false))
    }

    /// A write is made under Reduce Motion as without it: only the easing goes.
    @MainActor
    func testAWriteIsMadeEitherWay() {
        var writes = 0
        OMMotion.write(.smooth(duration: 0.2), reduceMotion: true) { writes += 1 }
        OMMotion.write(.smooth(duration: 0.2), reduceMotion: false) { writes += 1 }
        XCTAssertEqual(writes, 2)
    }
}
