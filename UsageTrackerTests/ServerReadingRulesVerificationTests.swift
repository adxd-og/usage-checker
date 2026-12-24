import XCTest
@testable import Omelette

/// Spec 2026-12-23 backlog closure § P3, The intake: the inputs `ServerReadingRulesTests` and
/// `LastKnownStoreTests` leave out. A spend limit without its own figure, the names an older
/// build stored, and a scoped model name that is short in characters and long in scalars.
final class ServerReadingRulesVerificationTests: XCTestCase {
    /// 2026-09-06 11:20:00 UTC, a Sunday.
    private let now = Date(timeIntervalSince1970: 1_788_693_600)

    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("ServerReadingRulesVerificationTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    /// Both of a spend limit's dollar figures have to be numbers: without either there is
    /// nothing to show, and `JSONEncoder` would refuse the file of every provider.
    func testASpendLimitWhoseLimitIsNoNumberIsDroppedAndTheStatusFileIsStillWritten() throws {
        for limit in [Double.infinity, -.infinity, .nan] {
            let service = ServerReadingRules.checked(
                Fixture.snapshot(
                    extraUsage: ExtraUsage(isEnabled: true, monthlyLimit: limit, usedCredits: 5, utilization: 10),
                    at: now
                ),
                now: now
            )
            XCTAssertNil(service.extraUsage, "\(limit)")

            XCTAssertNoThrow(try StatusFile.encoder.encode(
                StatusFileWriter.build(aliases: .none, services: [service], costs: [:], agents: .none, now: now)
            ), "\(limit)")
        }
    }

    /// `remember` stores what it is handed, as every earlier build's did; `load` is where an
    /// older file is read by this one. The plan and the account are names too, and the id that
    /// history and alerts are keyed by comes back as it was stored.
    func testAnOlderBuildsFileComesBackWithNothingHiddenInItsNames() async throws {
        let file = directory.appendingPathComponent("last-known.json")
        let id = "codex_extra\u{202E}"
        await LastKnownStore(fileURL: file).remember([Fixture.snapshot(
            id: "codex", plan: "\u{202E}Codex\u{1B} Pro", accountLabel: "some\u{200B}one@example.com",
            buckets: [Fixture.bucket(id: id, label: "\u{2066}Spark\u{2069}\u{200B}", percent: 5, kind: .weekly)],
            at: now
        )])

        let reloaded = await LastKnownStore(fileURL: file).load(now: now)

        let entry = try XCTUnwrap(reloaded["codex"])
        XCTAssertEqual(entry.plan, "Codex Pro")
        XCTAssertEqual(entry.accountLabel, "someone@example.com")
        XCTAssertEqual(entry.buckets.map(\.label), ["Spark"])
        XCTAssertEqual(
            entry.buckets.map { Array($0.id.unicodeScalars) }, [Array(id.unicodeScalars)]
        )
    }

    /// The room left for " only" is counted in scalars as well as in characters: a name of
    /// thirty letters under eight marks each is short for the one cap and past the other. The
    /// intake must not cut the label a second time and take the word off it.
    func testAScopedModelNameHeavyInScalarsKeepsTheWordOnlyThroughTheIntake() throws {
        let letter = "e" + String(repeating: "\u{301}", count: 8)
        let data = try JSONSerialization.data(withJSONObject: ["limits": [[
            "kind": "weekly_scoped", "group": "weekly", "percent": 61.0,
            "scope": ["model": ["id": "claude-x", "display_name": String(repeating: letter, count: 30)]],
        ] as [String: Any]]])
        let sent = try XCTUnwrap(ClaudeOAuthProvider.usage(fromPayload: data).buckets.first)

        let shown = try XCTUnwrap(ServerReadingRules.checked(
            Fixture.snapshot(buckets: [sent], at: now), now: now
        ).buckets.first)

        XCTAssertTrue(shown.label.hasSuffix("… only"), "\(shown.label.unicodeScalars.count) scalars")
        XCTAssertLessThanOrEqual(shown.label.unicodeScalars.count, 256)
        XCTAssertEqual(Array(shown.label.unicodeScalars), Array(sent.label.unicodeScalars))
    }
}
