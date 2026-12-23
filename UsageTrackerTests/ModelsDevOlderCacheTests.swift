import XCTest
@testable import Omelette

/// Spec 2026-12-23 backlog closure § P5, item 11: an update that raises the pricing cache's version
/// finds no file of its own. The newest older version's copy then prices at once, as an expired
/// one (the fetch still happens) and provisionally (what it prices is priced again at the
/// answer), and only while this run has had no table of its own version. A copy of a higher
/// version is left alone. Every file is in a temp folder and every answer is scripted.
final class ModelsDevOlderCacheTests: XCTestCase {
    private var directory: URL!
    /// 2026-09-06 12:00 UTC.
    private let t0 = Date(timeIntervalSince1970: 1_788_696_000)
    private var v4: URL { file("models-dev-pricing-v4.json") }

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("ModelsDevOlderCacheTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        ModelPricing.updateDynamic([:])
        MistralModelPricing.update([:])
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
        ModelPricing.updateDynamic([:])
        MistralModelPricing.update([:])
    }

    // MARK: - Helpers

    /// models.dev, scripted: one answer per call, in order, then no network.
    private final class Network: @unchecked Sendable {
        private let lock = NSLock()
        private var answers: [ModelsDevPricing.Table?]
        private var count = 0

        init(_ answers: [ModelsDevPricing.Table?] = []) {
            self.answers = answers
        }

        var calls: Int {
            lock.lock()
            defer { lock.unlock() }
            return count
        }

        func answer() throws -> ModelsDevPricing.Table {
            lock.lock()
            defer { lock.unlock() }
            count += 1
            guard !answers.isEmpty, let table = answers.removeFirst() else {
                throw URLError(.notConnectedToInternet)
            }
            return table
        }
    }

    private func file(_ name: String) -> URL { directory.appendingPathComponent(name) }

    /// Rates told apart by their input: each copy here has its own.
    private func price(_ input: Double) -> ModelPrice {
        ModelPrice(inputPerM: input, outputPerM: 10, cacheReadPerM: 0.5, cacheCreate5mPerM: 1, cacheCreate1hPerM: 1.6)
    }

    private func table(_ input: Double, mistral: [String: MistralModelPricing.Model] = [:]) -> ModelsDevPricing.Table {
        ModelsDevPricing.Table(prices: ["gpt-5.6": price(input)], mistral: mistral)
    }

    /// A copy on disk. Without `mistral` the key is not in the file, as in v3's.
    private func write(
        _ name: String, input: Double, hoursAgo: Double = 1, mistral: [String: MistralModelPricing.Model]? = nil
    ) {
        ModelsDevPricing.writeCache(
            ModelsDevPricing.Cache(
                fetchedAt: t0.addingTimeInterval(-hoursAgo * 3600), prices: ["gpt-5.6": price(input)], mistral: mistral
            ),
            to: file(name)
        )
    }

    private var liveInput: Double? { ModelPricing.dynamicLookup(for: "gpt-5.6")?.inputPerM }
    /// Whether a turn priced now would be marked to be priced again. It says something about the
    /// live table only while that names the model, so `liveInput` is asserted beside it.
    private var isProvisional: Bool { ModelPricing.lookup(for: "gpt-5.6").isFallback }

    private func refresher(_ cacheURL: URL, _ network: Network) -> ModelsDevRefresher {
        ModelsDevRefresher(cacheURL: cacheURL, fetchTable: { try network.answer() })
    }

    // MARK: - An older copy prices

    func testAFileNameGivesItsVersionAndAnyOtherNameNone() {
        let cases: [(name: String, version: Int?)] = [
            ("models-dev-pricing-v2.json", 2),
            ("models-dev-pricing-v11.json", 11),
            ("models-dev-pricing.json", nil),
            ("models-dev-pricing-v.json", nil),
            ("models-dev-pricing-v0.json", nil),
            ("models-dev-pricing-v04.json", nil),
            ("models-dev-pricing-v+4.json", nil),
            ("models-dev-pricing-v-4.json", nil),
            ("models-dev-pricing-v4b.json", nil),
            ("models-dev-pricing-v4.json.tmp", nil),
            ("old-models-dev-pricing-v3.json", nil),
            ("cost-cache-claude-v1.json", nil),
        ]
        for (name, version) in cases {
            XCTAssertEqual(ModelsDevPricing.cacheVersion(ofFileNamed: name), version, name)
        }
        XCTAssertNotNil(
            ModelsDevPricing.cacheVersion(ofFileNamed: ModelsDevPricing.cacheFileName),
            "a renamed cache file would lose its older copies without a word"
        )
    }

