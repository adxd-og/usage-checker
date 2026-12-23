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

    @MainActor private final class Poll {
        /// One entry per read of the Admin key: whether the dialog was up.
        var readsWhileAsking: [Bool] = []
        var published: [Set<String>] = []
        var request: Task<Void, Never>?
    }

    /// The dialog opens while a poll waits for the price table. A second read of the Admin key
    /// would wait, on the main thread, for the lock the dialog holds.
    @MainActor func testAPollWhosePricesAreInFlightWhenTheDialogOpensReadsTheKeychainOnce() async {
        let dialog = DispatchSemaphore(value: 0)
        let model = self.model(grant: { dialog.wait() })
        let poll = Poll()
        let start = await AppState.pollStart(
            switches: ProviderSwitches(claude: true, codex: false, antigravity: false, grok: false, mistral: false),
            readAdminKey: {
                poll.readsWhileAsking.append(model.isAsking)
                return "sk-ant-admin01-a"
            },
            publish: { poll.published.append($0) },
            refreshPrices: {
                poll.request = Task { await model.requestAccess() }
                while !model.isAsking { await Task.yield() }
            }
        )
        XCTAssertTrue(model.isAsking, "the dialog is still up")
        XCTAssertEqual(poll.readsWhileAsking, [false])
        XCTAssertEqual(start, AppState.PollStart(polled: ["claude", "anthropic-admin"], adminKey: "sk-ant-admin01-a"))
        XCTAssertEqual(poll.published, [start.polled], "said before the wait")
        dialog.signal()
        await poll.request?.value
    }
}
