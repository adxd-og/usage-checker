/// A release's number (features 4.5 § F9), compared part by part as numbers: 4.10 is newer than
/// 4.9, and 4.5.0 is 4.5.
struct ReleaseVersion: Comparable, Hashable, Sendable {
    /// Without the zeros at the end, so that equal releases are equal.
    let parts: [Int]

    init(_ parts: Int...) {
        self.init(parts: parts)
    }

    /// Plain numbers between dots, as many as there are; nil for anything else.
    init?(_ text: String) {
        let words = text.split(separator: ".", omittingEmptySubsequences: false)
        let numbers = words.compactMap { word in
            !word.isEmpty && word.utf8.allSatisfy { (0x30...0x39).contains($0) } ? Int(word) : nil
        }
        guard numbers.count == words.count else { return nil }
        self.init(parts: numbers)
    }

    private init(parts: [Int]) {
        var parts = parts
        while parts.last == 0 { parts.removeLast() }
        self.parts = parts
    }

    static func < (a: ReleaseVersion, b: ReleaseVersion) -> Bool {
        a.parts.lexicographicallyPrecedes(b.parts)
    }

    /// "4.5", "4.5.1", "5.0": as the release is called.
    var text: String {
        let shown = parts + Array(repeating: 0, count: max(0, 2 - parts.count))
        return shown.map { String($0) }.joined(separator: ".")
    }
}
