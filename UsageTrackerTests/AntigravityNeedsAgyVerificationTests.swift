import CodexBarCore
import XCTest
@testable import Omelette

/// Verifier tests for the evidence behind "Needs agy" (spec 2026-12-23-backlog-closure § P7,
/// "\"Needs agy\" only on evidence"; plan amendments A3 and A5). agy is a closure and its
/// lookup another: nothing is started and nothing is looked for on this Mac. Time is a fixed
/// epoch, and `settleAgyRun()` lets a run finish before the next poll.
final class AntigravityNeedsAgyVerificationTests: XCTestCase {
    private let t0 = AgyUsageFixture.readAt

    /// What the closures share with the test, which touches it only between polls, after
    /// `settleAgyRun()`.
    private final class Box: @unchecked Sendable {
        var runs = 0
        var installed = true
    }

    /// Antigravity 2.34 or later, open: the probe finds its server without a token, and the
    /// web API has no sign-in.
    private func openProvider(
        _ box: Box, agy: @escaping @Sendable (_ run: Int) throws -> Data
    ) -> AntigravityProvider {
        AntigravityProvider(
            localFetch: { throw AntigravityStatusProbeError.missingCSRFToken },
            remoteFetch: { throw AntigravityRemoteFetchError.notLoggedIn },
            agyFetch: {
                box.runs += 1
                return try agy(box.runs)
            },
            agyIsInstalled: { box.installed }
        )
    }

    /// One poll at `offset`, with the run it started, if any, over when it returns.
    private func poll(_ provider: AntigravityProvider, at offset: TimeInterval) async -> ServiceSnapshot {
        let snapshot = await provider.fetch(now: t0.addingTimeInterval(offset))
        await provider.settleAgyRun()
        return snapshot
    }

    /// "Needs agy" is not the end of the road: the runs go on, the one that reads brings the
    /// numbers back, and it clears the count, so two more empty runs are needed to say it
    /// again.
    func testAnAgyThatReadsAfterNeedsAgyBringsTheNumbersBackAndClearsTheCount() async {
        let box = Box()
        let output = AgyUsageFixture.proOutput
        let provider = openProvider(box) { run in
            if run == 3 { return output }
            throw AgyUsageError.timedOut
        }

        _ = await poll(provider, at: 0) // run 1, empty
        _ = await poll(provider, at: 281) // run 2, empty
        let needsAgy = await poll(provider, at: 562) // run 3, which reads
        XCTAssertEqual(needsAgy.state, .unavailable)
        XCTAssertEqual(needsAgy.stateMessage, AntigravityProvider.agyNoReadingMessage)

        let back = await poll(provider, at: 608)
        XCTAssertEqual(box.runs, 3, "the poll that said Needs agy still started its run")
        XCTAssertEqual(back.state, .ok)
        XCTAssertNil(back.stateMessage)
        XCTAssertEqual(back.buckets, AgyUsageFixture.proBuckets)

        // The reading, stamped 562, is over fifteen minutes old: runs 4 and 5 are empty.
        let afterOne = [await poll(provider, at: 1500), await poll(provider, at: 1546)]
        XCTAssertEqual(afterOne.map(\.state), [.notRunning, .notRunning], "one empty run since the reading")
        _ = await poll(provider, at: 1781) // run 5
        let afterTwo = await poll(provider, at: 1827)
        XCTAssertEqual(box.runs, 5)
        XCTAssertEqual(afterTwo.state, .unavailable)
        XCTAssertEqual(afterTwo.stateMessage, AntigravityProvider.agyNoReadingMessage)
    }

    /// An agy that is removed is "install it" at the next quiet poll. One that comes back is
    /// an agy the last lookup did not find: it is run at once, however recently a run
    /// started, and what ran empty before it was removed no longer counts.
    func testAnAgyThatIsRemovedAndComesBackStartsOverAtOnce() async {
        let box = Box()
        let provider = openProvider(box) { _ in throw AgyUsageError.timedOut }

        _ = await poll(provider, at: 0) // run 1, empty
        _ = await poll(provider, at: 281) // run 2, empty
        let found = await poll(provider, at: 300)
        XCTAssertEqual(found.stateMessage, AntigravityProvider.agyNoReadingMessage)

        box.installed = false
        let removed = await poll(provider, at: 310)
        XCTAssertEqual(removed.state, .unavailable, "at once, no run needed")
        XCTAssertEqual(removed.stateMessage, AntigravityProvider.agyMissingMessage)
        XCTAssertEqual(box.runs, 2, "29 s after the last start no run is due")

        box.installed = true
        let back = await poll(provider, at: 320)
        XCTAssertEqual(back.state, .notRunning, "nothing speaks against this agy yet")
        XCTAssertEqual(back.stateMessage, "Antigravity isn't running")
        XCTAssertEqual(box.runs, 3, "its first run started at once")
        let afterItsFirstRun = await poll(provider, at: 330)
        XCTAssertEqual(afterItsFirstRun.state, .notRunning, "one empty run of the new one")
    }
}
