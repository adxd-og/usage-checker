import SwiftUI
import XCTest
@testable import Omelette

/// UX pass § U7: a role of `OMFont` is a size, a weight and a design, and a change of any of the
/// three is seen here first. Not every shared size is a role: the Dashboard's are constants of
/// `DashboardCardLayout`, held by `DashboardCardLayoutTests`.
final class OMFontRolesTests: XCTestCase {
    func testEveryRoleIsItsSizeWeightAndDesign() {
        let roles: [(name: String, role: Font, font: Font)] = [
            ("micro", OMFont.micro, .system(size: 10, weight: .semibold)),
            ("caption", OMFont.caption, .system(size: 11)),
            ("code", OMFont.code, .system(size: 11, design: .monospaced)),
            ("footnote", OMFont.footnote, .system(size: 11.5)),
            ("footnoteStrong", OMFont.footnoteStrong, .system(size: 11.5, weight: .semibold)),
            ("body", OMFont.body, .system(size: 12)),
            ("bodyStrong", OMFont.bodyStrong, .system(size: 12, weight: .semibold)),
            ("label", OMFont.label, .system(size: 12.5)),
            ("labelStrong", OMFont.labelStrong, .system(size: 12.5, weight: .semibold)),
            ("dashboardSubtitle", OMFont.dashboardSubtitle, .system(size: 12.5)),
            ("title", OMFont.title, .system(size: 13, weight: .semibold)),
            ("screenTitle", OMFont.screenTitle, .system(size: 22, weight: .semibold)),
            ("dashboardTitle", OMFont.dashboardTitle, .system(size: 26, weight: .bold)),
            ("menuNumeral", OMFont.menuNumeral, .system(size: 11, weight: .semibold, design: .rounded)),
            ("smallNumeral", OMFont.smallNumeral, .system(size: 11, weight: .bold, design: .rounded)),
            ("numeral", OMFont.numeral, .system(size: 13, weight: .bold, design: .rounded)),
            ("heroNumeral", OMFont.heroNumeral, .system(size: 21, weight: .bold, design: .rounded)),
        ]
        for role in roles {
            XCTAssertEqual(role.role, role.font, role.name)
        }
    }

    /// Half a point, a weight or a design apart is another font: without this the test above
    /// would pass whatever the roles said.
    func testRolesHalfAPointApartAreDifferentFonts() {
        let bySize = [OMFont.caption, OMFont.footnote, OMFont.body, OMFont.label]
        for (smaller, larger) in zip(bySize, bySize.dropFirst()) {
            XCTAssertNotEqual(smaller, larger)
        }
        XCTAssertNotEqual(OMFont.footnote, OMFont.footnoteStrong)
        XCTAssertNotEqual(OMFont.label, OMFont.labelStrong)
        XCTAssertNotEqual(OMFont.caption, OMFont.code)
        XCTAssertNotEqual(OMFont.menuNumeral, OMFont.smallNumeral)
    }

    func testARingsFigureIsARoleAtEverySize() {
        XCTAssertEqual(OMRing.Size.hero.labelFont, OMFont.heroNumeral)
        XCTAssertEqual(OMRing.Size.medium.labelFont, OMFont.numeral)
        XCTAssertEqual(OMRing.Size.small.labelFont, OMFont.smallNumeral)
    }
}
