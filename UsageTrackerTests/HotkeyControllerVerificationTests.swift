import Combine
import XCTest
@testable import Omelette

/// Spec 2026-12-23 features 4.5 § F7: a key answers only the request that had waited, alone, for half
/// a second when it was pressed; the answer keys belong to their own switch and the island's to its
/// own; one press does one thing. Here the moment a press is made and the moment it is handed over are
/// kept apart, as a busy main thread keeps them.
@MainActor
final class HotkeyControllerVerificationTests: XCTestCase {
    private var keys: FakeHotkeys!
    private var controller: HotkeyController!
    private var pending: CurrentValueSubject<[PendingPermission], Never>!
    private var answers: CurrentValueSubject<Bool, Never>!
    private var island: CurrentValueSubject<Bool, Never>!
    private var uptime: TimeInterval = 0
    private var done: [String] = []

    override func setUp() async throws {
        keys = FakeHotkeys()
        pending = CurrentValueSubject([])
        answers = CurrentValueSubject(true)
        island = CurrentValueSubject(false)
        controller = HotkeyController(registrar: keys, status: HotkeyStatus(), ports: HotkeyController.Ports(
            isLocked: { false }, chordIsDown: { false },
            uptime: { [unowned self] in self.uptime },
            now: { Date(timeIntervalSince1970: 1_700_000_010) },
            answer: { [unowned self] request, decision in
                self.done.append("\(decision) \(request.id)")
                return nil
            },
            confirm: { _ in },
            notAnswered: { [unowned self] miss in self.done.append("not answered \(miss)") },
            openForRequests: { [unowned self] in self.done.append("requests") },
            toggleIsland: { [unowned self] in self.done.append("island") }
        ))
        controller.watch(pending: pending, answers: answers, island: island)
    }

    private func waiting(_ ids: [String], at time: TimeInterval) {
        uptime = time
        pending.send(ids.map { Fixture.heldRequest(id: $0, sessionID: "claude:\($0)", summary: "npm test") })
    }

    /// Down and up, made at `pressed` and handed over at `arrives`.
    private func press(_ key: Hotkey, madeAt pressed: TimeInterval, arrives: TimeInterval) {
        uptime = arrives
        keys.press(key, at: pressed)
        keys.release(key, at: pressed)
    }

    private func press(_ key: Hotkey, at time: TimeInterval) { press(key, madeAt: time, arrives: time) }

    func testAPressHandedOverLateDoesNotAnswerTheRequestThatReplacedTheOneItWasMadeFor() {
        waiting(["a"], at: 100)
        waiting([], at: 105)
        waiting(["b"], at: 105)
        press(.allow, madeAt: 104.875, arrives: 106)
        XCTAssertEqual(done, ["not answered early"])
    }

    func testAPressHandedOverAfterTheWaitingRequestsChangedAndChangedBackAnswersNothing() {
        waiting(["a"], at: 100)
        waiting(["b", "a"], at: 110)
        waiting(["a"], at: 111)
        press(.allow, madeAt: 109, arrives: 112)
        XCTAssertEqual(done, ["not answered early"])
    }

    /// The broker replaces a request in two steps; the rule is about which requests wait, not how many.
    func testARequestReplacedInOnePublicationStartsTheHalfSecondAgain() {
        waiting(["a"], at: 100)
        waiting(["b"], at: 110)
        press(.allow, at: 110.25)
        XCTAssertEqual(done, ["not answered early"])
        press(.allow, at: 110.5)
        XCTAssertEqual(done, ["not answered early", "allow b"])
    }

    func testTheIslandsSwitchTakesTheIslandsKeyAndNeitherAnswerKey() {
        answers.send(false)
        island.send(true)
        waiting(["a"], at: 100)
        XCTAssertEqual(keys.registered, [.island])
        press(.allow, at: 101)
        XCTAssertEqual(done, [])
        island.send(false)
        press(.island, at: 102)
        XCTAssertEqual(done, [], "a press on its way when the island's switch went off")
    }

    func testTurningTheAnswerSwitchOnWhileARequestWaitsTakesTheKeysAtOnce() {
        answers.send(false)
        waiting(["a"], at: 100)
        XCTAssertEqual(keys.registered, [])
        answers.send(true)
        XCTAssertEqual(keys.registered, [.allow, .deny])
        press(.deny, at: 101)
        XCTAssertEqual(done, ["deny a"])
    }

    func testAHeldIslandKeyTogglesTheIslandOnce() {
        island.send(true)
        uptime = 100
        keys.press(.island, at: 100)
        keys.press(.island, at: 100.5)
        keys.press(.island, at: 101)
        XCTAssertEqual(done, ["island"])
        keys.release(.island, at: 101.5)
        press(.island, at: 102)
        XCTAssertEqual(done, ["island", "island"])
    }
}
