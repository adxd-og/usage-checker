import XCTest
@testable import Omelette

/// Spec 2026-12-23 UX pass § U4: `WidgetService` gains the state word and the retained stamp as
/// optional keys of the app-group snapshot. The file outlives an update in both directions: the
/// new widget reads what 4.4.0 wrote, and a 4.4.0 widget still on screen reads the new file.
final class WidgetRetainedKeysTests: XCTestCase {
    /// 2026-12-23 14:05:00 UTC.
    private let at = Date(timeIntervalSince1970: 1_798_034_700)

    private var encoder: JSONEncoder {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        return e
    }

    private var decoder: JSONDecoder {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }

    private func antigravity(_ state: ServiceState) -> ServiceSnapshot {
        Fixture.snapshot(
            id: "antigravity", displayName: "Antigravity", plan: "Pro",
            buckets: [Fixture.bucket(id: "antigravity_gemini", label: "Gemini models", percent: 62, kind: .weekly)],
            state: state, at: at
        )
    }

    func testARetainedProviderCarriesItsDateAndTheAppsWord() throws {
        let mapped = try XCTUnwrap(WidgetBridge.widgetServices(from: [antigravity(.notRunning)]).first)
        XCTAssertTrue(mapped.isRetained)
        XCTAssertEqual(mapped.retainedAt, at)
        XCTAssertEqual(mapped.stateWord, "Not running")
    }

    func testEveryStateCarriesTheWordTheTilesChipSays() throws {
        for state in [ServiceState.notSignedIn, .notRunning, .unavailable, .error] {
            let mapped = try XCTUnwrap(WidgetBridge.widgetServices(from: [antigravity(state)]).first)
            XCTAssertEqual(mapped.stateWord, RetainedCopy.chipText(for: state), "\(state)")
        }
    }

    func testALiveProviderCarriesNeitherAndItsFileHasNoSuchKeys() throws {
        let snapshot = WidgetBridge.snapshot(from: [antigravity(.ok)], at: at, mode: .used)
        let mapped = try XCTUnwrap(snapshot.services.first)
        XCTAssertNil(mapped.retainedAt)
        XCTAssertNil(mapped.stateWord)
        let file = String(decoding: try encoder.encode(snapshot), as: UTF8.self)
        XCTAssertFalse(file.contains("retainedAt"), file)
        XCTAssertFalse(file.contains("stateWord"), file)
    }

    func testTheNewKeysRoundTripThroughTheFilesOwnEncoder() throws {
        let snapshot = WidgetBridge.snapshot(from: [antigravity(.notRunning)], at: at.addingTimeInterval(3_600), mode: .used)
        let back = try decoder.decode(WidgetSnapshot.self, from: encoder.encode(snapshot))
        XCTAssertEqual(back, snapshot)
        XCTAssertEqual(back.services.first?.retainedAt, at)
    }

    func testAFile440WroteStillReads() throws {
        let json = """
        {"services": [{"id": "antigravity", "name": "Antigravity", "icon": "circle.grid.cross", "plan": "Pro",
          "buckets": [{"id": "antigravity_gemini", "label": "Gemini models", "percent": 62,
                       "resetsAt": "2026-12-23T13:00:00Z", "kind": "weekly"}],
          "isRetained": true}],
         "updatedAt": "2026-12-23T17:40:00Z", "showsRemaining": false,
         "enabledProviders": 2, "enabledProviderIDs": ["antigravity", "claude"]}
        """
        let service = try XCTUnwrap(decoder.decode(WidgetSnapshot.self, from: Data(json.utf8)).services.first)
        XCTAssertTrue(service.isRetained)
        XCTAssertNil(service.retainedAt, "absent is not a decoding failure: one would empty every widget")
        XCTAssertNil(service.stateWord)
        XCTAssertEqual(service.buckets.first?.percent, 62)
        XCTAssertEqual(service.buckets.map(\.asOf), [nil])
    }

    func testTheReader440ShipsIgnoresTheNewKeys() throws {
        let written = try encoder.encode(
            WidgetBridge.snapshot(from: [antigravity(.notRunning)], at: at, mode: .remaining, polled: ["antigravity"])
        )
        let old = try decoder.decode(Reader440.self, from: written)
        let service = try XCTUnwrap(old.services.first)
        XCTAssertEqual(service.id, "antigravity")
        XCTAssertTrue(service.isRetained)
        XCTAssertEqual(service.buckets.map(\.percent), [62])
        XCTAssertEqual(old.updatedAt, at)
        XCTAssertTrue(old.showsRemaining)
        XCTAssertEqual(old.enabledProviderIDs, ["antigravity"])
    }

    // MARK: - A window's own date

    /// Claude signed out three hours ago while Claude Code's status line feeds the session.
    private var fedClaude: ServiceSnapshot {
        Fixture.snapshot(
            id: "claude", displayName: "Claude", plan: "Max 5x",
            buckets: [
                Fixture.bucket(
                    id: "five_hour", label: "Current session", percent: 23.5, kind: .session,
                    source: .statusLine, asOf: at.addingTimeInterval(-60)
                ),
                Fixture.bucket(id: "seven_day_opus", label: "Opus only", percent: 70, kind: .modelSpecific),
            ],
            state: .notSignedIn, at: at.addingTimeInterval(-3 * 3_600)
        )
    }