    func testAfterAnUpdateTheLastVersionsPricesAreLiveAndModelsDevIsStillAsked() async {
        write("models-dev-pricing-v3.json", input: 3, hoursAgo: 1)
        let network = Network([nil, table(9)])
        let updated = refresher(v4, network)

        await updated.refreshIfStale(now: t0)
        XCTAssertEqual(liveInput, 3, "offline, and the turns are priced")
        XCTAssertTrue(isProvisional, "and priced again once this version has a table")
        XCTAssertEqual(network.calls, 1, "an older version's copy counts as expired, an hour old or not")

        await updated.refreshIfStale(now: t0.addingTimeInterval(ModelsDevPricing.retryAfterFailure))
        XCTAssertEqual(network.calls, 2)
        XCTAssertEqual(liveInput, 9)
        XCTAssertFalse(isProvisional)
        XCTAssertEqual(ModelsDevPricing.readCache(at: v4)?.prices["gpt-5.6"]?.inputPerM, 9)
    }

    func testTheNewestIsTheHighestNumberNotTheLastSpelling() async {
        write("models-dev-pricing-v9.json", input: 9)
        write("models-dev-pricing-v10.json", input: 10)
        await refresher(file("models-dev-pricing-v11.json"), Network()).refreshIfStale(now: t0)
        XCTAssertEqual(liveInput, 10)
    }

    func testACopyThatDoesNotOpenGivesWayToTheOneBeforeIt() async throws {
        write("models-dev-pricing-v2.json", input: 2)
        try Data(#"{"fetchedAt":"2026-09-"#.utf8).write(to: file("models-dev-pricing-v3.json"))
        await refresher(v4, Network()).refreshIfStale(now: t0)
        XCTAssertEqual(liveInput, 2)
    }

    func testACopyOfAHigherVersionIsNotRead() async {
        write("models-dev-pricing-v5.json", input: 5)
        await refresher(v4, Network()).refreshIfStale(now: t0)
        XCTAssertNil(liveInput, "a version this build does not know may mean something else by its numbers")
    }

    func testTheCurrentCopyWinsOverAnOlderOneEvenWhenItIsStale() async {
        write("models-dev-pricing-v3.json", input: 3, hoursAgo: 1)
        write("models-dev-pricing-v4.json", input: 4, hoursAgo: 25)
        await refresher(v4, Network()).refreshIfStale(now: t0)
        XCTAssertEqual(liveInput, 4)
        XCTAssertFalse(isProvisional, "a stale file of this version is still this version's")
    }

    func testAnOlderCopysRatesPassTheSameGuard() async {
        write("models-dev-pricing-v3.json", input: 1_000_000_000)
        await refresher(v4, Network()).refreshIfStale(now: t0)
        XCTAssertNil(liveInput, "a rate nobody would charge prices nothing, whichever file it is in")
    }

    func testAFileWithoutAVersionHasNoOlderCopies() async {
        write("models-dev-pricing-v3.json", input: 3)
        let unversioned = file("models-dev-pricing.json")
        XCTAssertEqual(ModelsDevPricing.olderCaches(than: unversioned), [])
        await refresher(unversioned, Network()).refreshIfStale(now: t0)
        XCTAssertNil(liveInput)
    }

    func testAnOlderCopysMistralRowsPriceThisRunAndAreNeverWrittenAsThisVersions() async throws {
        let older = ["mistral-medium-3": MistralModelPricing.Model(price: price(0.4), name: "Mistral Medium 3")]
        let newer = ["mistral-medium-3": MistralModelPricing.Model(price: price(0.5), name: "Mistral Medium 3")]
        write("models-dev-pricing-v4.json", input: 4, mistral: older)
        let v5 = file("models-dev-pricing-v5.json")
        let running = refresher(v5, Network([table(9), table(10), table(11, mistral: newer)]))

        await running.refreshIfStale(now: t0)
        XCTAssertEqual(liveInput, 9)
        XCTAssertEqual(MistralModelPricing.current, older, "the answer has no such family: vibe's sessions keep a price")
        let first = try XCTUnwrap(ModelsDevPricing.readCache(at: v5))
        XCTAssertEqual(first.prices["gpt-5.6"]?.inputPerM, 9)
        XCTAssertTrue((first.mistral ?? [:]).isEmpty, "rows read under v4's rules are not v5's")

        // A day later this version's file is read first, and it holds no family.
        await running.refreshIfStale(now: t0.addingTimeInterval(ModelsDevPricing.maxCacheAge))
        XCTAssertEqual(liveInput, 10)
        XCTAssertEqual(MistralModelPricing.current, older)
        let second = try XCTUnwrap(ModelsDevPricing.readCache(at: v5))
        XCTAssertTrue((second.mistral ?? [:]).isEmpty)

        await running.refreshIfStale(now: t0.addingTimeInterval(2 * ModelsDevPricing.maxCacheAge))
        XCTAssertEqual(MistralModelPricing.current, newer, "the family is back")
        XCTAssertEqual(ModelsDevPricing.readCache(at: v5)?.mistral, newer)
    }

    func testAnOlderCopyNeverReplacesATableFetchedInThisRun() async throws {
        write("models-dev-pricing-v3.json", input: 3)
        // Something that is not a file sits at the cache's path, so nothing can be written there.
        try FileManager.default.createDirectory(at: v4.appendingPathComponent("in the way"), withIntermediateDirectories: true)
        let network = Network([table(9)])
        let running = refresher(v4, network)
        await running.refreshIfStale(now: t0)
        XCTAssertEqual(liveInput, 9)
        await running.refreshIfStale(now: t0.addingTimeInterval(ModelsDevPricing.maxCacheAge))
        XCTAssertEqual(network.calls, 2)
        XCTAssertEqual(liveInput, 9, "a day later and offline: what models.dev said yesterday is newer than v3")
    }

    func testAFileOfThisVersionThatStopsOpeningLeavesItsPricesInMemory() async throws {
        write("models-dev-pricing-v3.json", input: 3, hoursAgo: 48)
        write("models-dev-pricing-v4.json", input: 4, hoursAgo: 1)
        let network = Network()
        let running = refresher(v4, network)
        await running.refreshIfStale(now: t0)
        XCTAssertEqual(liveInput, 4)
        XCTAssertEqual(network.calls, 0, "a fresh file: nothing is asked, and v3 stays beside it")

        try Data(#"{"fetchedAt":"2026-09-"#.utf8).write(to: v4)
        await running.refreshIfStale(now: t0.addingTimeInterval(ModelsDevPricing.maxCacheAge))
        XCTAssertEqual(network.calls, 1)
        XCTAssertEqual(liveInput, 4, "a day later and offline: what v4 said this morning is newer than v3")
        XCTAssertFalse(isProvisional)
    }

    // MARK: - The older copies go

    private func namesInTheFolder() throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: directory.path).sorted()
    }

