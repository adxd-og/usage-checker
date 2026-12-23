import XCTest
@testable import Omelette

/// The vocabulary every provider's aggregator and every token view speaks. The
/// arithmetic here is the whole contract: five disjoint buckets, thinking as a subset
/// of output, and dollars that only add up when both sides actually carry them.
final class TokenBreakdownTests: XCTestCase {
    private let sample = TokenBreakdown(
        input: 1_000_000, output: 100_000, cacheRead: 2_000_000,
        cacheWrite5m: 300_000, cacheWrite1h: 40_000, thinking: 25_000
    )

    func testTotalSumsTheFiveBucketsAndExcludesThinking() {
        XCTAssertEqual(sample.total, 3_440_000)
        XCTAssertEqual(sample.thinking, 25_000, "thinking rides along; it is never added in")
    }

    func testCacheWriteIsTheTwoTTLsTogether() {
        XCTAssertEqual(sample.cacheWrite, 340_000)
    }

    func testCacheHitShareIsCacheReadOverAllInputSideTokens() throws {
        // 2_000_000 of (1_000_000 + 2_000_000 + 340_000) input-side tokens.
        let share = try XCTUnwrap(sample.cacheHitShare)
        XCTAssertEqual(share, 2_000_000.0 / 3_340_000.0, accuracy: 1e-12)
    }

    func testCacheHitShareIsNilWithoutAnyInputSideTokens() {
        XCTAssertNil(TokenBreakdown.zero.cacheHitShare)
        XCTAssertNil(TokenBreakdown(output: 5_000).cacheHitShare, "output alone is not context")
    }

    func testAdditionIsBucketWise() {
        let sum = sample + sample
        XCTAssertEqual(sum.input, 2_000_000)
        XCTAssertEqual(sum.output, 200_000)
        XCTAssertEqual(sum.cacheRead, 4_000_000)
        XCTAssertEqual(sum.cacheWrite5m, 600_000)
        XCTAssertEqual(sum.cacheWrite1h, 80_000)
        XCTAssertEqual(sum.thinking, 50_000)
        XCTAssertEqual(sum.total, 6_880_000)
    }

    func testPlusEqualsMatchesPlus() {
        var acc = TokenBreakdown.zero
        acc += sample
        acc += sample
        XCTAssertEqual(acc, sample + sample)
    }

    func testCostAddsOnlyWhenBothSidesCarryOne() throws {
        let priced = sample.priced(model: "claude-sonnet-4-5")
        let unpriced = sample // Grok's shape: tokens, no per-category dollars
        XCTAssertNil(unpriced.cost)
        XCTAssertNil((priced + unpriced).cost, "a split we don't know must not be invented")
        XCTAssertNil((unpriced + priced).cost)
        let both = try XCTUnwrap((priced + priced).cost)
        XCTAssertEqual(both.total, (priced.cost?.total ?? 0) * 2, accuracy: 1e-9)
    }

    func testZeroIsTheIdentityIncludingForCost() {
        // Accumulators start at `.zero`; if an empty summand erased the dollars, every
        // aggregated breakdown in the app would come out unpriced.
        let priced = sample.priced(model: "claude-opus-4-5")
        XCTAssertEqual(TokenBreakdown.zero + priced, priced)
        XCTAssertEqual(priced + TokenBreakdown.zero, priced)
        var acc = TokenBreakdown.zero
        acc += priced
        XCTAssertEqual(acc.cost?.total ?? 0, priced.cost?.total ?? -1, accuracy: 1e-12)
    }

    func testPricedMatchesTheTurnCostFormula() throws {
        // The same arithmetic `CLITurn.cost` runs, bucket by bucket instead of in one
        // sum. If these ever disagree the dashboard's dollars stop adding up.
        let model = "claude-sonnet-4-5"
        let p = ModelPricing.price(for: model)
        let expected = (Double(sample.input) * p.inputPerM
            + Double(sample.output) * p.outputPerM
            + Double(sample.cacheRead) * p.cacheReadPerM
            + Double(sample.cacheWrite5m) * p.cacheCreate5mPerM
            + Double(sample.cacheWrite1h) * p.cacheCreate1hPerM) / 1_000_000.0

        let cost = try XCTUnwrap(sample.priced(model: model).cost)
        XCTAssertEqual(cost.total, expected, accuracy: 1e-9)
        XCTAssertEqual(cost.input, Double(sample.input) * p.inputPerM / 1_000_000, accuracy: 1e-9)
        XCTAssertEqual(cost.output, Double(sample.output) * p.outputPerM / 1_000_000, accuracy: 1e-9)
        XCTAssertEqual(cost.cacheRead, Double(sample.cacheRead) * p.cacheReadPerM / 1_000_000, accuracy: 1e-9)
        // One "cache write" column: the two TTLs are priced apart and shown together.
        XCTAssertEqual(
            cost.cacheWrite,
            (Double(sample.cacheWrite5m) * p.cacheCreate5mPerM
                + Double(sample.cacheWrite1h) * p.cacheCreate1hPerM) / 1_000_000,
            accuracy: 1e-9
        )
    }

