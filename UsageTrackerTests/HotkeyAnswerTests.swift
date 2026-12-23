import Combine
import XCTest
@testable import Omelette

/// Features 4.5 § F7: a key answers through the broker, and what is said afterwards is what the
/// broker did with that very request, never what the key asked for.
@MainActor
final class HotkeyAnswerTests: XCTestCase {
    private var directory: URL!
    private var traces: AgentRowTraces!
    private var broker: PermissionBroker!
    /// The waiting hook's end of the connection.
    private var peer: Int32 = -1
    /// What was confirmed on screen.
    private var shown: [AgentRowTrace.Kind] = []
    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    override func setUp() async throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("HotkeyAnswerTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        traces = AgentRowTraces(after: { _, _ in }, announce: { _ in })
        broker = PermissionBroker(
            store: AgentSessionStore(historyURL: directory.appendingPathComponent("agent-sessions.jsonl")),
            presence: PresenceMonitor(frontmost: { (1, "com.other.app") }, hostHasVisibleWindow: { _ in true }),
            featureEnabled: { true }, traces: traces
        )
    }

    override func tearDown() async throws {
        if peer >= 0 { close(peer) }
        try? FileManager.default.removeItem(at: directory)
    }

    private func hold() -> PendingPermission {
        let pair = AgentFixture.replyPair()
        peer = pair.peer
        let event = AgentEvent(
            source: .claude, kind: .permissionRequested, sessionID: "s1", cwd: "/tmp/alpha",
            toolName: "Bash", toolSummary: "Bash: rm -rf build", isSubagent: false,
            host: AgentHostInfo(pid: 4242, bundleID: "com.googlecode.iterm2", tty: "/dev/ttys004"),
            receivedAt: t0, requestID: AgentFixture.requestID
        )
        broker.register(event: event, reply: pair.reply, session: nil, now: t0)
        return broker.pending[0]
    }

    /// What the hook was told.
    private var reply: String? { AgentSocketTestClient.readLine(peer, timeout: 0.2) }

    func testAnAllowReachesTheHookAndComesBackAsAllowed() {
        let request = hold()
        let trace = HotkeyController.answer(request, .allow, broker: broker, traces: traces)
        XCTAssertEqual(trace, AgentRowTrace(kind: .allowed, request: request))
        XCTAssertEqual(reply, #"{"v":2,"request_id":"0123456789abcdef0123456789abcdef","decision":"allow"}"#)
    }

    func testARequestThatWentBackToTheTerminalIsNeverSaidToBeAllowed() {
        let request = hold()
        broker.release(id: request.id)
        let trace = HotkeyController.answer(request, .allow, broker: broker, traces: traces)
        XCTAssertEqual(trace?.kind, .backInTerminal)
        XCTAssertEqual(reply, #"{"v":2,"request_id":"0123456789abcdef0123456789abcdef","decision":null}"#)
    }

    func testTheLineOfAnEarlierRequestIsNotReadAsThisOnes() {
        traces.show(AgentRowTrace(kind: .allowed, request: Fixture.heldRequest(id: "old", summary: "ls")), for: "claude:s1")
        let gone = Fixture.heldRequest(id: "new", summary: "rm -rf build")
        XCTAssertNil(HotkeyController.answer(gone, .allow, broker: broker, traces: traces))
    }

    /// The whole way: the request takes the keys, the press answers it, and its leaving gives them back
    /// from inside the press.
    func testAPressAnswersTheHeldRequestAndGivesTheKeysBack() {
        let keys = FakeHotkeys()
        let controller = HotkeyController(registrar: keys, status: HotkeyStatus(), ports: HotkeyController.Ports(
            isLocked: { false }, chordIsDown: { false }, uptime: { 100 },
            now: { [t0] in t0.addingTimeInterval(10) },
            answer: { [unowned self] request, decision in
                HotkeyController.answer(request, decision, broker: self.broker, traces: self.traces)
            },
            confirm: { [unowned self] in self.shown.append($0.kind) }, notAnswered: { _ in },
            openForRequests: {}, toggleIsland: {}
        ))
        controller.watch(pending: broker.$pending, answers: Just(true), island: Just(false))
        withExtendedLifetime(controller) {
            _ = hold()
            XCTAssertEqual(keys.registered, [.allow, .deny])
            keys.press(.deny, at: 101)
            XCTAssertEqual(shown, [.denied])
            XCTAssertEqual(reply, #"{"v":2,"request_id":"0123456789abcdef0123456789abcdef","decision":"deny"}"#)
            XCTAssertTrue(broker.pending.isEmpty)
            XCTAssertEqual(keys.registered, [])
        }
    }
}
