import XCTest
@testable import Omelette

/// Spec 2026-12-23 features 4.5 § F9: "versions compare as numbers", as many parts as they have.
final class ReleaseVersionTests: XCTestCase {
    private func version(_ text: String) throws -> ReleaseVersion {
        try XCTUnwrap(ReleaseVersion(text), text)
    }

    func testTenIsNewerThanNine() throws {
        XCTAssertGreaterThan(try version("4.10"), try version("4.9"))
        XCTAssertGreaterThan(try version("4.10"), try version("4.9.9"))
        XCTAssertGreaterThan(try version("10.0"), try version("9.9"))
    }

    func testAZeroAtTheEndIsTheSameRelease() throws {
        XCTAssertEqual(try version("4.5"), try version("4.5.0"))
        XCTAssertFalse(try version("4.5") < version("4.5.0"))
        XCTAssertFalse(try version("4.5.0") < version("4.5"))
        XCTAssertEqual(try version("4.5.0"), ReleaseVersion(4, 5))
        XCTAssertNotEqual(try version("4.50"), ReleaseVersion(4, 5))
    }

    func testAFixReleaseIsNewerThanTheOneItFixes() throws {
        XCTAssertLessThan(try version("4.5"), try version("4.5.1"))
        XCTAssertLessThan(try version("4.5.1"), try version("4.5.1.2"))
        XCTAssertLessThan(try version("4.5.9"), try version("4.6"))
    }

    func testAnythingButPlainNumbersIsNoVersion() {
        let texts = [
            "", ".", "4.", ".5", "4..5", "4.5-beta", "v4.5", " 4.5", "4.5 ", "4,5", "-4.5", "+4.5", "４.５",
            "99999999999999999999.1",
        ]
        for text in texts { XCTAssertNil(ReleaseVersion(text), text) }
    }

    func testItIsWrittenAsAReleaseIsNamed() throws {
        XCTAssertEqual(try version("4.5.0").text, "4.5")
        XCTAssertEqual(try version("4.5.1").text, "4.5.1")
        XCTAssertEqual(try version("4.10").text, "4.10")
        XCTAssertEqual(try version("5.0.0").text, "5.0")
        XCTAssertEqual(try version("5").text, "5.0")
    }
}
