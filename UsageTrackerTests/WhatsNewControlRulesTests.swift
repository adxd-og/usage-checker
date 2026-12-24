import XCTest
@testable import Omelette

/// Spec 2026-12-23 features 4.5 § F9, the table's Control column: a control that cannot be offered here
/// is left out, and the card says why where there is something to do about it.
final class WhatsNewControlRulesTests: XCTestCase {
    private func state(_ control: WhatsNewControl, _ facts: WhatsNewFacts) -> WhatsNewControlState {
        WhatsNewControlRules.state(control, facts)
    }

    /// The first copy is the Claude app's, the second a `claude` of its own.
    private func allowed(by versions: String...) -> ClaudeHookAllowance {
        let places = ["in the Claude app", "at ~/.local/bin/claude"]
        return ClaudeHookAllowance(copies: zip(places, versions).map { place, version in
            ClaudeHookAllowance.Copy(place: place, version: ClaudeVersion(version))
        })
    }

    private func hooks(
        _ status: HookInstallStatus, _ tier: ClaudeHookTier?, _ allowance: ClaudeHookAllowance? = nil
    ) -> WhatsNewFacts {
        WhatsNewFacts(
            hooks: ClaudeHooksInstall(status: status, tier: tier), allowedHooks: allowance ?? allowed(by: "2.1.335")
        )
    }

    private let update = WhatsNewControlState.Shape.button(title: "Update hooks", isBusy: false)

    /// "Update hooks, when the installed hooks are older."
    func testTheButtonIsOfferedOnlyWhereTheInstalledHooksAreOlder() {
        func button(_ facts: WhatsNewFacts) -> WhatsNewControlState.Shape? { state(.updateHooks, facts).shape }
        XCTAssertEqual(button(hooks(.installed, .base)), update)
        XCTAssertEqual(button(hooks(.installed, .errors)), update)
        XCTAssertEqual(button(hooks(.installed, .base, allowed(by: "2.1.78"))), update)
        XCTAssertEqual(button(hooks(.outdated, nil)), update, "no set of this build's")

        XCTAssertNil(button(hooks(.installed, .full)))
        XCTAssertNil(button(hooks(.installed, .full, allowed(by: "2.1.78"))), "Settings' Update takes hooks away there")
        XCTAssertNil(button(hooks(.installed, .errors, allowed(by: "2.1.90", "2.1.335"))), "the older copy decides")
        XCTAssertNil(button(hooks(.conflict("a file nobody can read"), nil)))
        XCTAssertNil(button(hooks(.notInstalled, nil)))
        XCTAssertNil(button(WhatsNewFacts()), "not read yet")
    }

    /// Settings › Integrations says it under the hooks, and the card says the same, by the same rule.
    func testTheLineUnderTheHooksIsTheOneSettingsShows() {
        let cases: [(WhatsNewFacts, String?)] = [
            (hooks(.installed, .base), "Update to show errors and interrupts"),
            (hooks(.installed, .errors), "Update to show interrupts"),
            (
                hooks(.installed, .errors, allowed(by: "2.1.90", "2.1.335")),
                "Claude Code 2.1.90 in the Claude app is older and keeps interrupts off."
            ),
            (
                hooks(.installed, .full, allowed(by: "2.1.90")),
                "Claude Code 2.1.90 does not know all of these hooks. Update writes the ones it knows."
            ),
            (hooks(.installed, .errors, allowed(by: "2.1.90")), nil),
            (hooks(.installed, .full), nil),
        ]
        for (facts, line) in cases {
            let note = state(.updateHooks, facts).note
            XCTAssertEqual(note?.text, line)
            XCTAssertEqual(
                note,
                IntegrationsSettingsCopy.claudeHooksOffer(installed: facts.hooks?.tier, allowed: facts.allowedHooks)
            )
        }
    }

    func testWithNoHooksTheCardSaysWhatTheyBringAndWhereTheyAre() {
        XCTAssertEqual(
            state(.updateHooks, hooks(.notInstalled, nil)),
            WhatsNewControlState(note: SettingsCaption(
                text: "A row can say what ended a turn once Claude Code's hooks are installed, in Settings › Integrations.",
                token: .secondary
            ))
        )
    }

    func testTheButtonWaitsWhileAnUpdateIsReadBack() {
        var facts = hooks(.installed, .base)
        facts.hooksAreUpdating = true
        XCTAssertEqual(state(.updateHooks, facts).shape, .button(title: "Update hooks", isBusy: true))
    }

