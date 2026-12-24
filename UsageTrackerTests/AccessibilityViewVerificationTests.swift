import AppKit
import SwiftUI
import XCTest
@testable import Omelette

/// Spec 2026-12-23 UX pass § U6, S34: "a 24 pt target with the glyph unchanged". The plan's R14: a target
/// reaches past its mark and takes no room, so nothing around it moves. Measured on a hosting view that
/// is in no window.
@MainActor
final class AccessibilityViewVerificationTests: XCTestCase {
    private func size<V: View>(_ view: V) -> CGSize {
        NSHostingView(rootView: view).fittingSize
    }

    func testAMarkWithALargerTargetTakesNoMoreRoomThanTheMark() {
        let glyph = Image(systemName: "xmark").font(.system(size: FloatingMiniLayout.closeSize, weight: .bold))
        let outset = OMHitTarget.outset(around: FloatingMiniLayout.closeSize)
        XCTAssertGreaterThan(outset.width, 0, "the mark needs a larger target at all")
        XCTAssertEqual(size(glyph.omHitOutset(outset)), size(glyph))
        XCTAssertEqual(size(glyph.omHitOutset(CGSize(width: 6, height: 3))), size(glyph))
    }
}
