import XCTest
@testable import Omelette

/// `SettingsStore` writes to the host app's real preferences domain, so the whole
/// domain is captured before each test and put back afterwards — a test must not
/// leave the user's settings reset.
/// Not `@MainActor` at class level: XCTest's `setUp`/`tearDown` are nonisolated, so
/// only the bodies that touch `SettingsStore` are hopped onto the main actor.
final class SettingsStoreTests: XCTestCase {
    private var savedDomain: [String: Any]?
    private var domainName: String {
        Bundle.main.bundleIdentifier ?? "com.usagetracker.app"
    }

    override func setUp() {
        super.setUp()
        savedDomain = UserDefaults.standard.persistentDomain(forName: domainName)
    }

    override func tearDown() {
        AppDomainRestore.restore(savedDomain, domainName: domainName)
        super.tearDown()
    }

    /// Every stored setting moved off its default, so a `resetToDefaults()` that
    /// forgets one leaves a visible difference.
    @MainActor
    private func scrambleEverything(_ s: SettingsStore) {
        s.refreshIntervalSeconds = 300
        s.anthropicBetaHeader = "oauth-1999-01-01"
        s.preferAdminWhenAvailable = !SettingsStore.Defaults.preferAdminWhenAvailable
        s.claudeProviderEnabled = !SettingsStore.Defaults.claudeProviderEnabled
        s.codexProviderEnabled = !SettingsStore.Defaults.codexProviderEnabled
        s.antigravityProviderEnabled = !SettingsStore.Defaults.antigravityProviderEnabled
        s.grokProviderEnabled = !SettingsStore.Defaults.grokProviderEnabled
        s.mistralProviderEnabled = !SettingsStore.Defaults.mistralProviderEnabled
        s.claudeWeeklyBudgetUSD = 250
        s.notificationsEnabled = !SettingsStore.Defaults.notificationsEnabled
        s.threshold80 = 55
        s.threshold95 = 99
        s.providerProblemsEnabled = !SettingsStore.Defaults.providerProblemsEnabled
        s.paceAlertsEnabled = !SettingsStore.Defaults.paceAlertsEnabled
        s.paceAlertLeadMinutes = 15
        s.resetAlertsEnabled = !SettingsStore.Defaults.resetAlertsEnabled
        s.unusedWeekAlertsEnabled = !SettingsStore.Defaults.unusedWeekAlertsEnabled
        s.quietHoursEnabled = !SettingsStore.Defaults.quietHoursEnabled
        s.quietHoursStart = 3
        s.quietHoursEnd = 4
        s.dailySummaryEnabled = !SettingsStore.Defaults.dailySummaryEnabled
        s.dailySummaryHour = 17
        s.lastDailySummaryDay = "2026-01-01T00:00:00Z"
        s.menuBarHiddenServicesRaw = "codex,gemini"
        s.menuBarNumberMode = .never
        s.showsRemaining = !SettingsStore.Defaults.showsRemaining
        s.hasSeenOnboarding = !SettingsStore.Defaults.hasSeenOnboarding
        s.hasOpenedIslandAfterUpdate = !SettingsStore.Defaults.hasOpenedIslandAfterUpdate
        s.agentsNotifyNeedsYou = !SettingsStore.Defaults.agentsNotifyNeedsYou
        s.agentsNeedsYouBypassQuietHours = !SettingsStore.Defaults.agentsNeedsYouBypassQuietHours
        s.agentsNotifyDone = !SettingsStore.Defaults.agentsNotifyDone
        s.agentsShowInMenuBar = !SettingsStore.Defaults.agentsShowInMenuBar
        s.agentsAnswerPermissions = !SettingsStore.Defaults.agentsAnswerPermissions
        s.agentsHooksPromptDismissed = !SettingsStore.Defaults.agentsHooksPromptDismissed
        s.agentsHooksPromptNotified = !SettingsStore.Defaults.agentsHooksPromptNotified
        s.keepAwakeFloorEnabled = !SettingsStore.Defaults.keepAwakeFloorEnabled
        s.keepAwakeThermalGuardEnabled = !SettingsStore.Defaults.keepAwakeThermalGuardEnabled
        s.keepAwakeDurationMinutes = 1_470
        s.showInMenuBar = true
        s.virtualNotchEnabled = !SettingsStore.Defaults.virtualNotchEnabled
        s.petEnabled = !SettingsStore.Defaults.petEnabled
        s.earsEnabled = !SettingsStore.Defaults.earsEnabled
        s.petChoice = PetChoice(animal: "raccoon", palette: "brown")
        s.agentsCPUScale = .wholeMac
        s.answerHotkeysEnabled = !SettingsStore.Defaults.answerHotkeysEnabled
        s.islandHotkeyEnabled = !SettingsStore.Defaults.islandHotkeyEnabled

        // Preferences that live outside this object but are still preferences. Written
        // by key rather than through the state objects, so the scramble doesn't kick off
        // a dashboard reload against the developer's real history log.
        UserDefaults.standard.set("codex", forKey: DashboardState.selectionKey)
        UserDefaults.standard.set("grok", forKey: "selectedProviderTab")
        UserDefaults.standard.set(BucketKind.session.rawValue, forKey: LimitsRules.windowKey)
        UserDefaults.standard.set("claude=projects", forKey: LimitsRules.groupingKey)
        UserDefaults.standard.set("all=812/161", forKey: PopoverHeightRules.fixedHeightsKey)
        UserDefaults.standard.set(["claude:five_hour": 95], forKey: UsageNotifier.firedLevelsKey)
        UserDefaults.standard.set(["claude": "provider-problem:1:claude"], forKey: UsageNotifier.providerProblemsKey)
        UserDefaults.standard.set(["claude:seven_day": ["seenAt": 1_798_034_700.0]], forKey: UsageNotifier.usedUpWindowsKey)
        UserDefaults.standard.set(
            ["reset:claude:five_hour": Date().timeIntervalSince1970],
            forKey: UsageNotifier.firedWindowsKey
        )
    }

