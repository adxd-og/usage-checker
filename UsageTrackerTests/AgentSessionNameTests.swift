import Combine
import XCTest
@testable import Omelette

/// Spec 2026-12-23 features 4.5 § F4: which name a live session carries, when a new one goes out,
/// and where it never shows.
@MainActor
final class AgentSessionNameTests: XCTestCase {
    private var directory: URL!
    private var historyURL: URL { directory.appendingPathComponent("agent-sessions.jsonl") }
    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    private let generated = ["claude:s1": ChatName(generated: "Refactor the sign-in")]

    override func setUp() async throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("AgentSessionNameTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private func at(_ seconds: TimeInterval) -> Date { t0.addingTimeInterval(seconds) }

    private func event(_ kind: AgentEvent.Kind, title: String? = nil, summary: String? = nil) -> AgentEvent {
        AgentEvent(
            source: .claude, kind: kind, sessionID: "s1", cwd: "/tmp/alpha",
            toolName: summary == nil ? nil : "Edit", toolSummary: summary, isSubagent: false,
            host: AgentHostInfo(pid: nil, bundleID: nil, tty: nil), receivedAt: t0, sessionTitle: title
        )
    }

    private func scanned(writtenAt: Date) -> AgentSession {
        Fixture.agentSession(
            sessionID: "s1", state: .working, stateSince: writtenAt, lastEventAt: writtenAt, startedAt: writtenAt,
            isApproximate: true
        )
    }

    private func publishes(_ store: AgentSessionStore, during work: () -> Void) -> Int {
        var count = 0
        let watch = store.objectWillChange.sink { count += 1 }
        defer { watch.cancel() }
        work()
        return count
    }

    // MARK: Which name

    func testTheNameInTheLogComesFirstThenTheHooksThenTheGeneratedOne() {
        let both = ChatName(custom: "auth refactor", generated: "Refactor the sign-in")
        XCTAssertEqual(AgentNameRules.name(hook: "auth", log: both), "auth refactor", "renamed since the last prompt")
        XCTAssertEqual(AgentNameRules.name(hook: nil, log: both), "auth refactor")
        XCTAssertEqual(AgentNameRules.name(hook: "auth", log: ChatName(generated: "Refactor the sign-in")), "auth")
        XCTAssertEqual(AgentNameRules.name(hook: "auth", log: nil), "auth")
        XCTAssertEqual(AgentNameRules.name(hook: nil, log: ChatName(generated: "Refactor the sign-in")), "Refactor the sign-in")
        XCTAssertNil(AgentNameRules.name(hook: nil, log: ChatName()))
        XCTAssertNil(AgentNameRules.name(hook: nil, log: nil))
    }

    func testAGeneratedNameDoesNotReplaceTheHooks() {
        let store = AgentSessionStore(historyURL: historyURL)
        store.apply(event(.sessionStart, title: "auth refactor"), now: t0)
        XCTAssertEqual(store.sessions.first?.name, "auth refactor")
        XCTAssertEqual(publishes(store) { store.applyNames(generated) }, 0)
        XCTAssertEqual(store.sessions.first?.name, "auth refactor")
    }

    func testAPromptWithoutANameKeepsTheLastOneAndANewOneReplacesIt() {
        let store = AgentSessionStore(historyURL: historyURL)
        store.apply(event(.promptSubmitted, title: "auth"), now: t0)
        store.apply(event(.stop), now: at(1))
        store.apply(event(.promptSubmitted), now: at(2))
        XCTAssertEqual(store.sessions.first?.name, "auth")
        store.apply(event(.promptSubmitted, title: "auth refactor"), now: at(3))
        XCTAssertEqual(store.sessions.first?.name, "auth refactor")
    }

    // MARK: When it goes out

    func testANameFromThePollGoesOutOnceAndNotAgain() {
        let store = AgentSessionStore(historyURL: historyURL)
        store.apply(event(.promptSubmitted), now: t0)
        XCTAssertNil(store.sessions.first?.name, "the project alone until somebody names it")
        XCTAssertEqual(publishes(store) { store.applyNames(generated) }, 1)
        XCTAssertEqual(store.sessions.first?.name, "Refactor the sign-in")
        XCTAssertEqual(publishes(store) { for _ in 0..<20 { store.applyNames(generated) } }, 0, "twenty polls that say the same")
        let renamed = ["claude:s1": ChatName(custom: "auth refactor", generated: "Refactor the sign-in")]
        XCTAssertEqual(publishes(store) { store.applyNames(renamed) }, 1)
        XCTAssertEqual(store.sessions.first?.name, "auth refactor")
    }

    /// `/rename` between two prompts: the log has it, the last hook has the old name.
    func testARenameShowsAtTheNextPollWithoutAPrompt() {
        let store = AgentSessionStore(historyURL: historyURL)
        store.apply(event(.promptSubmitted, title: "auth"), now: t0)
        let renamed = ["claude:s1": ChatName(custom: "auth refactor", generated: "Refactor the sign-in")]
        XCTAssertEqual(publishes(store) { store.applyNames(renamed) }, 1)
        XCTAssertEqual(store.sessions.first?.name, "auth refactor")
        store.apply(event(.promptSubmitted, title: "auth refactor"), now: at(1))
        XCTAssertEqual(store.sessions.first?.name, "auth refactor", "the prompt after it says the same")
    }

    /// The scan makes such a row anew at every poll, and it knows no names.
    func testARowReadFromTheLogKeepsItsNameFromPollToPoll() {
        let store = AgentSessionStore(historyURL: historyURL)
        store.mergePassive([scanned(writtenAt: t0)], now: t0)
        store.applyNames(generated)
        let count = publishes(store) {
            for i in 1...5 { store.mergePassive([scanned(writtenAt: at(Double(i)))], now: at(Double(i))) }
        }
        XCTAssertEqual(count, 0)
        XCTAssertEqual(store.sessions.first?.name, "Refactor the sign-in")
    }

    func testASessionThePollHasAlreadyNamedStartsWithItsName() {
        let store = AgentSessionStore(historyURL: historyURL)
        XCTAssertEqual(publishes(store) { store.applyNames(generated) }, 0, "no row, nothing to say")
        store.apply(event(.sessionStart), now: t0)
        XCTAssertEqual(store.sessions.first?.name, "Refactor the sign-in")
    }

    func testANameIsNoNewsOfTheSession() {
        let store = AgentSessionStore(historyURL: historyURL)
        store.apply(event(.promptSubmitted), now: t0)
        store.apply(event(.permissionRequested, summary: "Edit a.swift"), now: at(1))
        var told = 0
        store.onNeedsYou = { _ in told += 1 }
        store.onDone = { _ in told += 1 }
        store.applyNames(generated)
        XCTAssertEqual(told, 0, "no banner")
        XCTAssertEqual(store.sessions.first?.state, .needsYou)
        XCTAssertEqual(store.sessions.first?.stateSince, at(1))
        XCTAssertEqual(store.sessions.first?.lastEventAt, at(1))
    }

    func testAnEndedSessionsNameIsForgottenByTheNextPoll() {
        let store = AgentSessionStore(historyURL: historyURL)
        store.apply(event(.sessionStart, title: "auth refactor"), now: t0)
        store.apply(event(.sessionEnd), now: at(1))
        store.applyNames([:])
        store.apply(event(.sessionStart), now: at(2))
        XCTAssertEqual(store.sessions.count, 1)
        XCTAssertNil(store.sessions.first?.name)
    }

    // MARK: Where it never shows

    /// macOS shows a banner on a locked screen. The pet, the ear and the buttons keep the project
    /// alone too.
    func testBannersThePetAndAllowSayTheProjectAndNeverTheName() {
        var row = Fixture.agentSession(projectName: "Usage tracker", state: .needsYou, activity: "Edit a.swift")
        row.name = "auth refactor"
        var asking = row
        asking.attention = .question(count: 1, multiSelect: false)
        let held = PendingPermission(
            id: AgentFixture.requestID, sessionID: row.id, toolName: "Edit", toolSummary: "Edit a.swift",
            detail: "/tmp/alpha/a.swift", attention: nil, receivedAt: t0, expiresAt: at(120)
        )
        let permission = AgentNotificationRules.permissionBanner(
            for: held, projectName: row.projectName, source: row.source
        )
        let approval = UsageNotifier.needsYouBanner(for: row)
        let question = UsageNotifier.needsYouBanner(for: asking)
        let pet = PetMoodCopy.line(for: .needsYou([row]), mode: .used, now: t0)

        XCTAssertEqual(permission.title, "Usage tracker · Claude Code")
        XCTAssertEqual(approval.title, "Usage tracker needs you")
        XCTAssertEqual(question.title, "Usage tracker · Claude Code")
        XCTAssertEqual(AgentNotificationRules.doneTitle(for: row), "Usage tracker finished")
        XCTAssertEqual(pet, "Usage tracker needs you")

        let said: [String?] = [
            permission.title, permission.subtitle, permission.body,
            approval.title, approval.subtitle, approval.body,
            question.title, question.subtitle, question.body,
            AgentNotificationRules.doneTitle(for: row), AgentNotificationRules.doneBody(for: row),
            AgentRowText.answerLabel(AgentRowText.allowTitle, held: held, project: row.projectName),
            AgentRowText.answerLabel(AgentRowText.denyTitle, held: held, project: row.projectName),
            pet, PetMoodCopy.accessibilityLabel(for: .needsYou([row]), petName: "Cat", mode: .used, now: t0),
            IslandEarCopy.waiting([row]),
        ]
        for words in said.compactMap({ $0 }) {
            XCTAssertFalse(words.contains("auth refactor"), words)
        }
    }

    func testTheLogOfFinishedSessionsHoldsNoName() throws {
        let store = AgentSessionStore(historyURL: historyURL)
        store.apply(event(.sessionStart, title: "auth refactor"), now: t0)
        let row = try XCTUnwrap(store.sessions.first)
        XCTAssertEqual(row.name, "auth refactor")
        store.apply(event(.sessionEnd), now: at(1))
        XCTAssertEqual(try AgentHistoryStore(fileURL: historyURL).load().map(\.project), [row.projectName])
        let log = try String(contentsOf: historyURL, encoding: .utf8)
        XCTAssertFalse(log.contains("auth refactor"), log)
    }
}