    func testAnUpdateThatWorkedSaysSoAndOneThatFailedSaysWhy() {
        var done = hooks(.installed, .full)
        done.hooksWereUpdated = true
        XCTAssertEqual(
            state(.updateHooks, done),
            WhatsNewControlState(note: SettingsCaption(text: "The hooks are up to date.", token: .secondary))
        )
        var held = hooks(.installed, .errors, allowed(by: "2.1.90", "2.1.335"))
        held.hooksWereUpdated = true
        XCTAssertEqual(
            state(.updateHooks, held).note?.text,
            "Claude Code 2.1.90 in the Claude app is older and keeps interrupts off.", "Settings' line says more"
        )
        var failed = hooks(.installed, .base)
        failed.hooksError = "No room on the disk."
        XCTAssertEqual(state(.updateHooks, failed).shape, update)
        XCTAssertEqual(state(.updateHooks, failed).error, "No room on the disk.")
        var broken = hooks(.conflict("a file nobody can read"), nil)
        broken.hooksError = "The file isn't valid."
        XCTAssertEqual(
            state(.updateHooks, broken), WhatsNewControlState(error: "The file isn't valid."),
            "the failure is still said once the file cannot be read"
        )
    }

    /// Settings draws the timing alerts only to someone who wants to hear of limits at all.
    func testTheLimitAlertsSwitchIsLeftOutWhileLimitAlertsAreOff() {
        XCTAssertEqual(
            state(.limitAlerts, WhatsNewFacts(offersTiming: false, limitAlerts: true, access: .denied)),
            WhatsNewControlState(note: SettingsCaption(
                text: "\"Notify when limits get close\" is off in Settings › Notifications, so this alert is not sent.",
                token: .secondary
            ))
        )
        for isOn in [true, false] {
            XCTAssertEqual(
                state(.limitAlerts, WhatsNewFacts(limitAlerts: isOn)), WhatsNewControlState(shape: .toggle)
            )
        }
    }

    func testTheLimitAlertsSwitchSaysWhenMacOSWouldNotShowTheAlert() {
        func note(_ access: NotificationAccess?, isOn: Bool = true) -> SettingsCaption? {
            state(.limitAlerts, WhatsNewFacts(limitAlerts: isOn, access: access)).note
        }
        XCTAssertEqual(
            note(.denied),
            SettingsCaption(text: "macOS blocks Brioche's notifications: see Settings › Notifications.", token: .warning)
        )
        XCTAssertEqual(
            note(.quiet)?.text, "macOS delivers Brioche's notifications silently: see Settings › Notifications."
        )
        XCTAssertEqual(
            note(.notAsked)?.text,
            "macOS has not been asked about Brioche's notifications: see Settings › Notifications."
        )
        XCTAssertNil(note(.allowed))
        XCTAssertNil(note(nil), "not read yet")
        XCTAssertNil(note(.denied, isOn: false), "nothing is sent to miss")
        XCTAssertEqual(state(.limitAlerts, WhatsNewFacts(limitAlerts: true, access: .denied)).shape, .toggle)
    }

    /// The line is Settings' own: a key macOS would not give, and the switch it depends on.
    func testTheKeysSwitchSaysWhatItSaysInSettings() {
        for isOn in [true, false] {
            XCTAssertEqual(
                state(.answerKeys, WhatsNewFacts(answerKeys: isOn)), WhatsNewControlState(shape: .toggle)
            )
        }
        let refusals = [Hotkey.allow: Hotkey.takenStatus]
        let refused = state(.answerKeys, WhatsNewFacts(answerKeys: true, refusals: refusals))
        XCTAssertEqual(refused.shape, .toggle)
        XCTAssertNotNil(refused.note)
        XCTAssertEqual(refused.note, HotkeyCopy.answersNote(isOn: true, requestsAreHeld: true, refusals: refusals))
        let unheld = state(.answerKeys, WhatsNewFacts(answerKeys: true, requestsAreHeld: false))
        XCTAssertNotNil(unheld.note)
        XCTAssertEqual(unheld.note, HotkeyCopy.answersNote(isOn: true, requestsAreHeld: false, refusals: [:]))
    }

    func testTheHeatGuardIsASwitchWithNothingUnderIt() {
        XCTAssertEqual(state(.heatGuard, WhatsNewFacts()), WhatsNewControlState(shape: .toggle))
    }
}
