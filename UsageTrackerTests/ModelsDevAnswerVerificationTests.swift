import XCTest
@testable import Omelette

/// models.dev answering as the test scripts it, every request, with no connection opened.
private final class ScriptedModelsDev: URLProtocol, @unchecked Sendable {
    struct Script: Sendable {
        var status = 200
        var body = Data()
        /// Sends `body` again and again and never finishes, until stopped or after 2 000 sends.
        var endless = false
    }

    nonisolated(unsafe) static var script = Script()
    nonisolated(unsafe) static var onStop: (@Sendable () -> Void)?

    private let lock = NSLock()
    private var stopped = false

    private var isStopped: Bool {
        lock.lock()
        defer { lock.unlock() }
        return stopped
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let script = Self.script
        let response = HTTPURLResponse(
            url: request.url!, statusCode: script.status, httpVersion: "HTTP/1.1",
            headerFields: ["Content-Type": "application/json"]
        )!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        guard script.endless else {
            client?.urlProtocol(self, didLoad: script.body)
            client?.urlProtocolDidFinishLoading(self)
            return
        }
        Thread { [self] in
            for _ in 0..<2_000 {
                if isStopped { return }
                client?.urlProtocol(self, didLoad: script.body)
                Thread.sleep(forTimeInterval: 0.002)
            }
        }.start()
    }

    override func stopLoading() {
        lock.lock()
        stopped = true
        lock.unlock()
        Self.onStop?()
    }
}

/// Spec 2026-12-23 backlog closure § P5, item 7 (and item 11's deletion): the real 32 MiB, a
/// body that never ends, and answers that are not a price list. None of them may write this
/// version's file or delete the older copy that is still the only one.
final class ModelsDevAnswerVerificationTests: XCTestCase {
    private var directory: URL!
    private var session: URLSession!
    /// 2026-09-06 12:00 UTC.
    private let t0 = Date(timeIntervalSince1970: 1_788_696_000)

    private let answer = Data(
        #"{"openai":{"models":{"gpt-5.6":{"cost":{"input":2,"output":16,"cache_read":0.2,"cache_write":2.5}}}}}"#.utf8
    )

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("ModelsDevAnswerVerificationTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [ScriptedModelsDev.self]
        session = URLSession(configuration: configuration)
        ModelPricing.updateDynamic([:])
        MistralModelPricing.update([:])
    }

    override func tearDownWithError() throws {
        session.invalidateAndCancel()
        ScriptedModelsDev.script = ScriptedModelsDev.Script()
        ScriptedModelsDev.onStop = nil
        try? FileManager.default.removeItem(at: directory)
        ModelPricing.updateDynamic([:])
        MistralModelPricing.update([:])
    }

    private func assertOverTheBound(_ limit: Int? = nil, _ message: String, line: UInt = #line) async {
        do {
            if let limit {
                _ = try await ModelsDevPricing.fetchLive(session: session, limit: limit)
            } else {
                _ = try await ModelsDevPricing.fetchLive(session: session)
            }
            XCTFail("an answer over the bound must not be returned: \(message)", line: line)
        } catch {
            XCTAssertEqual((error as? URLError)?.code, .dataLengthExceedsMaximum, "\(message): \(error)", line: line)
        }
    }

    func testAnAnswerOfExactlyThirtyTwoMebibytesIsReadAndOneByteMoreIsNot() async throws {
        var body = answer + Data(repeating: 0x20, count: 33_554_432 - answer.count)
        ScriptedModelsDev.script.body = body
        let table = try await ModelsDevPricing.fetchLive(session: session)
        XCTAssertEqual(table.prices["gpt-5.6"]?.inputPerM, 2, "the app's own limit, not one a test passes")

        body.append(0x20)
        ScriptedModelsDev.script.body = body
        await assertOverTheBound(nil, "32 MiB and one byte")
    }

    func testABodyThatNeverEndsIsAFailedFetchAndItsDownloadIsStopped() async {
        ScriptedModelsDev.script = ScriptedModelsDev.Script(
            body: Data(repeating: 0x20, count: 64 * 1024), endless: true
        )
        let stopped = expectation(description: "the download is stopped")
        stopped.assertForOverFulfill = false
        ScriptedModelsDev.onStop = { stopped.fulfill() }
        await assertOverTheBound(1 << 20, "an endless body")
        await fulfillment(of: [stopped], timeout: 3)
    }

    func testAnAnswerThatIsNoPriceListWritesNothingAndKeepsTheOlderCopy() async throws {
        // The file as the previous version wrote it: no Mistral key.
        let older = directory.appendingPathComponent("models-dev-pricing-v3.json")
        try Data(
            (#"{"fetchedAt":"2026-09-06T11:00:00Z","prices":{"gpt-5.6":{"inputPerM":3,"outputPerM":10,"#
                + #""cacheReadPerM":0.5,"cacheCreate5mPerM":1,"cacheCreate1hPerM":1.6}}}"#).utf8
        ).write(to: older)
        let current = directory.appendingPathComponent("models-dev-pricing-v4.json")
        let stubbed: URLSession = session
        let refresher = ModelsDevRefresher(cacheURL: current, fetchTable: {
            try await ModelsDevPricing.fetchLive(session: stubbed)
        })
        let mistralOnly = #"{"mistral":{"models":{"mistral-medium-3":{"cost":{"input":0.4,"output":2}}}}}"#
        let answers: [(status: Int, body: String)] = [
            (200, ""),
            (200, "<!DOCTYPE html><html></html>"),
            (200, "[]"),
            (200, #""prices""#),
            (200, "{}"),
            (200, #"{"openai":{"models":{}}}"#),
            (200, #"{"openai":["gpt-5.6"]}"#),
            (200, #"{"openai":{"models":{"gpt-5.6":{"cost":null}}}}"#),
            (200, mistralOnly),
            (500, String(decoding: answer, as: UTF8.self)),
            (404, String(decoding: answer, as: UTF8.self)),
        ]

        var now = t0
        for (status, body) in answers {
            ScriptedModelsDev.script = ScriptedModelsDev.Script(status: status, body: Data(body.utf8))
            await refresher.refreshIfStale(now: now)
            XCTAssertEqual(ModelPricing.dynamicLookup(for: "gpt-5.6")?.inputPerM, 3, "\(status) \(body)")
            XCTAssertTrue(ModelPricing.lookup(for: "gpt-5.6").isFallback, "still provisional: \(status) \(body)")
            XCTAssertFalse(FileManager.default.fileExists(atPath: current.path), "\(status) \(body)")
            XCTAssertTrue(FileManager.default.fileExists(atPath: older.path), "\(status) \(body)")
            now = now.addingTimeInterval(ModelsDevPricing.retryAfterFailure)
        }

        ScriptedModelsDev.script = ScriptedModelsDev.Script(body: answer)
        await refresher.refreshIfStale(now: now)
        XCTAssertEqual(ModelPricing.dynamicLookup(for: "gpt-5.6")?.inputPerM, 2)
        XCTAssertFalse(ModelPricing.lookup(for: "gpt-5.6").isFallback)
        XCTAssertTrue(FileManager.default.fileExists(atPath: current.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: older.path))
    }
}
