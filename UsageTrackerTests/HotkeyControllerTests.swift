import Combine
import XCTest
@testable import Omelette

/// macOS's part, by hand: what was asked of it, what it answers, and the presses.
@MainActor
final class FakeHotkeys: HotkeyRegistering {
    var onEvent: (@MainActor (Hotkey, HotkeyPhase, TimeInterval) -> Void)?
    /// The keys macOS refuses, with its answer.
    var refusals: [Hotkey: OSStatus] = [:]
    private(set) var calls: [String] = []
    private(set) var registered: Set<Hotkey> = []

    func register(_ key: Hotkey) -> OSStatus {
        calls.append("+\(key)")
        let status = refusals[key] ?? noErr
        if status == noErr { registered.insert(key) }
        return status
    }

    func unregister(_ key: Hotkey) {
        calls.append("-\(key)")
        registered.remove(key)
    }

    func press(_ key: Hotkey, at time: TimeInterval) { onEvent?(key, .pressed, time) }
    func release(_ key: Hotkey, at time: TimeInterval) { onEvent?(key, .released, time) }
}

/// Features 4.5 § F7: when the keys are Brioche's, and what a press does. The clock counts seconds
/// since startup, as `AgentArming.uptime` does.
@MainActor
final class HotkeyControllerTests: XCTestCase {
    private var keys: FakeHotkeys!
    private var status: HotkeyStatus!
    private var controller: HotkeyController!
    private var pending: CurrentValueSubject<[PendingPermission], Never>!
    private var agents: CurrentValueSubject<[AgentSession], Never>!
    private var answers: CurrentValueSubject<Bool, Never>!
    private var island: CurrentValueSubject<Bool, Never>!
    private var isLocked = false
    private var chordIsDown = false
    private var brokerHolds = true
    private var uptime: TimeInterval = 0
    /// Ten seconds after the requests of `waiting(_:at:)` came; they end after 120.
    private var now = Date(timeIntervalSince1970: 1_700_000_010)
    /// What was done, in order.
    private var done: [String] = []

    // Async, as in `PermissionBrokerTests`: it may touch this class's own properties.
    override func setUp() async throws {
        keys = FakeHotkeys()
        status = HotkeyStatus()
        pending = CurrentValueSubject([])
        agents = CurrentValueSubject([])
        answers = CurrentValueSubject(true)
        island = CurrentValueSubject(false)
        controller = HotkeyController(registrar: keys, status: status, ports: HotkeyController.Ports(
            isLocked: { [unowned self] in self.isLocked },
            chordIsDown: { [unowned self] in self.chordIsDown },
            uptime: { [unowned self] in self.uptime },
            now: { [unowned self] in self.now },
            answer: { [unowned self] request, decision in
                self.done.append("\(decision) \(request.id)")
                guard self.brokerHolds else { return nil }
                return AgentRowTrace(kind: AgentRowTraceRules.kind(.answered(decision)), request: request)
            },
            confirm: { [unowned self] trace in self.done.append("shown \(AgentRowTraceRules.text(trace.kind))") },
            notAnswered: { [unowned self] miss in self.done.append("not answered \(miss)") },
            openForRequests: { [unowned self] in self.done.append("requests") },
            toggleIsland: { [unowned self] in self.done.append("island") }
        ))
        controller.watch(agents: agents)
        controller.watch(pending: pending, answers: answers, island: island)
    }

    /// The requests waiting from `time` on, newest first.
    private func waiting(_ ids: [String], at time: TimeInterval) {
        uptime = time
        pending.send(ids.map { Fixture.heldRequest(id: $0, sessionID: "claude:\($0)", summary: "npm test") })
    }

    /// The agents whose row says "needs you" from `time` on; `working` ones are listed too.
    private func needYou(_ ids: [String], working: [String] = [], at time: TimeInterval) {
        uptime = time
        agents.send(
            ids.map { Fixture.agentSession(sessionID: $0, state: .needsYou) }
                + working.map { Fixture.agentSession(sessionID: $0, state: .working) }
        )
    }

    /// Down and up.
    private func press(_ key: Hotkey, at time: TimeInterval) {
        uptime = time
        keys.press(key, at: time)
        keys.release(key, at: time)
    }

    // MARK: Whose the keys are

    func testTheAnswerKeysAreTakenOnlyWhileARequestWaits() {
        XCTAssertEqual(keys.calls, [])
        waiting(["a"], at: 100)
        XCTAssertEqual(keys.registered, [.allow, .deny])
        waiting(["b", "a"], at: 110)
        waiting([], at: 120)
        XCTAssertEqual(keys.registered, [])
        XCTAssertEqual(keys.calls, ["+allow", "+deny", "-allow", "-deny"])
    }

