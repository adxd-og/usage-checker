import XCTest
@testable import Omelette

/// models.dev answering 200 with `body`, whatever is asked: no test here opens a connection.
private final class ModelsDevAnswerStub: URLProtocol {
    nonisolated(unsafe) static var body = Data()

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let response = HTTPURLResponse(
            url: request.url!, statusCode: 200, httpVersion: "HTTP/1.1",
            headerFields: ["Content-Type": "application/json"]
        )!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Self.body)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

/// Spec 2026-12-23 backlog closure § P5, item 7: the models.dev answer is read through a bound of
/// 32 MiB, and past it the fetch fails as any failed fetch does: the old table stays, and the next
/// try is a quarter of an hour later.
final class ModelsDevAnswerBoundTests: XCTestCase {
    private var directory: URL!
    private var session: URLSession!
    /// 2026-09-06 12:00 UTC.
    private let t0 = Date(timeIntervalSince1970: 1_788_696_000)
    private var cacheURL: URL { directory.appendingPathComponent("models-dev-pricing.json") }

    /// One model at $2 of input, as models.dev writes a row.
    private let answer = Data(
        #"{"openai":{"models":{"gpt-5.6":{"cost":{"input":2,"output":16,"cache_read":0.2,"cache_write":2.5}}}}}"#.utf8
    )

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("ModelsDevAnswerBoundTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [ModelsDevAnswerStub.self]
        session = URLSession(configuration: configuration)
        ModelPricing.updateDynamic([:])
        MistralModelPricing.update([:])
    }

    override func tearDownWithError() throws {
        session.invalidateAndCancel()
        ModelsDevAnswerStub.body = Data()
        try? FileManager.default.removeItem(at: directory)
        ModelPricing.updateDynamic([:])
        MistralModelPricing.update([:])
    }

    /// How many bytes were asked for.
    private final class Asked {
        var count = 0
    }

    /// `count` spaces, one at a time.
    private struct Spaces: AsyncSequence, AsyncIteratorProtocol {
        typealias Element = UInt8
        let count: Int
        let asked: Asked
        var given = 0

        mutating func next() async -> UInt8? {
            guard given < count else { return nil }
            given += 1
            asked.count += 1
            return 0x20
        }

        func makeAsyncIterator() -> Spaces { self }
    }

    func testTheBoundIsThirtyTwoMebibytes() {
        XCTAssertEqual(ModelsDevPricing.maximumAnswerBytes, 33_554_432)
    }

    func testAnAnswerOfExactlyTheBoundIsReadWhole() async throws {
        let data = try await ModelsDevPricing.bounded(Spaces(count: 64, asked: Asked()), limit: 64)
        XCTAssertEqual(data, Data(repeating: 0x20, count: 64))
        let empty = try await ModelsDevPricing.bounded(Spaces(count: 0, asked: Asked()), limit: 64)
        XCTAssertTrue(empty.isEmpty)
    }

    func testReadingStopsAtTheFirstByteOverTheBound() async {
        let asked = Asked()
        do {
            _ = try await ModelsDevPricing.bounded(Spaces(count: 10_000, asked: asked), limit: 64)
            XCTFail("an answer over the bound must not be returned")
        } catch {
            XCTAssertEqual((error as? URLError)?.code, .dataLengthExceedsMaximum)
        }
        XCTAssertEqual(asked.count, 65, "the byte that proves it is too long, and none after it")
    }

    func testAnAnswerWithinTheBoundIsParsed() async throws {
        ModelsDevAnswerStub.body = answer
        let table = try await ModelsDevPricing.fetchLive(session: session, limit: answer.count)
        XCTAssertEqual(table.prices["gpt-5.6"]?.inputPerM, 2)
        XCTAssertEqual(table.prices["gpt-5.6"]?.outputPerM, 16)
    }

    func testAnAnswerOverTheBoundIsAFailedFetchAndTheOldTableStays() async {
        let old = ModelPrice(
            inputPerM: 1.25, outputPerM: 10, cacheReadPerM: 0.125, cacheCreate5mPerM: 1.5625, cacheCreate1hPerM: 2.5
        )
        ModelsDevPricing.writeCache(
            ModelsDevPricing.Cache(fetchedAt: t0.addingTimeInterval(-25 * 3600), prices: ["gpt-5.6": old]), to: cacheURL
        )
        let stubbed: URLSession = session
        let refresher = ModelsDevRefresher(cacheURL: cacheURL, fetchTable: {
            try await ModelsDevPricing.fetchLive(session: stubbed, limit: 4_096)
        })

        // The same JSON with spaces after it: it would parse, had it been read.
        ModelsDevAnswerStub.body = answer + Data(repeating: 0x20, count: 4_096)
        await refresher.refreshIfStale(now: t0)
        XCTAssertEqual(ModelPricing.dynamicLookup(for: "gpt-5.6")?.inputPerM, 1.25, "the table on disk stays live")

        ModelsDevAnswerStub.body = answer
        await refresher.refreshIfStale(now: t0.addingTimeInterval(ModelsDevPricing.retryAfterFailure - 1))
        XCTAssertEqual(ModelPricing.dynamicLookup(for: "gpt-5.6")?.inputPerM, 1.25, "not asked again before a quarter of an hour")
        await refresher.refreshIfStale(now: t0.addingTimeInterval(ModelsDevPricing.retryAfterFailure))
        XCTAssertEqual(ModelPricing.dynamicLookup(for: "gpt-5.6")?.inputPerM, 2)
    }
}
