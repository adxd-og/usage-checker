import Foundation

/// What an error may repeat of the words it was given: the unknown argument of `brioche`, the
/// unknown method or tool of its MCP server (spec 2026-12-23 backlog closure § P4, item 5).
extension TerminalString {
    /// The most of the caller's words one message repeats, in characters, the ellipsis of a
    /// cut included.
    static let maximumEchoLength = 200

    /// Follows a word that is not repeated as it came. `tools/list` and a newline cleans to
    /// `tools/list`, and "Method not found: tools/list" alone would say that a method the
    /// server has does not exist.
    static let removedMarker = " (invisible characters removed)"

    /// `raw` as an error message may repeat it: `clean`, held to `maximumEchoLength`, and with
    /// `removedMarker` after it when cleaning changed it. A cut alone is said by its ellipsis.
    static func echo(_ raw: String) -> String {
        let cleaned = clean(raw)
        let shown = cleaned.count > maximumEchoLength
            ? String(cleaned.prefix(maximumEchoLength - 1)) + "…"
            : cleaned
        return cleaned.unicodeScalars.elementsEqual(raw.unicodeScalars) ? shown : shown + removedMarker
    }
}