    @MainActor
    private func assertAllDefaults(_ s: SettingsStore, _ message: String = "") {
        XCTAssertEqual(s.refreshIntervalSeconds, SettingsStore.Defaults.refreshIntervalSeconds, message)
        XCTAssertEqual(s.anthropicBetaHeader, SettingsStore.Defaults.anthropicBetaHeader, message)
        XCTAssertEqual(s.preferAdminWhenAvailable, SettingsStore.Defaults.preferAdminWhenAvailable, message)
        XCTAssertEqual(s.claudeProviderEnabled, SettingsStore.Defaults.claudeProviderEnabled, message)
        XCTAssertEqual(s.codexProviderEnabled, SettingsStore.Defaults.codexProviderEnabled, message)
        XCTAssertEqual(s.antigravityProviderEnabled, SettingsStore.Defaults.antigravityProviderEnabled, message)
        XCTAssertEqual(s.grokProviderEnabled, SettingsStore.Defaults.grokProviderEnabled, message)
        XCTAssertEqual(s.mistralProviderEnabled, SettingsStore.Defaults.mistralProviderEnabled, message)
        XCTAssertEqual(s.claudeWeeklyBudgetUSD, SettingsStore.Defaults.claudeWeeklyBudgetUSD, message)
        XCTAssertEqual(s.notificationsEnabled, SettingsStore.Defaults.notificationsEnabled, message)
        XCTAssertEqual(s.threshold80, SettingsStore.Defaults.threshold80, message)
        XCTAssertEqual(s.threshold95, SettingsStore.Defaults.threshold95, message)
        XCTAssertEqual(s.providerProblemsEnabled, SettingsStore.Defaults.providerProblemsEnabled, message)
        XCTAssertEqual(s.paceAlertsEnabled, SettingsStore.Defaults.paceAlertsEnabled, message)
        XCTAssertEqual(s.paceAlertLeadMinutes, SettingsStore.Defaults.paceAlertLeadMinutes, message)
        XCTAssertEqual(s.resetAlertsEnabled, SettingsStore.Defaults.resetAlertsEnabled, message)
        XCTAssertEqual(s.unusedWeekAlertsEnabled, SettingsStore.Defaults.unusedWeekAlertsEnabled, message)
        XCTAssertEqual(s.quietHoursEnabled, SettingsStore.Defaults.quietHoursEnabled, message)
        XCTAssertEqual(s.quietHoursStart, SettingsStore.Defaults.quietHoursStart, message)
        XCTAssertEqual(s.quietHoursEnd, SettingsStore.Defaults.quietHoursEnd, message)
        XCTAssertEqual(s.dailySummaryEnabled, SettingsStore.Defaults.dailySummaryEnabled, message)
        XCTAssertEqual(s.dailySummaryHour, SettingsStore.Defaults.dailySummaryHour, message)
        XCTAssertEqual(s.lastDailySummaryDay, SettingsStore.Defaults.lastDailySummaryDay, message)
        XCTAssertEqual(s.menuBarHiddenServicesRaw, SettingsStore.Defaults.menuBarHiddenServicesRaw, message)
        XCTAssertEqual(s.menuBarNumberMode, SettingsStore.Defaults.menuBarNumberMode, message)
        XCTAssertEqual(s.showsRemaining, SettingsStore.Defaults.showsRemaining, message)
        XCTAssertEqual(s.hasSeenOnboarding, SettingsStore.Defaults.hasSeenOnboarding, message)
        XCTAssertEqual(s.hasOpenedIslandAfterUpdate, SettingsStore.Defaults.hasOpenedIslandAfterUpdate, message)
        XCTAssertEqual(s.agentsNotifyNeedsYou, SettingsStore.Defaults.agentsNotifyNeedsYou, message)
        XCTAssertEqual(s.agentsNeedsYouBypassQuietHours, SettingsStore.Defaults.agentsNeedsYouBypassQuietHours, message)
        XCTAssertEqual(s.agentsNotifyDone, SettingsStore.Defaults.agentsNotifyDone, message)
        XCTAssertEqual(s.agentsShowInMenuBar, SettingsStore.Defaults.agentsShowInMenuBar, message)
        XCTAssertEqual(s.agentsAnswerPermissions, SettingsStore.Defaults.agentsAnswerPermissions, message)
        XCTAssertEqual(s.agentsHooksPromptDismissed, SettingsStore.Defaults.agentsHooksPromptDismissed, message)
        XCTAssertEqual(s.agentsHooksPromptNotified, SettingsStore.Defaults.agentsHooksPromptNotified, message)
        XCTAssertEqual(s.keepAwakeFloorEnabled, SettingsStore.Defaults.keepAwakeFloorEnabled, message)
        XCTAssertEqual(s.keepAwakeThermalGuardEnabled, SettingsStore.Defaults.keepAwakeThermalGuardEnabled, message)
        XCTAssertEqual(s.keepAwakeDurationMinutes, SettingsStore.Defaults.keepAwakeDurationMinutes, message)
        XCTAssertNil(s.showInMenuBar, message)
        XCTAssertNil(UserDefaults.standard.object(forKey: SettingsStore.showInMenuBarKey), message)
        XCTAssertEqual(s.virtualNotchEnabled, SettingsStore.Defaults.virtualNotchEnabled, message)
        XCTAssertNil(UserDefaults.standard.object(forKey: SettingsStore.virtualNotchEnabledKey), message)
        XCTAssertEqual(s.petEnabled, SettingsStore.Defaults.petEnabled, message)
        XCTAssertEqual(s.earsEnabled, SettingsStore.Defaults.earsEnabled, message)
        XCTAssertEqual(s.petChoice, SettingsStore.Defaults.petChoice, message)
        XCTAssertEqual(s.answerHotkeysEnabled, SettingsStore.Defaults.answerHotkeysEnabled, message)
        XCTAssertEqual(s.islandHotkeyEnabled, SettingsStore.Defaults.islandHotkeyEnabled, message)

        XCTAssertEqual(DashboardState.shared.selectedService, DashboardState.defaultService, message)
        XCTAssertNil(UserDefaults.standard.string(forKey: "selectedProviderTab"), message)
        XCTAssertNil(UserDefaults.standard.dictionary(forKey: UsageNotifier.firedLevelsKey), message)
        XCTAssertNil(UserDefaults.standard.dictionary(forKey: UsageNotifier.firedWindowsKey), message)
        XCTAssertNil(UserDefaults.standard.dictionary(forKey: UsageNotifier.providerProblemsKey), message)
        XCTAssertNil(UserDefaults.standard.dictionary(forKey: UsageNotifier.usedUpWindowsKey), message)
        XCTAssertNil(UserDefaults.standard.string(forKey: LimitsRules.windowKey), message)
        XCTAssertNil(UserDefaults.standard.string(forKey: LimitsRules.groupingKey), message)
    }