    func testPricedWithAnExplicitPriceMatchesPricedByModel() throws {
        // Package 2's path: Codex looks its own rates up (models.dev can answer nil)
        // and hands them in, so the two spellings must produce the same dollars.
        let model = "claude-sonnet-4-5"
        let byModel = try XCTUnwrap(sample.priced(model: model).cost)
        let byPrice = try XCTUnwrap(sample.priced(with: ModelPricing.price(for: model)).cost)
        XCTAssertEqual(byModel, byPrice)
    }

    func testPricingLeavesTheTokensAlone() {
        let priced = sample.priced(model: "claude-sonnet-4-5")
        XCTAssertEqual(priced.total, sample.total)
        XCTAssertEqual(priced.thinking, sample.thinking)
    }

    func testCategoriesAreInDisplayOrderAndReadTheirOwnBucket() {
        XCTAssertEqual(TokenCategory.allCases, [.input, .output, .cacheRead, .cacheWrite])
        XCTAssertEqual(TokenCategory.allCases.map(\.label), ["Input", "Output", "Cache read", "Cache write"])
        XCTAssertEqual(TokenCategory.allCases.map(\.id), ["input", "output", "cacheRead", "cacheWrite"])
        XCTAssertEqual(TokenCategory.input.tokens(in: sample), 1_000_000)
        XCTAssertEqual(TokenCategory.output.tokens(in: sample), 100_000)
        XCTAssertEqual(TokenCategory.cacheRead.tokens(in: sample), 2_000_000)
        XCTAssertEqual(TokenCategory.cacheWrite.tokens(in: sample), 340_000)
    }

    func testOnlyInputNeedsATooltipAndItSaysWhatTheLabelCannot() {
        // "Input" is the label everywhere the CLIs use the word, and it is the wrong
        // word: the bucket is the *uncached* input, which is a fraction of what was
        // sent. The label stays (four columns and a legend have to fit it) and the
        // tooltip says what it actually counts.
        XCTAssertEqual(TokenCategory.input.label, "Input")
        XCTAssertEqual(TokenCategory.input.help, "Uncached input")
        for category in TokenCategory.allCases where category != .input {
            XCTAssertNil(category.help, "\(category.label) already says what it is")
        }
    }

    func testCategoryDollarsAreNilWithoutASplitAndSumToTheTotalWithOne() {
        for category in TokenCategory.allCases {
            XCTAssertNil(category.cost(in: sample), "no split, no dollars")
        }
        let priced = sample.priced(model: "claude-sonnet-4-5")
        let parts = TokenCategory.allCases.compactMap { $0.cost(in: priced) }
        XCTAssertEqual(parts.count, 4)
        XCTAssertEqual(parts.reduce(0, +), priced.cost?.total ?? 0, accuracy: 1e-9)
    }

    func testASumPastIntMaxClampsRatherThanTrapping() {
        // The counters come out of a log file. A hand-edited or corrupt one can put
        // any number in there, and a poll that traps takes the whole app with it.
        let huge = TokenBreakdown(
            input: .max, output: .max, cacheRead: .max,
            cacheWrite5m: .max, cacheWrite1h: .max, thinking: .max
        )
        let one = TokenBreakdown(input: 1, output: 1, cacheRead: 1, cacheWrite5m: 1, cacheWrite1h: 1, thinking: 1)

        let sum = huge + one

        XCTAssertEqual(sum.input, .max)
        XCTAssertEqual(sum.output, .max)
        XCTAssertEqual(sum.cacheRead, .max)
        XCTAssertEqual(sum.cacheWrite5m, .max)
        XCTAssertEqual(sum.cacheWrite1h, .max)
        XCTAssertEqual(sum.thinking, .max)
        XCTAssertEqual(sum.cacheWrite, .max, "the derived sums saturate too")
        XCTAssertEqual(sum.total, .max)
    }

