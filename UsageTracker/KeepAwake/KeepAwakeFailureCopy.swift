import Foundation

/// What the helper or the app could not do, as one sentence (spec 2026-10-26, § Helper › XPC:
/// "A pmset failure comes back as an error the block shows"). Shared by Settings and, in
/// Package 2, the popover block.
enum KeepAwakeFailureCopy {
    /// How much the card shows of a string it did not write.
    static let maximumDetail = 200

    /// A failure's own string, macOS's error text or the helper's word, as the card may show it
    /// (backlog closure spec 2026-12-23, P2 K3): one line, nothing invisible, at most
    /// `maximumDetail` characters.
    private static func detail(_ text: String) -> String {
        String(TerminalString.clean(text).prefix(maximumDetail))
    }

    static func text(_ failure: KeepAwakeFailure) -> String {
        switch failure {
        case .commandFailed(let command, let status):
            return "\(detail(command)) stopped with exit code \(status)."
        case .readBack(expected: true):
            return "The sleep flag did not turn on, so the Mac would still sleep with the lid closed."
        case .readBack(expected: false):
            return "The sleep flag is still on. Reset keep awake in Settings › Advanced clears it."
        case .invalidDuration:
            return "Choose between \(DurationCopy.compact(KeepAwakeRules.minimumDuration)) and \(KeepAwakeCopy.longest)."
        case .helperUnavailable(let reason):
            return "The keep-awake helper did not answer: \(detail(reason))"
        case .helperTimedOut:
            return "The keep-awake helper did not answer within \(Int(KeepAwakeXPCTransport.timeout)) seconds. If this keeps happening, press Reset keep awake in Settings › Advanced, then Apply again."
        case .unreadableReply:
            return "The keep-awake helper answered in a form this version cannot read. Restarting the Mac starts the updated helper."
        case .notSigned:
            return "This build is not signed by a developer team, so the keep-awake helper will not talk to it."
        case .registrationFailed(let reason):
            return "The keep-awake helper could not be set up: \(detail(reason))"
        case .unregisterFailed(let reason):
            return "The keep-awake helper could not be removed: \(detail(reason))"
        case .adminCancelled:
            return "No password was given, so the sleep flag is still on."
        case .flagStillSet:
            return "The keep-awake helper stopped but the sleep flag is still on, so this Mac will not sleep. Reset keep awake in Settings › Advanced clears it."
        }
    }
}
