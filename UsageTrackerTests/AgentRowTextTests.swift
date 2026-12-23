import XCTest
@testable import Omelette

final class AgentRowTextTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_700_000_000)
    private let iTerm = AgentHostInfo(pid: 4242, bundleID: "com.googlecode.iterm2", tty: "/dev/ttys004")
    private func at(_ minutesAgo: Double) -> Date { now.addingTimeInterval(-minutesAgo * 60) }

    // MARK: subtitle

    func testSubtitlePrefersTheActivity() {
        let session = Fixture.agentSession(state: .needsYou, activity: "Bash: xcodegen generate")
        XCTAssertEqual(AgentRowText.subtitle(for: session), "Bash: xcodegen generate")
    }

    func testSubtitleFallsBackToTheStatePhrase() {
        XCTAssertEqual(AgentRowText.subtitle(for: Fixture.agentSession(state: .needsYou)), "Needs you")
        XCTAssertEqual(AgentRowText.subtitle(for: Fixture.agentSession(state: .working)), "Working")
        XCTAssertEqual(AgentRowText.subtitle(for: Fixture.agentSession(state: .done)), "Done")
        XCTAssertEqual(AgentRowText.subtitle(for: Fixture.agentSession(state: .idle)), "Idle")
    }

    func testBlankActivityCountsAsNoActivity() {
        let session = Fixture.agentSession(state: .working, activity: "   ")
        XCTAssertEqual(AgentRowText.subtitle(for: session), "Working")
    }

    func testApproximateSessionsAreMarked() {
        let scanned = Fixture.agentSession(state: .working, activity: "Edit: WalletView.swift", isApproximate: true)
        XCTAssertEqual(AgentRowText.subtitle(for: scanned), "≈ Edit: WalletView.swift")
        XCTAssertEqual(AgentRowText.subtitle(for: Fixture.agentSession(state: .idle, isApproximate: true)), "≈ Idle")
    }

    /// Provider-tab rows have no group heading above them, so the state is spelled
    /// out in front of the activity (mockup: "Needs you · Bash: xcodegen generate").
    func testProviderTabRowsPrefixTheStateToTheActivity() {
        let session = Fixture.agentSession(state: .needsYou, activity: "Bash: xcodegen generate")
        XCTAssertEqual(AgentRowText.subtitle(for: session, showsState: true), "Needs you · Bash: xcodegen generate")
        XCTAssertEqual(AgentRowText.subtitle(for: Fixture.agentSession(state: .working), showsState: true), "Working")
        let scanned = Fixture.agentSession(state: .working, activity: "Edit: A.swift", isApproximate: true)
        XCTAssertEqual(AgentRowText.subtitle(for: scanned, showsState: true), "≈ Working · Edit: A.swift")
    }

    /// The title of the dashboard's row already says "Needs you" (UX pass 2026-12-23 § U1, S20):
    /// with nothing else to show, the second line names the reason.
    func testAWaitingRowWithNoActivityNamesTheReasonUnderTheTitle() {
        var waiting = Fixture.agentSession(state: .needsYou)
        XCTAssertEqual(AgentRowText.rowSubtitle(for: waiting, providerTab: false), "Waiting for your approval")
        waiting.attention = .question(count: 1, multiSelect: false)
        XCTAssertEqual(AgentRowText.rowSubtitle(for: waiting, providerTab: false), "Waiting for your answer")
        waiting.attention = .plan
        XCTAssertEqual(AgentRowText.rowSubtitle(for: waiting, providerTab: true), "Waiting for you to read its plan")
    }

    // MARK: elapsed

    func testElapsedForLiveStatesIsADuration() {
        XCTAssertEqual(AgentRowText.elapsed(since: at(0.5), now: now, state: .working), "now")
        XCTAssertEqual(AgentRowText.elapsed(since: at(1), now: now, state: .working), "1m")
        XCTAssertEqual(AgentRowText.elapsed(since: at(14), now: now, state: .needsYou), "14m")
        XCTAssertEqual(AgentRowText.elapsed(since: at(125), now: now, state: .working), "2h 5m")
        XCTAssertEqual(AgentRowText.elapsed(since: at(60 * 26), now: now, state: .working), "1d 2h")
    }

    /// Spec 2026-12-23 UX pass § U5, S31: what is seen and what is heard are one length.
    func testVoiceOverHearsTheSameLengthTheRowShows() {
        func spoken(_ minutes: Double, _ state: AgentState) -> String {
            AgentRowText.spokenElapsed(since: at(minutes), now: now, state: state)
        }
        XCTAssertEqual(spoken(0.5, .working), "for less than a minute")
        XCTAssertEqual(spoken(125, .working), "for 2 hours 5 minutes")
        XCTAssertEqual(spoken(60 * 26, .working), "for 1 day 2 hours")
        XCTAssertEqual(spoken(0.5, .done), "just now")
        XCTAssertEqual(spoken(90, .idle), "1 hour ago")
    }

    func testElapsedForFinishedStatesReadsAsThePast() {
        XCTAssertEqual(AgentRowText.elapsed(since: at(5), now: now, state: .done), "5m ago")
        XCTAssertEqual(AgentRowText.elapsed(since: at(90), now: now, state: .idle), "1h ago")
        XCTAssertEqual(AgentRowText.elapsed(since: at(0.2), now: now, state: .done), "just now")
    }

    /// Hook timestamps come from another process; a clock skew must not print "-3m".
    func testElapsedNeverGoesNegative() {
        XCTAssertEqual(AgentRowText.elapsed(since: now.addingTimeInterval(120), now: now, state: .working), "now")
    }

    // MARK: accessibility

    func testAccessibilityLabelCombinesEverything() {
        let session = Fixture.agentSession(
            projectName: "Usage tracker", state: .needsYou,
            activity: "Bash: xcodegen generate", stateSince: at(1)
        )
        XCTAssertEqual(
            AgentRowText.accessibilityLabel(for: session, now: now),
            "Usage tracker, Claude Code, Needs you, Bash: xcodegen generate, for 1 minute"
        )
    }

    func testAccessibilityLabelWithoutActivity() {
        let session = Fixture.agentSession(source: .codex, projectName: "orion-gemini", state: .done, stateSince: at(5))
        XCTAssertEqual(
            AgentRowText.accessibilityLabel(for: session, now: now),
            "orion-gemini, Codex, Done, 5 minutes ago"
        )
    }

    func testAccessibilityLabelSaysApproximateInsteadOfPrintingTheSymbol() {
        let session = Fixture.agentSession(
            projectName: "Jaravis", state: .working,
            activity: "editing WalletView.swift", stateSince: at(14), isApproximate: true
        )
        XCTAssertEqual(
            AgentRowText.accessibilityLabel(for: session, now: now),
            "Jaravis, Claude Code, Working, approximately editing WalletView.swift, for 14 minutes"
        )
    }

    // MARK: permission buttons

    func testTheButtonsAppearOnlyForAHeldClaudeRequest() {
        XCTAssertTrue(
            AgentRowText.permissionButtonsVisible(pendingPermissionID: "0f1e2d3c", source: .claude)
        )
    }

    func testARowWithNoHeldRequestOffersNoButtons() {
        XCTAssertFalse(AgentRowText.permissionButtonsVisible(pendingPermissionID: nil, source: .claude))
        XCTAssertFalse(AgentRowText.permissionButtonsVisible(pendingPermissionID: "", source: .claude))
        XCTAssertFalse(AgentRowText.permissionButtonsVisible(pendingPermissionID: "   ", source: .claude))
    }

    func testCodexOffersButtonsOnceItsRequestIsHeld() {
        // Codex has its own PermissionRequest hook since 2.4, and the broker holds
        // its requests exactly like Claude's. The id is what decides: only a request
        // the app is actually holding has one.
        XCTAssertTrue(
            AgentRowText.permissionButtonsVisible(pendingPermissionID: "0f1e2d3c", source: .codex)
        )
        XCTAssertFalse(AgentRowText.permissionButtonsVisible(pendingPermissionID: nil, source: .codex))
        XCTAssertFalse(AgentRowText.permissionButtonsVisible(pendingPermissionID: "  ", source: .codex))
    }

    // MARK: the expanded block

    func testAChevronAppearsOnlyWhenThereIsSomethingToExpand() {
        XCTAssertTrue(AgentRowText.detailIsExpandable("rm -rf build/DerivedData"))
        XCTAssertTrue(AgentRowText.detailIsExpandable("Tabs or spaces?\n• Tabs"))
        XCTAssertFalse(AgentRowText.detailIsExpandable(nil))
        XCTAssertFalse(AgentRowText.detailIsExpandable(""))
        XCTAssertFalse(AgentRowText.detailIsExpandable("   \n "))
        XCTAssertFalse(AgentRowText.detailIsExpandable(" \t\n\n\t "))
        XCTAssertTrue(AgentRowText.detailIsExpandable("\u{A0}"), "any other space is a character of the detail")
        XCTAssertTrue(AgentRowText.detailIsExpandable(" \u{200B}\n"))
        XCTAssertTrue(AgentRowText.detailIsExpandable(" \r\n"), "and so is a carriage return")
    }

    func testTheRowsControlsHaveTheirWordsInOnePlace() {
        XCTAssertEqual(AgentRowText.allowTitle, "Allow")
        XCTAssertEqual(AgentRowText.denyTitle, "Deny")
        XCTAssertEqual(
            AgentRowText.jumpHint(for: Fixture.agentSession(host: iTerm)), "Brings the window running this session to the front"
        )
        XCTAssertEqual(AgentRowText.disclosureLabel(expanded: false), "Show the full text")
        XCTAssertEqual(AgentRowText.disclosureLabel(expanded: true), "Hide the full text")
    }

    // MARK: where the answer goes

    func testARowWaitingOnAQuestionSaysTheAnswerIsTypedInTheTerminal() {
        var waiting = Fixture.agentSession(projectName: "Usage tracker", state: .needsYou, activity: "Question: Tabs or spaces?", host: iTerm)
        waiting.attention = .question(count: 1, multiSelect: false)
        XCTAssertEqual(AgentRowText.jumpHelp(for: waiting), "Click to go to the terminal and answer")

        var planning = Fixture.agentSession(projectName: "Usage tracker", state: .needsYou, host: iTerm)
        planning.attention = .plan
        XCTAssertEqual(AgentRowText.jumpHelp(for: planning), "Click to go to the terminal and answer")
    }

    func testAHeldRequestToAskSaysWhatAllowActuallyDoes() {
        // Both at once: Codex holds a `PermissionRequest` for the question tool, so
        // the row has Allow / Deny *and* an open question. Allow only lets the agent
        // ask — the answer is still typed in the terminal.
        var asking = Fixture.agentSession(projectName: "Usage tracker", state: .needsYou, activity: "Question: Tabs or spaces?")
        asking.attention = .question(count: 1, multiSelect: false)
        asking.pendingPermissionID = "req-1"
        XCTAssertEqual(AgentRowText.jumpHelp(for: asking), "Allow lets the agent ask; then answer in the terminal")

        var planning = Fixture.agentSession(projectName: "Usage tracker", state: .needsYou)
        planning.attention = .plan
        planning.pendingPermissionID = "req-2"
        XCTAssertEqual(AgentRowText.jumpHelp(for: planning), "Allow lets the agent ask; then answer in the terminal")
    }

    func testEveryOtherRowKeepsTheJumpWording() {
        var held = Fixture.agentSession(projectName: "Usage tracker", state: .needsYou, activity: "Clear the derived data", host: iTerm)
        held.pendingPermissionID = "req-3"
        XCTAssertEqual(AgentRowText.jumpHelp(for: held), "Jump to Usage tracker", "a plain hold is answered on the row")

        let working = Fixture.agentSession(projectName: "Usage tracker", state: .working, host: iTerm)
        XCTAssertEqual(AgentRowText.jumpHelp(for: working), "Jump to Usage tracker")
    }

    /// UX pass 2026-12-23 § U1, O25: a row read from a log file has no terminal to jump to, and
    /// neither has a session whose hooks named none, over ssh for example.
    func testARowWhoseTerminalIsNotKnownSaysItOpensTheFolder() {
        let guessed = Fixture.agentSession(state: .working, isApproximate: true)
        let overSSH = Fixture.agentSession(state: .working)
        for row in [guessed, overSSH] {
            XCTAssertEqual(AgentRowText.jumpHelp(for: row), "Opens the project folder: its terminal isn't known")
            XCTAssertEqual(AgentRowText.jumpHint(for: row), "Opens the project folder in Finder")
        }
    }

    func testAQuestionInATerminalNobodyKnowsDoesNotSendTheUserThere() {
        var asking = Fixture.agentSession(state: .needsYou, activity: "Question: Tabs or spaces?")
        asking.attention = .question(count: 1, multiSelect: false)
        XCTAssertEqual(AgentRowText.jumpHelp(for: asking), "Opens the project folder: its terminal isn't known")
    }

    /// The scan can know the terminal of a session it only guesses the state of.
    func testAGuessedRowWithAKnownTerminalStillJumps() {
        let guessed = Fixture.agentSession(projectName: "alpha", state: .working, host: iTerm, isApproximate: true)
        XCTAssertEqual(AgentRowText.jumpHelp(for: guessed), "Jump to alpha")
        XCTAssertEqual(AgentRowText.jumpHint(for: guessed), "Brings the window running this session to the front")
    }
}
