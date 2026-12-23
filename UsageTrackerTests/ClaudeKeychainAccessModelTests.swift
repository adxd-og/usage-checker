import os
import XCTest
@testable import Omelette

/// Spec 2026-12-23 UX pass § U3, O11 and O17: one model asks macOS for Claude Code's keychain item,
/// off the main thread, and every place with the button shows its answer.
final class ClaudeKeychainAccessModelTests: XCTestCase {
    @MainActor private final class Refreshes { var count = 0 }

    @MainActor private func model(
        refreshes: Refreshes = Refreshes(),
        grantedStays: Duration = .seconds(60),
        read: ClaudeSourceRead = .refused,
        grant: @escaping @Sendable () throws -> Void = {}
    ) -> ClaudeKeychainAccessModel {
        ClaudeKeychainAccessModel(
            grant: grant, readSilently: { read }, refresh: { refreshes.count += 1 }, grantedStays: grantedStays
        )
    }

    @MainActor func testAGrantIsAskedForOffTheMainThreadThenPolls() async {
        let onMain = OSAllocatedUnfairLock<Bool?>(initialState: nil)
        let refreshes = Refreshes()
        let model = model(refreshes: refreshes, grant: { onMain.withLock { $0 = Thread.isMainThread } })
        XCTAssertEqual(model.phase, .idle)
        await model.requestAccess()
        XCTAssertEqual(onMain.withLock { $0 }, false)
        XCTAssertEqual(model.phase, .granted)
        XCTAssertEqual(model.isReadable, true)
        XCTAssertEqual(refreshes.count, 1)
    }

    /// The dialog dismissed or denied: the reader's own words, and no poll.
    @MainActor func testARefusedDialogSaysSoAndDoesNotPoll() async {
        let refreshes = Refreshes()
        let model = model(refreshes: refreshes, grant: { throw ClaudeKeychainError.interactionRequired })
        await model.requestAccess()
        XCTAssertEqual(model.phase, .failed(ClaudeSignInCopy.deniedMessage))
        XCTAssertEqual(model.isReadable, false)
        XCTAssertEqual(refreshes.count, 0)
        model.forgetFailure()
        XCTAssertEqual(model.phase, .idle)
    }

    @MainActor func testASecondPressWhileTheDialogIsUpAsksNothing() async {
        let grants = OSAllocatedUnfairLock(initialState: 0)
        let dialog = DispatchSemaphore(value: 0)
        let model = model(grant: {
            grants.withLock { $0 += 1 }
            dialog.wait()
        })
        let first = Task { await model.requestAccess() }
        while !model.isAsking { await Task.yield() }
        await model.requestAccess()
        XCTAssertTrue(model.isAsking, "the second press returned at once")
        dialog.signal()
        await first.value
        XCTAssertEqual(grants.withLock { $0 }, 1)
        XCTAssertFalse(model.isAsking)
    }

    /// A confirmation, not a state: it goes on its own. What is readable stays known.
    @MainActor func testGrantedIsShownForAWhile() async {
        let model = model(grantedStays: .zero)
        await model.requestAccess()
        await model.clearing?.value
        XCTAssertEqual(model.phase, .idle)
        XCTAssertEqual(model.isReadable, true)
    }

    @MainActor func testTheSilentLookAnswersWithoutADialog() async {
        let grants = OSAllocatedUnfairLock(initialState: 0)
        let model = model(read: .absent, grant: { grants.withLock { $0 += 1 } })
        XCTAssertNil(model.isReadable, "nothing is claimed before the look")
        await model.check()
        XCTAssertEqual(model.isReadable, false)
        XCTAssertEqual(model.phase, .idle)
        XCTAssertEqual(grants.withLock { $0 }, 0)
    }
}