    func testWithTheSwitchOffNothingIsTaken() {
        answers.send(false)
        waiting(["a"], at: 100)
        XCTAssertEqual(keys.calls, [])
    }

    func testTurningTheSwitchOffGivesTheKeysBackAndAPressOnItsWayDoesNothing() {
        waiting(["a"], at: 100)
        answers.send(false)
        XCTAssertEqual(keys.registered, [])
        press(.allow, at: 101)
        XCTAssertEqual(done, [])
    }

    func testARefusedKeyIsSaidAndAskedForOncePerRequest() {
        keys.refusals = [.allow: Hotkey.takenStatus]
        waiting(["a"], at: 100)
        XCTAssertEqual(status.refusals, [.allow: Hotkey.takenStatus])
        press(.deny, at: 101)
        XCTAssertEqual(done, ["deny a", "shown Denied"], "the other key works")
        waiting(["b", "a"], at: 110)
        XCTAssertEqual(keys.calls, ["+allow", "+deny"], "not again while one waits")
        waiting([], at: 120)
        XCTAssertEqual(status.refusals, [.allow: Hotkey.takenStatus], "Settings can still say it")
        keys.refusals = [:]
        waiting(["c"], at: 130)
        XCTAssertEqual(status.refusals, [:])
    }

    func testTurningTheSwitchOffTakesItsRefusalAway() {
        keys.refusals = [.allow: Hotkey.takenStatus, .island: Hotkey.takenStatus]
        island.send(true)
        waiting(["a"], at: 100)
        answers.send(false)
        XCTAssertEqual(status.refusals, [.island: Hotkey.takenStatus])
        island.send(false)
        XCTAssertEqual(status.refusals, [:])
    }

    // MARK: What a press does

    func testTheOneWaitingRequestIsAnsweredAndTheAnswerShown() {
        waiting(["a"], at: 100)
        press(.allow, at: 101)
        XCTAssertEqual(done, ["allow a", "shown Allowed"])
    }

    func testNothingIsShownForARequestTheBrokerNoLongerHeld() {
        brokerHolds = false
        waiting(["a"], at: 100)
        press(.allow, at: 101)
        XCTAssertEqual(done, ["allow a"])
    }

    func testTwoRequestsWithinTheHalfSecondOpenTheIslandAndOnlyOnceItHasPassed() {
        waiting(["a"], at: 100)
        waiting(["b", "a"], at: 100.25)
        press(.allow, at: 100.625)
        XCTAssertEqual(done, ["not answered early"])
        press(.allow, at: 100.75)
        XCTAssertEqual(done, ["not answered early", "requests"])
    }

    /// The press waited for the main thread behind the replacement.
    func testAPressMadeBeforeTheRequestWasReplacedAnswersNothing() {
        waiting(["a"], at: 100)
        waiting([], at: 105)
        waiting(["b"], at: 105)
        press(.allow, at: 104.875)
        XCTAssertEqual(done, ["not answered early"])
        press(.allow, at: 106)
        XCTAssertEqual(done, ["not answered early", "allow b", "shown Allowed"])
    }

    func testARequestThatLeftAMomentBeforeThePressIsNotAnswered() {
        waiting(["a"], at: 100)
        waiting([], at: 110)
        press(.allow, at: 110.125)
        XCTAssertEqual(done, [])
    }

    func testOneOfTwoLeavingStartsTheHalfSecondForTheOther() {
        waiting(["b", "a"], at: 100)
        waiting(["a"], at: 110)
        press(.deny, at: 110.25)
        XCTAssertEqual(done, ["not answered early"])
        press(.deny, at: 110.5)
        XCTAssertEqual(done, ["not answered early", "deny a", "shown Denied"])
    }

    // MARK: Another agent needs you

    /// The request of "a" is not held: its terminal is in front.
    func testAnotherAgentsWaitOpensTheIslandInsteadOfAnswering() {
        needYou(["a"], at: 90)
        waiting(["b"], at: 100)
        needYou(["a", "b"], at: 100)
        press(.allow, at: 101)
        press(.deny, at: 102)
        XCTAssertEqual(done, ["requests", "requests"])
        XCTAssertEqual(keys.calls, ["+allow", "+deny"], "the keys are Brioche's while one is held, whoever else waits")
    }

    func testAnotherAgentThatWaitsUnheldTakesNoKey() {
        needYou(["a"], at: 100)
        XCTAssertEqual(keys.calls, [])
    }