    func testAGoodAnswerRemovesTheOlderVersionsFilesAndNothingElse() async throws {
        write("models-dev-pricing-v2.json", input: 2)
        write("models-dev-pricing-v3.json", input: 3)
        write("models-dev-pricing-v5.json", input: 5)
        write("models-dev-pricing.json", input: 1)
        try Data("{}".utf8).write(to: file("cost-cache-claude-v1.json"))
        let newer = try Data(contentsOf: file("models-dev-pricing-v5.json"))

        await refresher(v4, Network([table(9)])).refreshIfStale(now: t0)

        XCTAssertEqual(try namesInTheFolder(), [
            "cost-cache-claude-v1.json", "models-dev-pricing-v4.json",
            "models-dev-pricing-v5.json", "models-dev-pricing.json",
        ])
        XCTAssertEqual(try Data(contentsOf: file("models-dev-pricing-v5.json")), newer)
    }

    func testAFailedFetchRemovesNothing() async throws {
        write("models-dev-pricing-v2.json", input: 2)
        write("models-dev-pricing-v3.json", input: 3)
        await refresher(v4, Network()).refreshIfStale(now: t0)
        XCTAssertEqual(try namesInTheFolder(), ["models-dev-pricing-v2.json", "models-dev-pricing-v3.json"])
    }

    func testTheOlderCopiesStayWhenTheNewOneCouldNotBeWritten() async throws {
        write("models-dev-pricing-v3.json", input: 3)
        try FileManager.default.createDirectory(at: v4.appendingPathComponent("in the way"), withIntermediateDirectories: true)
        await refresher(v4, Network([table(9)])).refreshIfStale(now: t0)
        XCTAssertEqual(liveInput, 9)
        XCTAssertNotNil(
            ModelsDevPricing.readCache(at: file("models-dev-pricing-v3.json")),
            "it is still the only copy the next launch can price from"
        )
    }
}