    @MainActor
    func testResetPutsEverySettingBackToItsDefault() {
        let settings = SettingsStore.shared
        scrambleEverything(settings)

        // Sanity: the scramble really did move things, so the assertions below mean something.
        XCTAssertNotEqual(settings.refreshIntervalSeconds, SettingsStore.Defaults.refreshIntervalSeconds)
        XCTAssertNotEqual(settings.menuBarNumberMode, SettingsStore.Defaults.menuBarNumberMode)
        XCTAssertNotEqual(settings.hasSeenOnboarding, SettingsStore.Defaults.hasSeenOnboarding)
        XCTAssertEqual(UserDefaults.standard.string(forKey: DashboardState.selectionKey), "codex")

        settings.resetToDefaults()

        assertAllDefaults(settings, "a setting survived resetToDefaults()")
    }

    /// Spec 2026-12-23 UX pass § U2, O32: 4.4.0 could store the first warning above the final one.
    @MainActor
    func testWarningsStoredCrossedArePutRightInTheStore() {
        let settings = SettingsStore.shared
        settings.threshold80 = 90
        settings.threshold95 = 85

        settings.healWarnings()

        XCTAssertEqual(settings.threshold80, 80)
        XCTAssertEqual(settings.threshold95, 85, "the final one stands")
        settings.threshold95 = 91
        XCTAssertEqual(settings.firstWarning, 80, "only the row that was pressed moves")

        settings.threshold80 = 55
        settings.healWarnings()
        XCTAssertEqual(settings.threshold80, 55, "a pair in order is left alone")
    }

