import AppKit
import XCTest
@testable import Omelette

/// Notch-island spec 2026-10-29 § 3.5 Alert selector, § 3.6, § 3.8, § 3.9, D2: the ears show only
/// for what needs attention, and ☾ while keep awake is on with the status item hidden; the head on
/// the left, the alert's number on the right through `PercentDisplay`; a neutral dot with the pet
/// off; nothing with the ears off; what a click does and what VoiceOver hears (plan OWNER 1, 3).
final class IslandEarRulesTests: XCTestCase {
    private let now = PetRuntimeFixture.t0
    private let locale = Locale(identifier: "en_GB")
    private let utc: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }()

    private func input(
        sessions: [AgentSession] = [], services: [ServiceSnapshot] = [], keepAwake: KeepAwakeState = .idle,
        mode: PercentDisplay.Mode = .used, pet: Bool = true, ears: Bool = true, itemShown: Bool = false,
        earHeight: CGFloat = 32, backingScale: CGFloat = 2
    ) -> IslandEarInput {
        IslandEarInput(
            mood: PetMoodInput(
                sessions: sessions, services: services, finalWarning: 90, enabledIDs: ["claude", "codex"],
                claudeBinaryFound: true, keepAwake: keepAwake
            ),
            mode: mode, petOn: pet, showsEars: ears, statusItemShown: itemShown, earHeight: earHeight,
            backingScale: backingScale
        )
    }

    private func ears(_ input: IslandEarInput) -> IslandEars {
        IslandEarRules.ears(input, now: now, calendar: utc, locale: locale)
    }

    private func waiting(_ id: String, project: String = "Usage tracker") -> AgentSession {
        Fixture.agentSession(sessionID: id, projectName: project, state: .needsYou)
    }

    private func claude(week percent: Double) -> ServiceSnapshot {
        Fixture.snapshot(id: "claude", displayName: "Claude", buckets: [
            Fixture.bucket(id: "seven_day", label: "All models", percent: percent, kind: .weekly),
        ], at: now)
    }

    func testNothingToSayMeansNoEars() {
        XCTAssertEqual(ears(input()), IslandEars.none)
        XCTAssertEqual(ears(input(services: [claude(week: 40)])), IslandEars.none)
        XCTAssertEqual(ears(input(sessions: [Fixture.agentSession(state: .working)])), IslandEars.none, "working needs nobody")
    }

    /// Spec 2026-12-23 UX pass § U2, O31: both ears and the pet read one threshold.
    func testTheEarsWaitForTheFinalWarning() {
        var near = input(services: [claude(week: 92)])
        near.mood.finalWarning = 95
        XCTAssertEqual(ears(near), IslandEars.none)
        XCTAssertEqual(PetMoodRules.mood(near.mood, now: now, calendar: utc), .idle)
        near.mood.finalWarning = 85
        XCTAssertEqual(ears(near).right?.mark, .number(lines: ["92%"]))
        XCTAssertEqual(ears(near).left?.mark, .head)
        // The figure the ear prints is what is compared with the setting.
        for (percent, figure) in [(94.4, nil), (94.5, "95%"), (94.6, "95%")] as [(Double, String?)] {
            var atWarning = input(services: [claude(week: percent)])
            atWarning.mood.finalWarning = 95
            XCTAssertEqual(ears(atWarning).right?.mark, figure.map { .number(lines: [$0]) }, "\(percent)")
        }
    }

    /// Spec 2026-12-23 UX pass § U2, S8.
    func testTheEarsShowAWindowClaudeCodeFeedsWhileClaudesOwnFetchFails() {
        let fed = ears(input(services: [Fixture.claudeFedByTheStatusLine(minutesAgo: 1, now: now)]))
        XCTAssertEqual(fed.right?.mark, .number(lines: ["99%"]))
        XCTAssertEqual(fed.right?.action, .open(subject: "claude", reveal: nil))
        XCTAssertEqual(fed.left?.mark, .head)
        XCTAssertEqual(
            ears(input(services: [Fixture.claudeFedByTheStatusLine(minutesAgo: 61, now: now)])), IslandEars.none
        )
    }

    func testOneWaitingAgentPutsTheHeadOnTheLeftAndAClickJumps() {
        let session = waiting("a")
        let shown = ears(input(sessions: [session]))
        XCTAssertEqual(shown.left?.mark, .head)
        XCTAssertEqual(shown.left?.action, .jump(sessionID: session.id))
        XCTAssertNil(shown.right)
    }

    func testSeveralWaitingOpenAtTheAgentsCard() {
        let shown = ears(input(sessions: [waiting("a"), waiting("b")]))
        XCTAssertEqual(shown.left?.action, .open(subject: nil, reveal: .agents))
    }

    func testASignedOutClaudeOpensClaudesPage() {
        let shown = ears(input(services: [ServiceSnapshot.notSignedIn(reason: .notFound, message: "Signed out.", at: now)]))
        XCTAssertEqual(shown.left?.mark, .head)
        XCTAssertEqual(shown.left?.action, .open(subject: "claude", reveal: nil))
    }

    func testAnAlertShowsTheHeadAndItsNumberBothOpeningThatProvider() {
        let shown = ears(input(services: [claude(week: 92)]))
        XCTAssertEqual(shown.left?.mark, .head)
        XCTAssertEqual(shown.left?.action, .open(subject: "claude", reveal: nil))
        XCTAssertEqual(shown.right?.mark, .number(lines: ["92%"]))
        XCTAssertEqual(shown.right?.action, .open(subject: "claude", reveal: nil))
    }

    /// OWNER 1: each ear does what it shows.
    func testWithAnAgentWaitingTheNumberStillOpensItsProvider() {
        let session = waiting("a")
        let shown = ears(input(sessions: [session], services: [claude(week: 92)]))
        XCTAssertEqual(shown.left?.action, .jump(sessionID: session.id))
        XCTAssertEqual(shown.right?.action, .open(subject: "claude", reveal: nil))
    }

    /// OWNER 3: "8% left" sets 38 pt wide at the text floor; the ear is 34.
    func testRemainingModeSetsNumberAndWordOnTwoLines() {
        XCTAssertEqual(ears(input(services: [claude(week: 92)], mode: .remaining)).right?.mark, .number(lines: ["8%", "left"]))
    }

    func testAnEarTooShortForTwoLinesKeepsTheNumber() {
        XCTAssertEqual(
            ears(input(services: [claude(week: 92)], mode: .remaining, earHeight: 27)).right?.mark,
            .number(lines: ["8%"])
        )
    }

    func testThePetOffShowsANeutralDotInsteadOfTheHead() {
        let shown = ears(input(services: [claude(week: 92)], pet: false))
        XCTAssertEqual(shown.left?.mark, .neutralDot)
        XCTAssertEqual(shown.right?.mark, .number(lines: ["92%"]))
    }

    /// Spec 2026-12-23 UX pass § U6, S21: "the dot is tinted by reason (accent for an agent, warning
    /// for a limit, critical for a sign-in)".
    func testTheDotIsColouredByWhyItIsThere() {
        let signedOut = Fixture.snapshot(id: "claude", displayName: "Claude", state: .notSignedIn, at: now)
        XCTAssertEqual(ears(input(sessions: [waiting("a")], pet: false)).left?.dotToken, .accent)
        XCTAssertEqual(ears(input(services: [claude(week: 92)], pet: false)).left?.dotToken, .warning)
        XCTAssertEqual(ears(input(services: [signedOut], pet: false)).left?.dotToken, .critical)
        XCTAssertEqual(
            ears(input(sessions: [waiting("a")], services: [claude(week: 92)], pet: false)).left?.dotToken, .accent,
            "the agent comes first, as in the ear's words"
        )
        XCTAssertNil(ears(input(services: [claude(week: 92)], pet: false)).right?.dotToken, "the right ear has no dot")
    }

    func testTheEarsOffShowNothing() {
        XCTAssertEqual(
            ears(input(
                sessions: [waiting("a")], services: [claude(week: 92)],
                keepAwake: .armed(deadline: now + 3_600, floorEnabled: true), ears: false
            )),
            IslandEars.none
        )
    }

    func testTheMoonShowsWhileKeepAwakeIsOnAndTheItemHidden() {
        let shown = ears(input(keepAwake: .armed(deadline: now + 3_600, floorEnabled: true)))
        XCTAssertNil(shown.left, "the moon alone needs no head")
        XCTAssertEqual(shown.right?.mark, .moon)
        XCTAssertEqual(shown.right?.action, .open(subject: nil, reveal: .keepAwake))
    }

    func testTheMoonGivesWayToTheAlertsNumber() {
        let shown = ears(input(services: [claude(week: 92)], keepAwake: .armed(deadline: now + 3_600, floorEnabled: true)))
        XCTAssertEqual(shown.right?.mark, .number(lines: ["92%"]))
    }

    func testNoMoonWithTheItemShownOrPastTheDeadline() {
        let armed = KeepAwakeState.armed(deadline: now + 3_600, floorEnabled: true)
        XCTAssertNil(ears(input(keepAwake: armed, itemShown: true)).right)
        XCTAssertNil(ears(input(keepAwake: .armed(deadline: now - 1, floorEnabled: true))).right)
        XCTAssertTrue(StatusItemVisibilityRules.showsMoonEar(keepAwakeOn: true, itemShown: false))
        XCTAssertFalse(StatusItemVisibilityRules.showsMoonEar(keepAwakeOn: false, itemShown: false))
        XCTAssertFalse(StatusItemVisibilityRules.showsMoonEar(keepAwakeOn: true, itemShown: true))
    }

    func testEveryEarHasItsOwnWordsForVoiceOver() {
        XCTAssertEqual(ears(input(sessions: [waiting("a")])).left?.label, "Usage tracker needs you, go to it")
        let dirty = ears(input(sessions: [waiting("a", project: "pay\u{202E}roll")])).left?.label
        XCTAssertEqual(dirty, #"pay\u{202E}roll needs you, go to it"#, "the label is the ear's tooltip too")
        XCTAssertEqual(ears(input(sessions: [waiting("a"), waiting("b")])).left?.label, "2 agents need you, open Brioche")
        XCTAssertEqual(
            ears(input(services: [ServiceSnapshot.notSignedIn(reason: .notFound, message: "Signed out.", at: now)])).left?.label,
            "\(ClaudeSignInCopy.petLine(.signIn)), open Claude"
        )
        let alert = ears(input(services: [claude(week: 92)]))
        XCTAssertEqual(alert.left?.label, "Claude week 92 percent used, open Claude")
        XCTAssertEqual(alert.right?.label, "Claude week 92 percent used, open Claude")
        XCTAssertEqual(
            ears(input(services: [claude(week: 92)], mode: .remaining)).right?.label,
            "Claude week 8 percent left, open Claude"
        )
        let deadline = now + 3_600
        XCTAssertEqual(
            ears(input(keepAwake: .armed(deadline: deadline, floorEnabled: true))).right?.label,
            "Keep awake until \(KeepAwakeCopy.clock(deadline, now: now, calendar: utc, locale: locale)), open Brioche"
        )
    }

    /// Spec 2026-12-23 UX pass § U2, O5: the tile's rule, in the ear's words.
    func testAnEarAtAUsedUpLimitSaysWhenItIsBack() {
        func claude(resetsAt: Date) -> ServiceSnapshot {
            Fixture.snapshot(id: "claude", displayName: "Claude", buckets: [
                Fixture.bucket(id: "five_hour", label: "Current session", percent: 100, resetsAt: resetsAt, kind: .session),
            ], at: now)
        }
        let back = now + 3 * 3_600
        let clock = ResetCopy.absolute(resetsAt: back, now: now, calendar: utc, locale: locale) ?? ""
        let shown = ears(input(services: [claude(resetsAt: back)]))
        let label = "Claude session 100 percent used, limit reached, back at \(clock), open Claude"
        XCTAssertEqual(shown.left?.label, label)
        XCTAssertEqual(shown.right?.label, label)
        XCTAssertEqual(shown.right?.mark, .number(lines: ["100%"]))
        XCTAssertEqual(
            ears(input(services: [claude(resetsAt: .distantFuture)])).right?.label,
            "Claude session 100 percent used, limit reached, open Claude"
        )
    }

    /// § 3.6: at most 34 pt, § 3.3: the text floor is 11. Measured in the font the ear draws.
    func testEveryNumberFitsTheEarInItsOwnFont() {
        let room = IslandEarRules.earWidth - 2 * IslandEarRules.numberInset
        XCTAssertLessThanOrEqual(IslandEarRules.earWidth, 34)
        for used in stride(from: 90.0, through: 100.0, by: 1.0) {
            for mode in [PercentDisplay.Mode.used, .remaining] {
                let lines = IslandEarCopy.numberLines(used, mode: mode, earHeight: 32)
                let size = IslandEarRules.numberSize(lines: lines)
                XCTAssertGreaterThanOrEqual(size, 11)
                let font = IslandEarRules.numberFont(size: size)
                for line in lines {
                    let width = (line as NSString).size(withAttributes: [.font: font]).width
                    XCTAssertLessThanOrEqual(width, room, "\(line) at \(size)")
                }
            }
        }
    }

    private func ears(
        _ state: IslandEarInput, onDisplays screens: [IslandScreen], earsOn: Bool = true, showInMenuBar: Bool? = nil
    ) -> IslandEars {
        IslandEarRules.ears(
            mood: state.mood, mode: state.mode, petOn: state.petOn, earsOn: earsOn, showInMenuBar: showInMenuBar,
            screens: screens, now: now, calendar: utc, locale: locale
        )
    }

    /// A lid opening or a notched display arriving changes nothing but the displays (Codex's plan
    /// review 4). An external whose menu bar hides carries no island, so no ears (spec 2026-11-03).
    func testAnEarShowsOnceANotchedDisplayArrivesWithNothingElseChanged() {
        let state = input(sessions: [waiting("a")])
        XCTAssertEqual(ears(state, onDisplays: [ScreenFixture.externalRightMenuBarHidden]), IslandEars.none)
        XCTAssertEqual(
            ears(state, onDisplays: [ScreenFixture.externalRightMenuBarHidden, ScreenFixture.builtIn]).left?.mark, .head
        )
        XCTAssertEqual(ears(state, onDisplays: [ScreenFixture.builtIn], earsOn: false), IslandEars.none)
    }

    func testTheDisplaysDecideTheItemAndTheEarsHeight() {
        let armed = input(keepAwake: .armed(deadline: now + 3_600, floorEnabled: true))
        XCTAssertEqual(ears(armed, onDisplays: [ScreenFixture.builtIn]).right?.mark, .moon, "hidden by default beside a notch")
        XCTAssertNil(ears(armed, onDisplays: [ScreenFixture.builtIn], showInMenuBar: true).right)
        let short = IslandScreen(
            id: 5, frame: ScreenFixture.builtIn.frame, visibleFrame: ScreenFixture.builtIn.visibleFrame, safeAreaTop: 27,
            auxiliaryLeftWidth: 663.5, auxiliaryRightWidth: 663.5
        )
        XCTAssertEqual(
            ears(input(services: [claude(week: 92)], mode: .remaining), onDisplays: [short]).right?.mark,
            .number(lines: ["8%"])
        )
    }

    func testTheHeadIsDrawnOnWholePixelsInsideTheEar() {
        let retina = IslandEarRules.headScale(earHeight: 32, backingScale: 2)
        XCTAssertEqual(retina.pixelsPerBead, 2, "whole pixels, and the head still fits")
        XCTAssertEqual(retina.points(beads: PetContract.earSize), 26)
        XCTAssertEqual(IslandEarRules.headScale(earHeight: 22, backingScale: 2).points(beads: PetContract.earSize), 13)
        let rect = IslandEarRules.headRect(in: CGRect(x: 10.5, y: 0, width: 34, height: 32), scale: retina)
        XCTAssertEqual(rect, CGRect(x: 14.5, y: 3, width: 26, height: 26))
    }

    // MARK: - On a display without a notch (spec 2026-11-03 § Virtual notch)

    /// The external's pill is 24 pt: too short for "8%" over "left", so the number alone.
    func testAnExternalDisplayAloneGetsTheEarsAtItsMenuBarsHeight() {
        let shown = ears(input(services: [claude(week: 92)], mode: .remaining), onDisplays: [ScreenFixture.externalRight])
        XCTAssertEqual(shown.left?.mark, .head)
        XCTAssertEqual(shown.right?.mark, .number(lines: ["8%"]))
    }

    /// With the MacBook attached the ears stay beside its notch, whichever display is listed first.
    func testWithTheMacBookAttachedTheEarsKeepItsNotchsHeight() {
        let shown = ears(
            input(services: [claude(week: 92)], mode: .remaining),
            onDisplays: IslandScreen.attached([ScreenFixture.externalRight, ScreenFixture.builtIn])
        )
        XCTAssertEqual(shown.right?.mark, .number(lines: ["8%", "left"]))
    }

    // MARK: - Every island display (spec 2026-11-03 § Ears and hint)

    private func earsByDisplay(
        _ state: IslandEarInput, onDisplays screens: [IslandScreen], earsOn: Bool = true
    ) -> [UInt32: IslandEars] {
        IslandEarRules.earsByDisplay(
            mood: state.mood, mode: state.mode, petOn: state.petOn, earsOn: earsOn, showInMenuBar: nil,
            screens: screens, now: now, calendar: utc, locale: locale
        )
    }

    func testEachIslandDisplayGetsTheEarsAtItsOwnHeight() {
        let byDisplay = earsByDisplay(
            input(services: [claude(week: 92)], mode: .remaining),
            onDisplays: IslandScreen.attached([ScreenFixture.builtIn, ScreenFixture.externalRight])
        )
        XCTAssertEqual(byDisplay[1]?.right?.mark, .number(lines: ["8%", "left"]))
        XCTAssertEqual(byDisplay[2]?.right?.mark, .number(lines: ["8%"]), "the external's pill is 24 pt")
    }

    func testTheEarsSayAndDoTheSameOnEveryDisplay() {
        let session = waiting("a")
        let byDisplay = earsByDisplay(
            input(sessions: [session]),
            onDisplays: IslandScreen.attached([ScreenFixture.builtIn, ScreenFixture.externalRight, ScreenFixture.externalLeft])
        )
        XCTAssertEqual(Set(byDisplay.keys), [1, 2, 3])
        for (id, ears) in byDisplay {
            XCTAssertEqual(ears.left?.mark, .head, "display \(id)")
            XCTAssertEqual(ears.left?.action, .jump(sessionID: session.id), "display \(id)")
            XCTAssertEqual(ears.left?.label, byDisplay[1]?.left?.label, "display \(id)")
        }
    }

    /// The pill goes with a hidden menu bar, and its ears with it; the other displays keep theirs.
    func testADisplayWhoseMenuBarHidesHasNoEarsAndTheOthersKeepTheirs() {
        let byDisplay = earsByDisplay(
            input(sessions: [waiting("a")]),
            onDisplays: IslandScreen.attached(
                [ScreenFixture.builtIn, ScreenFixture.externalRightMenuBarHidden, ScreenFixture.narrow1279]
            )
        )
        XCTAssertEqual(Set(byDisplay.keys), [1])
        XCTAssertEqual(byDisplay[1]?.left?.mark, .head)
    }

    func testWithTheEarsOffEveryDisplayKeepsItsPillButShowsNoEar() {
        let byDisplay = earsByDisplay(
            input(sessions: [waiting("a")]),
            onDisplays: IslandScreen.attached([ScreenFixture.builtIn, ScreenFixture.externalRight]),
            earsOn: false
        )
        XCTAssertEqual(byDisplay, [1: IslandEars.none, 2: IslandEars.none])
    }

    func testTheOneDisplayRuleIsThePrimaryDisplaysEars() {
        let state = input(services: [claude(week: 92)], mode: .remaining)
        let both = IslandScreen.attached([ScreenFixture.externalRight, ScreenFixture.builtIn])
        XCTAssertEqual(ears(state, onDisplays: both), earsByDisplay(state, onDisplays: both)[1])
        let external = [ScreenFixture.externalRight]
        XCTAssertEqual(ears(state, onDisplays: external), earsByDisplay(state, onDisplays: external)[2])
    }

    // MARK: - The head where it fits (spec 2026-11-03 § Ears and hint; review F2)

    /// 26 beads at one pixel each are 26 pt on a 1× display; at 2× one pixel a bead is 13 pt.
    func testTheHeadFitsAnEarOnlyWhereItsWholePixelsDo() {
        let cases: [(height: CGFloat, backing: CGFloat, fits: Bool)] = [
            (24, 1, false), (25, 1, false), (26, 1, true),
            (24, 2, true), (25, 2, true), (26, 2, true),
        ]
        for item in cases {
            XCTAssertEqual(
                IslandEarRules.headFits(earHeight: item.height, backingScale: item.backing), item.fits,
                "\(item.height) pt at \(item.backing)×"
            )
        }
    }

    /// The dot stands in for the head and still does what the ear says; a dot never morphs.
    func testWhereTheHeadDoesNotFitTheLeftEarShowsTheDotAndStillDoesWhatItSays() {
        let session = waiting("a")
        let small = ears(input(sessions: [session], earHeight: 24, backingScale: 1))
        XCTAssertEqual(small.left?.mark, .neutralDot)
        XCTAssertEqual(small.left?.action, .jump(sessionID: session.id))
        XCTAssertFalse(IslandEarMorph.eligible(mark: small.left?.mark, morphEligible: true, reduceMotion: false))
        XCTAssertEqual(ears(input(sessions: [session], earHeight: 24, backingScale: 2)).left?.mark, .head)
        XCTAssertEqual(ears(input(sessions: [session], earHeight: 26, backingScale: 1)).left?.mark, .head)
        XCTAssertEqual(ears(input(sessions: [session], pet: false, earHeight: 32, backingScale: 2)).left?.mark, .neutralDot)
    }

    /// A MacBook beside a 1× external: the head beside the MacBook's notch, the dot beside the pill.
    func testOnA1xExternalThePillGetsTheDotAndTheMacBookTheHead() {
        var external = ScreenFixture.externalRight
        external.backingScale = 1
        let byDisplay = earsByDisplay(
            input(sessions: [waiting("a")]), onDisplays: IslandScreen.attached([ScreenFixture.builtIn, external])
        )
        XCTAssertEqual(byDisplay[1]?.left?.mark, .head)
        XCTAssertEqual(byDisplay[2]?.left?.mark, .neutralDot)
    }
}
