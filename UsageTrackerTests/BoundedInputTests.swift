import XCTest
@testable import Omelette

/// What one read of a pipe keeps, and that it reads the pipe to its end whatever it keeps
/// (spec 2026-12-23 backlog closure § P4, item 2). The pipe is a closure here; the real one is
/// in `OmeletteCLIEndToEndTests`.
final class BoundedInputTests: XCTestCase {
    /// Hands out its chunks in order, then empty data, as a pipe does once it is closed.
    private final class Source {
        private var chunks: [Data]
        private(set) var calls = 0

        init(_ chunks: [String]) { self.chunks = chunks.map { Data($0.utf8) } }

        func next() -> Data {
            calls += 1
            return chunks.isEmpty ? Data() : chunks.removeFirst()
        }
    }

    func testInputUpToTheLimitIsKeptWholeAndInOrder() {
        let source = Source(["abc", "de", "fgh"])

        XCTAssertEqual(BoundedInput.read(limit: 8, next: source.next), Data("abcdefgh".utf8))
        XCTAssertEqual(source.calls, 4, "three chunks and the empty one that ends them")
    }

    func testOneByteOverTheLimitIsNoInputAndTheRestIsStillRead() {
        let source = Source(["abcdefgh", "i", "jkl", "m"])

        XCTAssertNil(BoundedInput.read(limit: 8, next: source.next))
        XCTAssertEqual(source.calls, 5, "four chunks and the empty one that ends them")
    }

    func testAFirstChunkLargerThanTheLimitIsNoInput() {
        let source = Source(["abcdefghi"])

        XCTAssertNil(BoundedInput.read(limit: 8, next: source.next))
        XCTAssertEqual(source.calls, 2)
    }

    /// The chunk that did not fit is not skipped over: a later one that would fit again
    /// must not turn a payload with a hole in it into an answer.
    func testAnOverflowStaysAnOverflowWhenALaterChunkWouldFit() {
        let source = Source(["abc", "de", "f"])

        XCTAssertNil(BoundedInput.read(limit: 4, next: source.next))
        XCTAssertEqual(source.calls, 4)
    }

    func testAnInputWithNothingInItIsEmptyNotAbsent() {
        let source = Source([])

        XCTAssertEqual(BoundedInput.read(limit: 8, next: source.next), Data())
        XCTAssertEqual(source.calls, 1)
    }

    func testTheStatusLineKeepsAtMostOneMebibyte() {
        XCTAssertEqual(BoundedInput.statusLinePayloadLimit, 1_048_576)
    }

    /// A writer that never stops is read for 64 MiB in all and no more. This one gives up at
    /// twice that, so a reader with no such bound fails here instead of never returning.
    func testAnInputThatNeverEndsIsReadForSixtyFourMebibytes() {
        let chunk = Data(count: 1024 * 1024)
        var handedOut = 0

        let read = BoundedInput.read(limit: BoundedInput.statusLinePayloadLimit, next: {
            guard handedOut < 128 * chunk.count else { return Data() }
            handedOut += chunk.count
            return chunk
        })

        XCTAssertNil(read)
        XCTAssertEqual(handedOut, 67_108_864)
    }
}