    func testAnotherAgentBeginningToWaitStartsTheHalfSecondAgain() {
        waiting(["b"], at: 100)
        needYou(["b"], working: ["a"], at: 100)
        needYou(["a", "b"], at: 110)
        press(.allow, at: 110.2)
        XCTAssertEqual(done, ["not answered early"])
        press(.allow, at: 110.5)
        XCTAssertEqual(done, ["not answered early", "requests"])
    }

    func testAnotherAgentsWaitEndingStartsTheHalfSecondForTheRequest() {
        needYou(["a", "b"], at: 90)
        waiting(["b"], at: 90)
        needYou(["b"], working: ["a"], at: 110)
        press(.allow, at: 110.25)
        XCTAssertEqual(done, ["not answered early"])
        press(.allow, at: 110.5)
        XCTAssertEqual(done, ["not answered early", "allow b", "shown Allowed"])
    }

    /// A tool call of a working agent publishes the list many times a second.
    func testWhatTheOthersDoWhileNobodyElseWaitsDoesNotHoldAnAnswerUp() {
        waiting(["b"], at: 100)
        needYou(["b"], at: 100)
        needYou(["b"], working: ["a"], at: 109.9)
        press(.allow, at: 110)
        XCTAssertEqual(done, ["allow b", "shown Allowed"])
    }

    func testAKeyHeldDownAnswersOnce() {
        waiting(["a"], at: 100)
        keys.press(.allow, at: 101)
        keys.press(.allow, at: 101.5)
        XCTAssertEqual(done, ["allow a", "shown Allowed"])
    }

    func testAKeyStillDownFromOneRequestDoesNotAnswerTheNext() {
        waiting(["a"], at: 100)
        keys.press(.allow, at: 101)
        waiting([], at: 101)
        chordIsDown = true
        waiting(["b"], at: 102)
        keys.press(.allow, at: 103)
        XCTAssertEqual(done, ["allow a", "shown Allowed", "not answered keyStillDown"])
        keys.release(.allow, at: 104)
        press(.allow, at: 105)
        XCTAssertEqual(done.suffix(2), ["allow b", "shown Allowed"])
    }

    /// The usual course: the answer gives the key back while it is down, so its release is never told.
    func testAReleaseNobodySawDoesNotCostTheNextRequestItsPress() {
        waiting(["a"], at: 100)
        keys.press(.allow, at: 101)
        waiting([], at: 101)
        waiting(["b"], at: 102)
        press(.allow, at: 103)
        XCTAssertEqual(done, ["allow a", "shown Allowed", "allow b", "shown Allowed"])
    }

    func testALockedScreenAnswersNothingAndOpensNothing() {
        island.send(true)
        waiting(["a"], at: 100)
        isLocked = true
        press(.allow, at: 100.25)
        press(.allow, at: 101)
        press(.island, at: 101)
        XCTAssertEqual(done, [], "and does not say that one came too early: nobody is there to read it")
        isLocked = false
        press(.island, at: 102)
        XCTAssertEqual(done, ["island"])
    }

    /// The broker's timer stands still while the Mac sleeps, so a request can be listed past its end.
    func testAPressPastTheRequestsEndIsSaid() {
        waiting(["a"], at: 100)
        now = Date(timeIntervalSince1970: 1_700_000_120)
        press(.allow, at: 101)
        XCTAssertEqual(done, ["not answered expired"])
    }

    /// The press opened the island. The same key told again has nothing to add to that.
    func testAHeldKeyToldAgainAfterItOpenedTheIslandSaysNothing() {
        waiting(["b", "a"], at: 100)
        keys.press(.allow, at: 101)
        keys.press(.allow, at: 101.5)
        XCTAssertEqual(done, ["requests"])
    }

    func testAKeyStillDownBehindALockedScreenIsNotSaid() {
        waiting(["a"], at: 100)
        keys.press(.allow, at: 101)
        waiting([], at: 101)
        chordIsDown = true
        waiting(["b"], at: 102)
        isLocked = true
        keys.press(.allow, at: 103)
        XCTAssertEqual(done, ["allow a", "shown Allowed"])
    }

    /// The half second is for a request's keys; the island's answers nothing.
    func testTheIslandsKeyIsTakenWhileItsSwitchIsOnAndWorksAtOnce() {
        island.send(true)
        XCTAssertEqual(keys.registered, [.island])
        waiting(["a"], at: 100)
        press(.island, at: 100.125)
        XCTAssertEqual(done, ["island"])
        island.send(false)
        XCTAssertEqual(keys.registered, [.allow, .deny])
    }
}