    func testFormatTokens() {
        XCTAssertEqual(TokenFormat.formatTokens(0), "0")
        XCTAssertEqual(TokenFormat.formatTokens(999), "999")
        XCTAssertEqual(TokenFormat.formatTokens(1_000), "1.0k")
        XCTAssertEqual(TokenFormat.formatTokens(12_345), "12.3k")
        XCTAssertEqual(TokenFormat.formatTokens(1_500_000), "1.5M")
        XCTAssertEqual(TokenFormat.formatTokens(999_999_999), "1.0B")
        XCTAssertEqual(TokenFormat.formatTokens(2_500_000_000), "2.5B")
    }

    /// Spec 2026-12-23 UX pass § U5, S33: a count that rounds to a thousand of a unit is one of
    /// the next, never "1000.0k".
    func testATokenCountStepsUpAUnitWhereItRoundsToAThousand() {
        XCTAssertEqual(TokenFormat.formatTokens(999_949), "999.9k")
        XCTAssertEqual(TokenFormat.formatTokens(999_950), "1.0M")
        XCTAssertEqual(TokenFormat.formatTokens(999_949_999), "999.9M")
        XCTAssertEqual(TokenFormat.formatTokens(999_950_000), "1.0B")
    }

    /// Spec 2026-12-23 UX pass § U5: one rounding for every figure, a half away from zero, so the
    /// count beside an estimate reads as the estimate does.
    func testATokenCountRoundsAHalfAwayFromZero() {
        let cases: [(count: Int, text: String)] = [
            (1_249, "1.2k"), (1_250, "1.3k"), (1_251, "1.3k"), (1_350, "1.4k"), (1_450, "1.5k"),
            (1_249_999, "1.2M"), (1_250_000, "1.3M"), (1_250_001, "1.3M"), (1_350_000, "1.4M"),
            (1_249_999_999, "1.2B"), (1_250_000_000, "1.3B"), (1_250_000_001, "1.3B"), (1_350_000_000, "1.4B"),
        ]
        for one in cases {
            XCTAssertEqual(TokenFormat.formatTokens(one.count), one.text, "\(one.count)")
            XCTAssertEqual(TokenFormat.estimate(Double(one.count)), one.text, "an estimate of \(one.count)")
        }
    }

    /// What stands after Limits' "≈": whole from ten of a unit, a tenth below.
    func testAnEstimateIsNoMorePreciseThanItIs() {
        XCTAssertEqual(TokenFormat.estimate(130_000_000.4), "130M")
        XCTAssertEqual(TokenFormat.estimate(9_500_000), "9.5M")
        XCTAssertEqual(TokenFormat.estimate(9_960), "10k", "measured after rounding")
        XCTAssertEqual(TokenFormat.estimate(999_499), "999k")
        XCTAssertEqual(TokenFormat.estimate(999_500), "1.0M", "a unit up, never 1000k")
        XCTAssertEqual(TokenFormat.estimate(999.6), "1.0k")
        XCTAssertEqual(TokenFormat.estimate(412.4), "412")
        for count in [Double.infinity, .nan, 1e300] { XCTAssertEqual(TokenFormat.estimate(count), "–", "\(count)") }
    }

    func testARoundFigureDropsItsEmptyTenth() {
        XCTAssertEqual(TokenFormat.tick(200_000), "200k")
        XCTAssertEqual(TokenFormat.tick(2_500_000_000), "2.5B")
        XCTAssertEqual(TokenFormat.tick(0), "0")
    }

    func testARoundFigureRoundsAHalfAwayFromZero() {
        XCTAssertEqual(TokenFormat.tick(1_250), "1.3k")
        XCTAssertEqual(TokenFormat.tick(1_249), "1.2k")
        XCTAssertEqual(TokenFormat.tick(1_950), "2k", "a half that fills the unit drops its empty tenth")
        XCTAssertEqual(TokenFormat.tick(2_250_000), "2.3M")
        XCTAssertEqual(TokenFormat.tick(2_250_000_000), "2.3B")
        XCTAssertEqual(TokenFormat.tick(0.25), "0.3")
    }

    func testABreakdownSurvivesACodableRoundTrip() {
        // It is stored per turn and per folded day in the cost cache.
        let priced = sample.priced(model: "claude-opus-4-5")
        let data = try? JSONEncoder().encode(priced)
        let back = data.flatMap { try? JSONDecoder().decode(TokenBreakdown.self, from: $0) }
        XCTAssertEqual(back, priced)
    }
}
