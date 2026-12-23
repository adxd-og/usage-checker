/// The waiting state in words, for the app and the `brioche` tool (UX pass 2026-12-23 § U1,
/// S19 and S20). One name and one plural, so the pill, the floating window, the pet and
/// `brioche status` cannot say it four ways.
enum NeedsYouCopy {
    /// The state's name wherever a state is named.
    static let state = "Needs you"

    /// "1 needs you", "2 need you".
    static func count(_ n: Int) -> String {
        n == 1 ? "1 needs you" : "\(n) need you"
    }
}
