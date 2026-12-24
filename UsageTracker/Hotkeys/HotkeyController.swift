import Combine
import Foundation

/// macOS's side of the keys: `CarbonHotkeys` in the app, a list in the tests.
@MainActor
protocol HotkeyRegistering: AnyObject {
    /// A key went down or up, with the event's own time in seconds since startup.
    var onEvent: (@MainActor (Hotkey, HotkeyPhase, TimeInterval) -> Void)? { get set }
    /// `noErr`, or why macOS refuses.
    func register(_ key: Hotkey) -> OSStatus
    /// Nothing for a key that is not held.
    func unregister(_ key: Hotkey)
}

/// A press that was taken from the app in front and answered nothing. It is said, so nobody believes
/// that the agent was answered. A locked screen and a key with nothing waiting are not among these:
/// nobody is there to read it, or there was nothing to answer.
enum HotkeyMiss: Equatable, Sendable {
    /// `DecisionHotkeyRules.Reason.early`.
    case early
    /// `HotkeyPresses.Press.stillDown`.
    case keyStillDown
    /// `DecisionHotkeyRules.Reason.expired`.
    case expired
}

/// The keys of features 4.5 § F7 in time. It asks macOS for a key once, at the edge that makes it
/// wanted, gives it back at the other, and hands a press to `DecisionHotkeyRules`.
@MainActor
final class HotkeyController {
    /// Everything it touches.
    struct Ports {
        let isLocked: @MainActor () -> Bool
        /// ⌃⌥⌘ are all pressed now.
        let chordIsDown: @MainActor () -> Bool
        /// Seconds since startup, the clock of the presses.
        let uptime: @MainActor () -> TimeInterval
        let now: @MainActor () -> Date
        /// Answers, and says what became of the request; nil when there is nothing to say.
        let answer: @MainActor (PendingPermission, PermissionDecision) -> AgentRowTrace?
        let confirm: @MainActor (AgentRowTrace) -> Void
        /// Says that a press answered nothing, and what to do next.
        let notAnswered: @MainActor (HotkeyMiss) -> Void
        let openForRequests: @MainActor () -> Void
        let toggleIsland: @MainActor () -> Void
    }

    private let registrar: any HotkeyRegistering
    private let status: HotkeyStatus
    private let ports: Ports
    private var pending: [PendingPermission] = []
    /// The agents that need you, with a held request or without.
    private var waiting: Set<String> = []
    /// When the waiting requests or the waiting agents last became others.
    private var changedAt: TimeInterval = 0
    private var answersAreOn = false
    private var islandIsOn = false
    /// The keys asked for since their last edge, the refused ones included: they are not asked for again.
    private var asked: Set<Hotkey> = []
    private var presses = HotkeyPresses()
    private var observers: Set<AnyCancellable> = []

    init(registrar: any HotkeyRegistering, status: HotkeyStatus, ports: Ports) {
        self.registrar = registrar
        self.status = status
        self.ports = ports
        registrar.onEvent = { [weak self] key, phase, time in
            self?.event(key, phase, at: time)
        }
    }

    /// The broker's requests and the two switches. On the main actor and at once, never a turn later:
    /// a press handled in between would find yesterday's list. `@Published` sends before the value
    /// lands, so the sent one is kept.
    func watch(
        pending: some Publisher<[PendingPermission], Never>,
        answers: some Publisher<Bool, Never>,
        island: some Publisher<Bool, Never>
    ) {
        pending.sink { [weak self] in self?.pendingChanged($0) }.store(in: &observers)
        answers.sink { [weak self] in self?.answersSwitched($0) }.store(in: &observers)
        island.sink { [weak self] in self?.islandSwitched($0) }.store(in: &observers)
    }

    /// The agent store's sessions, for who else needs you. At once too, and for the same reason. They
    /// take no key: only a held request does.
    func watch(agents: some Publisher<[AgentSession], Never>) {
        agents.sink { [weak self] in self?.agentsChanged($0) }.store(in: &observers)
    }

    /// Answers through the broker, and returns the line it left for the request's row: what became of
    /// it, whatever the key asked for. nil when that line is about another request, or there is none.
    static func answer(
        _ request: PendingPermission, _ decision: PermissionDecision,
        broker: PermissionBroker, traces: AgentRowTraces
    ) -> AgentRowTrace? {
        broker.answer(id: request.id, decision)
        let trace = traces.bySession[request.sessionID]
        return trace?.request?.id == request.id ? trace : nil
    }

    // MARK: - Edges

    private func pendingChanged(_ requests: [PendingPermission]) {
        if Set(requests.map(\.id)) != Set(pending.map(\.id)) { changedAt = ports.uptime() }
        pending = requests
        update()
    }

    /// Most of these are a tool call of a working agent, which changes nothing here.
    private func agentsChanged(_ sessions: [AgentSession]) {
        let now = DecisionHotkeyRules.waiting(in: sessions)
        guard now != waiting else { return }
        changedAt = ports.uptime()
        waiting = now
    }

    private func answersSwitched(_ isOn: Bool) {
        answersAreOn = isOn
        update()
        if !isOn { status.forget(Hotkey.answers) }
    }

    private func islandSwitched(_ isOn: Bool) {
        islandIsOn = isOn
        update()
        if !isOn { status.forget([.island]) }
    }

    private func update() {
        var wanted: Set<Hotkey> = islandIsOn ? [.island] : []
        if DecisionHotkeyRules.shouldRegister(enabled: answersAreOn, pending: pending) {
            wanted.formUnion(Hotkey.answers)
        }
        for key in Hotkey.allCases where asked.contains(key) && !wanted.contains(key) {
            registrar.unregister(key)
        }
        for key in Hotkey.allCases where wanted.contains(key) && !asked.contains(key) {
            status.tried(key, registrar.register(key))
            presses.registered(key, chordIsDown: ports.chordIsDown())
        }
        asked = wanted
    }

    // MARK: - Presses

    private func event(_ key: Hotkey, _ phase: HotkeyPhase, at time: TimeInterval) {
        guard phase == .pressed else { return presses.released(key) }
        let press = presses.pressed(key)
        // Given back while its press was on its way: the request has gone, or the switch is off.
        guard asked.contains(key) else { return }
        guard let decision = key.decision else {
            if press == .new, !ports.isLocked() { ports.toggleIsland() }
            return
        }
        switch press {
        case .new: answerKeyPressed(decision, at: time)
        case .stillDown: if !ports.isLocked() { ports.notAnswered(.keyStillDown) }
        case .repeated: break
        }
    }

    private func answerKeyPressed(_ decision: PermissionDecision, at time: TimeInterval) {
        let action = DecisionHotkeyRules.action(
            pending: pending, waiting: waiting, isLocked: ports.isLocked(),
            sinceChange: DecisionHotkeyRules.sinceChange(pressedAt: time, changedAt: changedAt, uptime: ports.uptime()),
            decision: decision, now: ports.now()
        )
        switch action {
        case .openIsland:
            ports.openForRequests()
        case .answer(let id, let decision):
            guard let request = pending.first(where: { $0.id == id }),
                  let trace = ports.answer(request, decision)
            else { return }
            ports.confirm(trace)
        case .nothing(.early):
            ports.notAnswered(.early)
        case .nothing(.expired):
            ports.notAnswered(.expired)
        case .nothing(.locked), .nothing(.nothingWaits):
            break
        }
    }
}