    /// `defaults write` reaches numbers no stepper or menu can store: they are read into their range at
    /// once, and put right in the store as it is made.
    @MainActor
    func testNumbersStoredOutsideTheirRangeAreReadIntoItAndPutRight() {
        let settings = SettingsStore.shared
        for (first, final, hour, expected) in [
            (-5, 1, -3, [50, 80, 0]), (100_000, 100_000, 30, [90, 99, 23]), (80, 1, 24, [75, 80, 23]),
        ] {
            settings.threshold80 = first
            settings.threshold95 = final
            settings.dailySummaryHour = hour
            XCTAssertEqual([settings.firstWarning, settings.finalWarning, settings.summaryHour], expected)
            XCTAssertEqual(settings.finalWarningPercent, Double(expected[1]))

            settings.healWarnings()
            settings.healSummaryHour()

            XCTAssertEqual([settings.threshold80, settings.threshold95, settings.dailySummaryHour], expected)
        }
    }

    /// Spec 2026-12-23 features 4.5 § F6: each switch of the page is one field of what the step is
    /// handed. What a field governs is `LimitAlertStepTests`' and `LimitAlertRulesTests`' question.
    @MainActor
    func testEachAlertSwitchMovesOnlyItsOwnFieldOfTheStep() {
        let settings = SettingsStore.shared
        let switches: [(stored: ReferenceWritableKeyPath<SettingsStore, Bool>, field: WritableKeyPath<LimitAlertSettings, Bool>)] = [
            (\.notificationsEnabled, \.limits),
            (\.resetAlertsEnabled, \.reset),
            (\.paceAlertsEnabled, \.pace),
            (\.unusedWeekAlertsEnabled, \.unusedWeek),
        ]
        for one in switches { settings[keyPath: one.stored] = false }
        let off = LimitAlertSettings(settings)
        for one in switches {
            XCTAssertFalse(off[keyPath: one.field])
            settings[keyPath: one.stored] = true
            var expected = off
            expected[keyPath: one.field] = true
            XCTAssertEqual(LimitAlertSettings(settings), expected)
            settings[keyPath: one.stored] = false
        }
        settings.threshold80 = 70
        settings.threshold95 = 90
        XCTAssertEqual([LimitAlertSettings(settings).firstWarning, LimitAlertSettings(settings).finalWarning], [70, 90])
    }

    @MainActor
    func testNumbersInsideTheirRangeAreNeverRewritten() {
        let settings = SettingsStore.shared
        for (first, final, hour) in [(50, 80, 0), (83, 90, 7), (90, 99, 23)] {
            settings.threshold80 = first
            settings.threshold95 = final
            settings.dailySummaryHour = hour
            settings.healWarnings()
            settings.healSummaryHour()
            XCTAssertEqual([settings.threshold80, settings.threshold95, settings.dailySummaryHour], [first, final, hour])
        }

        // Nothing stored: a write, even of the same number, would leave the key behind.
        let keys = ["threshold80", "threshold95", "dailySummaryHour"]
        keys.forEach(UserDefaults.standard.removeObject)
        settings.healWarnings()
        settings.healSummaryHour()
        XCTAssertEqual(keys.filter { UserDefaults.standard.object(forKey: $0) != nil }, [])
    }

    /// The five the reset used to walk straight past. They aren't `@AppStorage`
    /// properties on this object, which is exactly why they were missed.
    @MainActor
    func testResetAlsoForgetsTheChoicesStoredOutsideThisObject() {
        let settings = SettingsStore.shared
        scrambleEverything(settings)

        settings.resetToDefaults()

        XCTAssertEqual(
            DashboardState.shared.selectedService, "claude",
            "the dashboard stayed on whichever provider was picked"
        )
        XCTAssertNil(
            UserDefaults.standard.string(forKey: "selectedProviderTab"),
            "the popover stayed on whichever tab was picked"
        )
        XCTAssertNil(
            UserDefaults.standard.dictionary(forKey: UsageNotifier.firedLevelsKey),
            "'already alerted at 95%' outlived the thresholds that produced it"
        )
        XCTAssertNil(UserDefaults.standard.dictionary(forKey: UsageNotifier.firedWindowsKey))
    }

