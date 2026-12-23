import XCTest
import ServiceManagement
@testable import Omelette

/// Spec 2026-12-23 backlog closure, § P2: K1, "an unreadable failure becomes .unreadableReply with
/// the state kept" (plan, Task 7: "the app shows both and asks again"), and K3, "No reply can trap
/// the countdown". Both driven from the reply's bytes, through the client and the model.
final class KeepAwakeReplyVerificationTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_793_000_000)

    private func decoded(_ json: String) throws -> KeepAwakeReply {
        try XCTUnwrap(KeepAwakeCoding.decode(KeepAwakeReply.self, from: Data(json.utf8)), json)
    }

    @MainActor private func model(_ helper: KeepAwakeFakeHelper) -> KeepAwakeModel {
        KeepAwakeModel(
            client: KeepAwakeClient(dependencies: helper.dependencies()),
            floorEnabled: { true },
            rememberDuration: { _ in },
            resetSettings: {}
        )
    }

    /// The state is an end, so nothing but the unreadable failure makes the app ask again.
    @MainActor func testAFailureThisBuildDoesNotKnowShowsWithTheStateAndIsAskedAgain() async throws {
        let odd = try decoded(#"{"failure":{"melted":{}},"state":{"ended":{"at":1793000000,"reason":"cancelled"}}}"#)
        let clean = try decoded(#"{"state":{"ended":{"at":1793000000,"reason":"cancelled"}}}"#)
        let helper = KeepAwakeFakeHelper(statuses: [.enabled]) { _ in .success(odd) }
        let model = model(helper)

        await model.refresh(now: t0 + 1)
        XCTAssertEqual(model.state, .ended(at: t0, reason: .cancelled))
        XCTAssertEqual(model.failure, .unreadableReply)
        XCTAssertTrue(model.needsReconcile)

        helper.with { $0.reply = { _ in .success(clean) } }
        await model.pollIfNeeded(now: t0 + 2)
        XCTAssertEqual(helper.requests, [.state, .state])
        XCTAssertNil(model.failure)
        XCTAssertFalse(model.needsReconcile)
    }

    /// The largest number a reply can carry, at every reader of the deadline that does anything
    /// with it: the countdown, the card's line, the tooltip, the marker, the minute timer.
    @MainActor func testTheLargestDeadlineAReplyCanCarryTrapsNoReaderOfIt() async throws {
        let reply = try decoded(#"{"state":{"armed":{"deadline":1.7976931348623157e+308,"floorEnabled":true}}}"#)
        let helper = KeepAwakeFakeHelper(statuses: [.enabled]) { _ in .success(reply) }
        let model = model(helper)

        await model.refresh(now: t0)
        // The countdown is a task of its own: let it reach its sleep.
        await Task.yield()
        let deadline = try XCTUnwrap(model.state.deadline)

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "UTC"))
        let locale = Locale(identifier: "en_US_POSIX")
        let line = KeepAwakeCopy.armedLine(deadline: deadline, now: t0, calendar: calendar, locale: locale)
        XCTAssertTrue(line.hasPrefix("Awake until "), line)
        XCTAssertTrue(line.hasSuffix(" · 7 d 23 h left"), line)
        let tooltip = KeepAwakeCopy.tooltipLine(model.state, now: t0, calendar: calendar, locale: locale)
        XCTAssertEqual(tooltip?.hasPrefix("Keep awake until "), true)
        XCTAssertEqual(KeepAwakeCopy.menuBarMarker(model.state, now: t0), KeepAwakeCopy.menuBarGlyph)
        XCTAssertEqual(KeepAwakeCopy.tickAnchor(deadline: deadline, now: t0), t0)
    }
}
