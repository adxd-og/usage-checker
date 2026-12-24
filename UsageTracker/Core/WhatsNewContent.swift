/// What each release brought, for the window the first launch after an update opens (features 4.5
/// § F9). A release joins the table when its version is bumped, a fix release too:
/// `WhatsNewContentTests` fails until it is there. One with nothing to show says why above its entry:
///
///     // 4.5.1: two fixes, nothing to switch on.
///     WhatsNewRelease(version: ReleaseVersion(4, 5, 1), cards: []),
enum WhatsNewContent {
    static let releases: [WhatsNewRelease] = [
        WhatsNewRelease(version: ReleaseVersion(4, 5), cards: [
            WhatsNewCard(
                title: "Agents say what happened",
                text: "A Claude Code row says when its turn hit a limit, failed, was interrupted or waits for background agents, and a row shows its chat's name beside the project.",
                control: .updateHooks
            ),
            // The switch is "is back" and "about to reset"; the weekly pace alert has one of its own,
            // so the sentence names that one.
            WhatsNewCard(
                title: "A limit that ran out says when it is back",
                text: "Brioche tells you once, for a weekly limit too, and \"\(NotificationsSettingsCopy.paceTitle)\" now covers weekly limits as well.",
                control: .limitAlerts
            ),
            WhatsNewCard(
                title: "Answer from the keyboard",
                text: "\(Hotkey.allow.symbols) allows and \(Hotkey.deny.symbols) denies the one request that waits, from any app but the agent's own terminal.",
                control: .answerKeys
            ),
            WhatsNewCard(
                title: "Where the money and the tokens went",
                text: "Overview's cost card has calendar months, and Insights has \"\(TokenUseCopy.title)\", both at API list prices."
            ),
        ]),
        WhatsNewRelease(version: ReleaseVersion(4, 4), cards: [
            WhatsNewCard(
                title: "A heat guard for keep awake",
                text: "Keep awake can end by itself when the Mac overheats with the lid closed.",
                control: .heatGuard
            ),
        ]),
    ]
}
