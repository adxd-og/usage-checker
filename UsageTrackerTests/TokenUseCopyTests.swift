import XCTest
@testable import Omelette

/// The words of Insights' "Where the tokens went": spec
/// `docs/superpowers/specs/2026-12-23-features-4.5.md` § F3. A share per line, the dollars or
/// the count beside it, no advice, and a caption that says what the shares are of.
final class TokenUseCopyTests: XCTestCase {
    private let us = Locale(identifier: "en_US")
    private let claude = TokenUse(
        total: 25_000, subAgents: 17_903.4, rebuilds: CacheRebuilds(cost: 1_717, count: 418), largeContext: 962
    )
    private let codex = TokenUse(total: 200, subAgents: 0, rebuilds: nil, largeContext: 0.6)

    func testEachLineHasItsNameItsShareAndItsDollarsOrItsCount() {
        XCTAssertEqual(TokenUseCopy.rows(claude, locale: us), [
            TokenUseRow(title: "Sub-agents", share: "72%", detail: "$17,903.40"),
            TokenUseRow(title: "Rebuilding the cache after a break", share: "7%", detail: "418 times"),
            TokenUseRow(title: "Re-reading context above 200k tokens", share: "4%", detail: nil),
        ])
    }

    func testAProviderWhoseLogCarriesNoCacheWriteHasNoLineForRebuilds() {
        XCTAssertEqual(TokenUseCopy.rows(codex, locale: us), [
            TokenUseRow(title: "Sub-agents", share: "0%", detail: "$0.00"),
            TokenUseRow(title: "Re-reading context above 200k tokens", share: "0%", detail: nil),
        ])
    }

    func testVoiceOverReadsALineAsOneSentence() {
        XCTAssertEqual(TokenUseCopy.rows(claude, locale: us).map(\.spoken), [
            "Sub-agents: 72%, $17,903.40",
            "Rebuilding the cache after a break: 7%, 418 times",
            "Re-reading context above 200k tokens: 4%",
        ])
    }

    func testRebuildsAreCountedInTimes() {
        XCTAssertEqual(
            [0, 1, 2, 1_418].map { TokenUseCopy.times($0, locale: us) },
            ["0 times", "1 time", "2 times", "1,418 times"]
        )
    }

    func testTheCardSaysWhatItsSharesAreOf() {
        XCTAssertEqual(TokenUseCopy.title, "Where the tokens went")
        XCTAssertEqual(TokenUseCopy.period, "last 30 days")
        XCTAssertEqual(
            TokenUseCopy.caption,
            "Shares of what the last 30 days cost at API list prices. The lines overlap and do not add up to 100%."
        )
    }
}