    /// Limit analytics spec (2026-10-16) § The tab: the Limits tab's window switch and its
    /// Chats / Projects choice per provider are preferences too, kept by the views.
    @MainActor
    func testResetForgetsTheLimitsTabsWindowAndGrouping() {
        UserDefaults.standard.set(BucketKind.session.rawValue, forKey: LimitsRules.windowKey)
        UserDefaults.standard.set("claude=projects,codex=chats", forKey: LimitsRules.groupingKey)

        SettingsStore.shared.resetToDefaults()

        XCTAssertNil(UserDefaults.standard.string(forKey: LimitsRules.windowKey), "the window switch stayed on Session")
        XCTAssertNil(UserDefaults.standard.string(forKey: LimitsRules.groupingKey), "Claude stayed on Projects")
    }

    /// Popover height budget (spec 2026-10-27, plan rulings C3 and R3): the popover's fixed
    /// height and list floor per tab, kept for the first open after a launch, are a
    /// view-level preference like its tab, and go with a reset.
    @MainActor
    func testResetForgetsThePopoversKeptHeights() {
        UserDefaults.standard.set("all=812/161,claude=905/109", forKey: PopoverHeightRules.fixedHeightsKey)

        SettingsStore.shared.resetToDefaults()

        XCTAssertNil(
            UserDefaults.standard.string(forKey: PopoverHeightRules.fixedHeightsKey),
            "the popover kept its heights"
        )
    }

    @MainActor
    func testResetForgetsTheOnboardingAndTheMenuBarChoices() {
        // The four the old button silently skipped.
        let settings = SettingsStore.shared
        settings.hasSeenOnboarding = true
        settings.menuBarHiddenServicesRaw = "codex"
        settings.claudeWeeklyBudgetUSD = 99
        settings.paceAlertLeadMinutes = 15

        settings.resetToDefaults()

        XCTAssertFalse(settings.hasSeenOnboarding)
        XCTAssertEqual(settings.menuBarHiddenServices, [])
        XCTAssertEqual(settings.claudeWeeklyBudgetUSD, 0)
        XCTAssertEqual(settings.paceAlertLeadMinutes, 45)
    }

    @MainActor
    func testMenuBarVisibilityRoundTripsThroughTheStoredString() {
        let settings = SettingsStore.shared
        settings.resetToDefaults()

        XCTAssertTrue(settings.isShownInMenuBar("codex"))
        settings.setShownInMenuBar("codex", false)
        XCTAssertFalse(settings.isShownInMenuBar("codex"))
        XCTAssertTrue(settings.isShownInMenuBar("claude"))
        settings.setShownInMenuBar("codex", true)
        XCTAssertTrue(settings.isShownInMenuBar("codex"))
        XCTAssertEqual(settings.menuBarHiddenServicesRaw, "")
    }

    @MainActor
    func testTheAgentDefaultsAreTheOnesTheAgentsTabPromises() {
        let settings = SettingsStore.shared
        settings.resetToDefaults()

        XCTAssertTrue(settings.agentsNotifyNeedsYou)
        XCTAssertTrue(settings.agentsNeedsYouBypassQuietHours, "a session waiting for approval is the one alert worth waking you")
        XCTAssertFalse(settings.agentsNotifyDone, "a notification per finished turn would be noise")
        XCTAssertTrue(settings.agentsShowInMenuBar)
        XCTAssertTrue(
            settings.agentsAnswerPermissions,
            "the presence rule is what makes this safe to default on: a request is only held when the terminal isn't in front"
        )
    }

    /// Features 4.5 § F7: a key that answers from any app is off until someone turns it on.
    @MainActor
    func testTheKeyboardSwitchesAreOffUntilTurnedOn() {
        let settings = SettingsStore.shared
        settings.resetToDefaults()
        XCTAssertFalse(settings.answerHotkeysEnabled)
        XCTAssertFalse(settings.islandHotkeyEnabled)
        XCTAssertNil(UserDefaults.standard.object(forKey: SettingsStore.answerHotkeysEnabledKey))
        XCTAssertNil(UserDefaults.standard.object(forKey: SettingsStore.islandHotkeyEnabledKey))

        settings.answerHotkeysEnabled = true
        XCTAssertTrue(UserDefaults.standard.bool(forKey: SettingsStore.answerHotkeysEnabledKey))
        XCTAssertFalse(UserDefaults.standard.bool(forKey: SettingsStore.islandHotkeyEnabledKey))
        settings.islandHotkeyEnabled = true
        XCTAssertTrue(UserDefaults.standard.bool(forKey: SettingsStore.islandHotkeyEnabledKey))
        settings.resetToDefaults()
    }