    func testAWindowTheStatusLineFedCarriesItsOwnDate() throws {
        let mapped = try XCTUnwrap(WidgetBridge.widgetServices(from: [fedClaude]).first)
        XCTAssertTrue(mapped.isRetained)
        XCTAssertEqual(mapped.retainedAt, at.addingTimeInterval(-3 * 3_600))
        XCTAssertEqual(mapped.buckets.map(\.asOf), [at.addingTimeInterval(-60), nil])
    }

    func testAWindowOfTheProvidersOwnFetchWritesNoDate() throws {
        let snapshot = WidgetBridge.snapshot(from: [antigravity(.ok)], at: at, mode: .used)
        let file = String(decoding: try encoder.encode(snapshot), as: UTF8.self)
        XCTAssertFalse(file.contains("asOf"), file)
    }

    func testTheReader440ShipsIgnoresAWindowsDate() throws {
        let snapshot = WidgetBridge.snapshot(from: [fedClaude], at: at, mode: .used)
        let written = try encoder.encode(snapshot)
        XCTAssertEqual(try decoder.decode(WidgetSnapshot.self, from: written), snapshot)
        let old = try decoder.decode(Reader440.self, from: written)
        XCTAssertEqual(old.services.first?.buckets.map(\.id), ["five_hour", "seven_day_opus"])
        XCTAssertEqual(old.services.first?.buckets.map(\.percent), [23.5, 70])
    }

    // MARK: - When the file was written

    /// Every provider failing: the numbers' date is the newest kept reading, a day back, in a
    /// file written now.
    private var allFailing: WidgetSnapshot {
        WidgetBridge.snapshot(
            from: [antigravity(.notRunning)], at: at.addingTimeInterval(-86_400), mode: .used,
            polled: ["antigravity"], writtenAt: at
        )
    }

    func testAFilesAgeCountsFromWhenItWasWritten() throws {
        let back = try decoder.decode(WidgetSnapshot.self, from: encoder.encode(allFailing))
        XCTAssertEqual(back, allFailing)
        XCTAssertEqual(back.writtenAt, at)
        XCTAssertEqual(back.ageFrom, at)
    }

    func testAFileThatDoesNotSayIsAsOldAsItsNumbers() throws {
        let written = try encoder.encode(WidgetBridge.snapshot(from: [antigravity(.ok)], at: at, mode: .used))
        XCTAssertFalse(String(decoding: written, as: UTF8.self).contains("writtenAt"))
        let back = try decoder.decode(WidgetSnapshot.self, from: written)
        XCTAssertNil(back.writtenAt)
        XCTAssertEqual(back.ageFrom, at)
    }

    func testTheReader440ShipsStillReadsTheNumbersDate() throws {
        let old = try decoder.decode(Reader440.self, from: encoder.encode(allFailing))
        XCTAssertEqual(old.updatedAt, at.addingTimeInterval(-86_400))
        XCTAssertEqual(old.services.map(\.id), ["antigravity"])
        XCTAssertEqual(old.enabledProviders, 1)
    }
}

/// The reader 4.4.0 ships (`git show v4.4.0:UsageTrackerWidget/SharedWidgetData.swift`): its
/// keys and its decoding, copied, so it stays the old one whatever `WidgetService` becomes.
private struct Reader440: Decodable {
    struct Bucket: Decodable {
        let id: String
        let label: String
        let percent: Double
        let resetsAt: Date?
        let kind: String?
    }

    struct Service: Decodable {
        let id: String
        let name: String
        let icon: String
        let plan: String?
        let buckets: [Bucket]
        let spendLabel: String?
        let isRetained: Bool

        enum CodingKeys: String, CodingKey {
            case id, name, icon, plan, buckets, spendLabel, isRetained
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            id = try c.decode(String.self, forKey: .id)
            name = try c.decode(String.self, forKey: .name)
            icon = try c.decode(String.self, forKey: .icon)
            plan = try c.decodeIfPresent(String.self, forKey: .plan)
            buckets = try c.decodeIfPresent([Bucket].self, forKey: .buckets) ?? []
            spendLabel = try c.decodeIfPresent(String.self, forKey: .spendLabel)
            isRetained = try c.decodeIfPresent(Bool.self, forKey: .isRetained) ?? false
        }
    }

    let services: [Service]
    let updatedAt: Date
    let showsRemaining: Bool
    let enabledProviders: Int?
    let enabledProviderIDs: [String]?

    enum CodingKeys: String, CodingKey {
        case services, updatedAt, showsRemaining, enabledProviders, enabledProviderIDs
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        services = try c.decodeIfPresent([Service].self, forKey: .services) ?? []
        updatedAt = try c.decode(Date.self, forKey: .updatedAt)
        showsRemaining = try c.decodeIfPresent(Bool.self, forKey: .showsRemaining) ?? false
        enabledProviders = try c.decodeIfPresent(Int.self, forKey: .enabledProviders)
        enabledProviderIDs = try c.decodeIfPresent([String].self, forKey: .enabledProviderIDs)
    }
}