    /// The hooks prompt is one-time in both directions: "Not now" is final, and a
    /// settings reset is the only way back to it.
    @MainActor
    func testResettingSettingsOffersTheHooksPromptAgain() {
        let settings = SettingsStore.shared
        settings.agentsHooksPromptDismissed = true
        settings.agentsHooksPromptNotified = true

        settings.resetToDefaults()

        XCTAssertFalse(settings.agentsHooksPromptDismissed)
        XCTAssertFalse(settings.agentsHooksPromptNotified, "the launch notification may speak once more")
    }

    /// Liquid-glass spec § Packages P8: the Gemini CLI provider and its switch are gone.
    /// A reset no longer writes `geminiProviderEnabled`, and a value an earlier build
    /// stored is left where it is (session ruling R1: nothing migrates or deletes).
    @MainActor
    func testAResetNoLongerWritesTheRemovedGeminiSwitch() {
        let key = "geminiProviderEnabled"
        UserDefaults.standard.removeObject(forKey: key)
        SettingsStore.shared.resetToDefaults()
        XCTAssertNil(UserDefaults.standard.object(forKey: key), "the reset wrote the removed switch back")

        UserDefaults.standard.set(true, forKey: key)
        SettingsStore.shared.resetToDefaults()
        XCTAssertEqual(UserDefaults.standard.object(forKey: key) as? Bool, true, "a stored value is left in place")
    }

    /// Keep-awake spec 2026-10-26 § Behaviour: "End below 25 % on battery", default on; the
    /// last used duration is remembered (plan D11: one hour until the first Apply).
    @MainActor
    func testKeepAwakeStartsWithTheFloorOnAndOneHour() {
        let settings = SettingsStore.shared
        settings.resetToDefaults()
        XCTAssertTrue(settings.keepAwakeFloorEnabled)
        XCTAssertEqual(settings.keepAwakeDurationMinutes, 60)
    }

    /// § UI, Reset keep awake: "resets the feature's settings (floor switch on, remembered
    /// duration cleared)" — and nothing else.
    @MainActor
    func testResetKeepAwakeTouchesOnlyItsOwnTwoSettings() {
        let settings = SettingsStore.shared
        scrambleEverything(settings)
        settings.resetKeepAwake()
        XCTAssertTrue(settings.keepAwakeFloorEnabled)
        XCTAssertEqual(settings.keepAwakeDurationMinutes, 60)
        XCTAssertEqual(settings.refreshIntervalSeconds, 300, "another setting was reset")
        XCTAssertEqual(settings.menuBarNumberMode, .never, "another setting was reset")
    }

    /// Notch-island spec 2026-10-29 § 3.7, D4: Show in menu bar has no stored answer until the
    /// user flips the switch, so its default can follow the displays; the user's answer is kept.
    @MainActor
    func testShowInMenuBarIsStoredOnlyOnceTheUserChooses() {
        let settings = SettingsStore.shared
        settings.resetToDefaults()
        XCTAssertNil(settings.showInMenuBar)
        XCTAssertNil(UserDefaults.standard.object(forKey: SettingsStore.showInMenuBarKey))

        settings.showInMenuBar = false
        XCTAssertEqual(UserDefaults.standard.object(forKey: SettingsStore.showInMenuBarKey) as? Bool, false)
        settings.showInMenuBar = true
        XCTAssertEqual(UserDefaults.standard.object(forKey: SettingsStore.showInMenuBarKey) as? Bool, true)
    }

    /// Starts from a reset, so the singleton's value left by an earlier test (the domain is
    /// restored under it by `AppDomainRestore`) cannot make the write a no-op.
    @MainActor
    func testResetForgetsShowInMenuBar() {
        let settings = SettingsStore.shared
        settings.resetToDefaults()
        settings.showInMenuBar = true
        XCTAssertEqual(UserDefaults.standard.object(forKey: SettingsStore.showInMenuBarKey) as? Bool, true)

        settings.resetToDefaults()

        XCTAssertNil(settings.showInMenuBar)
        XCTAssertNil(
            UserDefaults.standard.object(forKey: SettingsStore.showInMenuBarKey),
            "the reset left the choice stored, so the default no longer follows the displays"
        )
    }

    /// The key can hold a value the store never saw: a domain put back by
    /// `AppDomainRestore`, or another copy of the app sharing it. Reset removes it anyway.
    @MainActor
    func testResetForgetsAShowInMenuBarChoiceTheStoreDidNotSee() {
        let settings = SettingsStore.shared
        settings.resetToDefaults()
        UserDefaults.standard.set(true, forKey: SettingsStore.showInMenuBarKey)

        settings.resetToDefaults()

        XCTAssertNil(settings.showInMenuBar)
        XCTAssertNil(UserDefaults.standard.object(forKey: SettingsStore.showInMenuBarKey))
    }

    // MARK: - The provider switches as one value (spec 2026-12-23 § P3, item 12)

    /// The poll's list and the "off means off" list both read `providerSwitches`: each switch
    /// moves its own provider's id in both, and no other.
    @MainActor
    func testEachProviderSwitchMovesOnlyItsOwnID() {
        let s = SettingsStore.shared
        let switches: [(id: String, path: ReferenceWritableKeyPath<SettingsStore, Bool>)] = [
            ("claude", \.claudeProviderEnabled),
            ("codex", \.codexProviderEnabled),
            ("antigravity", \.antigravityProviderEnabled),
            ("grok", \.grokProviderEnabled),
            ("mistral", \.mistralProviderEnabled),
        ]
        for one in switches { s[keyPath: one.path] = false }
        XCTAssertEqual(AppState.polledServiceIDs(s.providerSwitches, hasAdminKey: false), [])
        XCTAssertEqual(AppState.polledServiceIDs(s.providerSwitches, hasAdminKey: true), ["anthropic-admin"])
        XCTAssertNil(AppState.switchedOnIDs(polledIDs: nil, switches: s.providerSwitches), "nothing polled yet")

        for one in switches {
            s[keyPath: one.path] = true
            XCTAssertEqual(AppState.polledServiceIDs(s.providerSwitches, hasAdminKey: false), [one.id])
            XCTAssertEqual(AppState.switchedOnIDs(polledIDs: [], switches: s.providerSwitches), [one.id])
            XCTAssertEqual(
                AppState.switchedOnIDs(polledIDs: ["anthropic-admin"], switches: s.providerSwitches),
                [one.id, "anthropic-admin"],
                "the organisation stays as the poll found it"
            )
            s[keyPath: one.path] = false
        }
    }

    /// Spec 2026-12-23 UX pass § U3, O14: a reset brings the tour back and leaves Launch at login
    /// alone, so the tour it brings back must not turn the login item on by default.
    @MainActor
    func testResetBringsTheTourBackButNotItsLaunchAtLoginOffer() {
        let s = SettingsStore.shared
        s.markTourSeen()
        XCTAssertTrue(s.hasSeenOnboarding)
        XCTAssertTrue(s.launchAtLoginOffered)

        s.resetToDefaults()

        XCTAssertFalse(s.hasSeenOnboarding)
        XCTAssertTrue(s.launchAtLoginOffered)
        XCTAssertTrue(UserDefaults.standard.bool(forKey: SettingsStore.launchAtLoginOfferedKey))
    }

    /// The two ways back to the tour (Settings › Advanced): Replay, and Reset all settings.
    @MainActor
    private var waysBackToTheTour: [(name: String, take: (SettingsStore) -> Void)] {
        [("Replay", { $0.forgetTourSeen() }), ("Reset all settings", { $0.resetToDefaults() })]
    }

    /// Neither key stored, and neither value left in the store by an earlier test: an
    /// `@AppStorage` there does not see its key go.
    @MainActor
    private func forgetTheTourAndItsOffer(_ s: SettingsStore) {
        s.hasSeenOnboarding = false
        s.launchAtLoginOffered = false
        UserDefaults.standard.removeObject(forKey: SettingsStore.hasSeenOnboardingKey)
        UserDefaults.standard.removeObject(forKey: SettingsStore.launchAtLoginOfferedKey)
    }

    /// The tour's last page on a Mac without the login item, as the settings stand.
    @MainActor
    private func tourOffersLaunchAtLogin(_ s: SettingsStore) -> Bool {
        OnboardingRules.launchAtLoginDefault(status: .notRegistered, offeredBefore: s.launchAtLoginOffered)
    }

    /// A Mac updated from 4.4.0 finished its tour before the offer had a mark. The tour it goes
    /// back to must not switch on a login item the user does not have.
    @MainActor
    func testATourSeenBeforeTheOfferWasMarkedCountsAsOffered() {
        let s = SettingsStore.shared
        for way in waysBackToTheTour {
            forgetTheTourAndItsOffer(s)
            s.hasSeenOnboarding = true

            way.take(s)

            XCTAssertFalse(s.hasSeenOnboarding, way.name)
            XCTAssertTrue(UserDefaults.standard.bool(forKey: SettingsStore.launchAtLoginOfferedKey), way.name)
            XCTAssertFalse(tourOffersLaunchAtLogin(s), way.name)
        }
    }

    /// Nothing was offered there yet, so the first tour still offers it on.
    @MainActor
    func testAMacThatNeverFinishedATourKeepsItsFirstOffer() {
        let s = SettingsStore.shared
        for way in waysBackToTheTour {
            forgetTheTourAndItsOffer(s)

            way.take(s)

            XCTAssertFalse(s.hasSeenOnboarding, way.name)
            XCTAssertNil(UserDefaults.standard.object(forKey: SettingsStore.launchAtLoginOfferedKey), way.name)
            XCTAssertTrue(tourOffersLaunchAtLogin(s), way.name)
        }
    }

    /// Gone back to twice, the second time before the tour was finished again.
    @MainActor
    func testAMarkedOfferStaysMarked() {
        let s = SettingsStore.shared
        for way in waysBackToTheTour {
            s.markTourSeen()

            way.take(s)
            way.take(s)

            XCTAssertFalse(s.hasSeenOnboarding, way.name)
            XCTAssertTrue(s.launchAtLoginOffered, way.name)
            XCTAssertFalse(tourOffersLaunchAtLogin(s), way.name)
        }
    }

    /// Features 4.5 § F9: the mark is no setting. Cleared, it would show old news again after the
    /// tour a reset brings back.
    @MainActor
    func testAResetLeavesTheVersionWhoseNewsWasSeen() {
        #if DEBUG
        XCTAssertEqual(SettingsStore.whatsNewSeenVersionKey, WhatsNewRules.markKey(isDebugBuild: true))
        #endif
        let s = SettingsStore.shared
        s.whatsNewSeenVersion = nil
        XCTAssertNil(UserDefaults.standard.object(forKey: SettingsStore.whatsNewSeenVersionKey))
        s.whatsNewSeenVersion = "4.5.0"
        s.resetToDefaults()
        XCTAssertEqual(s.whatsNewSeenVersion, "4.5.0")
        XCTAssertEqual(UserDefaults.standard.string(forKey: SettingsStore.whatsNewSeenVersionKey), "4.5.0")
    }

    /// Spec 2026-12-23 UX pass § U3, O15: the dialog lists `SettingsResetCategory`, and each
    /// category owns the stored keys it stands for. A setting that is scrambled above and missing
    /// from the table, or in the table and not put back, fails here.
    @MainActor
    func testTheResetChangesTheKeysItsDialogNamesAndNoOther() {
        let s = SettingsStore.shared
        // From the defaults, so every scrambled value is a change the object writes.
        s.resetToDefaults()
        scrambleEverything(s)
        // The tour was seen and its offer never marked, as on a Mac updated from 4.4.0.
        UserDefaults.standard.removeObject(forKey: SettingsStore.launchAtLoginOfferedKey)
        // What the dialog says stays. Pairs, not a dictionary literal: a literal traps on two equal
        // keys, and a host that ends here leaves the scramble above in the real domain.
        let staying: [(key: String, value: Any)] = [
            (DashboardTab.storageKey, "limits"),
            (OverviewLink.historyChartModeKey, "tokens"),
            (HistoryRules.viewModeKey, "calendar"),
            ("historySessionSort", "cost"),
            (AgentsHistoryView.sourceKey, "codex"),
            (KeepAwakeSection.dismissedEndKey, 1_793_022_480.0),
            (FloatingWindowRules.openKey, true),
            (WhatsNewRules.markKey(isDebugBuild: false), "4.5.0"),
            (WhatsNewRules.markKey(isDebugBuild: true), "4.4.0"),
        ]
        for (key, value) in staying { UserDefaults.standard.set(value, forKey: key) }
        let stays = Set(staying.map(\.key))
        XCTAssertEqual(stays.count, staying.count, "two things that stay share a key")

        let before = UserDefaults.standard.persistentDomain(forName: domainName) ?? [:]
        s.resetToDefaults()
        let after = UserDefaults.standard.persistentDomain(forName: domainName) ?? [:]

        let changed = Set(before.keys).union(after.keys).filter {
            (before[$0] as? NSObject) != (after[$0] as? NSObject)
        }
        let named = SettingsResetCategory.allCases.flatMap { $0.items.map(\.key) }
        // Not put back but set: forgetting a tour that was seen marks its offer.
        XCTAssertEqual(
            changed.subtracting(named).sorted(), [SettingsStore.launchAtLoginOfferedKey], "changed and in no category"
        )
        XCTAssertEqual(after[SettingsStore.launchAtLoginOfferedKey] as? Bool, true)
        XCTAssertEqual(Set(named).subtracting(changed).sorted(), [], "in a category and not put back")
        XCTAssertEqual(named.count, Set(named).count, "a key belongs to one category")
        XCTAssertEqual(Set(named).intersection(stays).sorted(), [])
    }
}
