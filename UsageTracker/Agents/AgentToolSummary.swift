import Foundation

/// What a tool call is about, in two sizes: a one-line headline for rows and
/// banners, and the full text behind it for the row's expanded block. Both come
/// from `tool_input`. The headline is the session's activity line, which
/// `StatusFileWriter` writes to `status.json`. The app writes the full text to no
/// file, but a banner hands macOS its first line (every line of a command nobody
/// described, up to the banner's length), a question's options or a plan's
/// opening lines (`AgentNotificationRules.permissionBody`, `attentionBody`), and
/// macOS keeps the notifications it delivers.
struct ToolSummary: Equatable, Sendable {
    /// One line, ≤ 80 characters, whitespace collapsed. Shown in rows and banners. "" only for a
    /// call that was cut and shows nothing (`AgentToolSummary.make`).
    let headline: String
    /// Multi-line, ≤ 4096 characters (plus the truncation notice when `truncated`),
    /// original whitespace; a command that has to be cut loses the blanks that show nothing first
    /// (`AgentToolSummary.commandText`). nil when the headline says it all.
    let detail: String?
    let attention: AgentAttention?
    /// The helper shrank `tool_input` to fit it on the wire, so what we have is a
    /// prefix of what the terminal is showing. The detail says so in its last line.
    let truncated: Bool
    /// The headline is the `description` the agent wrote for its own call, not something read
    /// from what the call does. It can say anything, so whoever shows it beside Allow has to
    /// show that it is the agent talking.
    let headlineIsDescription: Bool
    /// Only a call that runs a command has any.
    var runMarks = AgentRunMarks()

    init(
        headline: String, detail: String?, attention: AgentAttention?,
        truncated: Bool = false, headlineIsDescription: Bool = false
    ) {
        self.headline = headline
        self.detail = detail
        self.attention = attention
        self.truncated = truncated
        self.headlineIsDescription = headlineIsDescription
    }

    /// The headline as a session's activity: nil when there is none, so `status.json` gets no empty
    /// line. What the row does then is `AgentSessionStore.applyActivity`'s.
    var activity: String? { headline.isEmpty ? nil : headline }
}

/// What changes how a call runs, besides the command (UX pass 2026-12-23 § U1, O1). Allow runs
/// the call with these on, so every place with Allow names them.
struct AgentRunMarks: Equatable, Sendable {
    /// `dangerouslyDisableSandbox`: the command runs outside Claude Code's sandbox.
    var sandboxOff = false
    /// `run_in_background`: the command goes on after the agent's turn moves on.
    var inBackground = false

    /// nil when the call runs as usual.
    var words: String? {
        switch (sandboxOff, inBackground) {
        case (true, true): return "Sandbox off, in the background"
        case (true, false): return "Sandbox off"
        case (false, true): return "In the background"
        case (false, false): return nil
        }
    }
}

/// A tool call that *is* the thing the user has to answer: the agent asked a
/// question, or a plan is waiting for approval. Neither produces a
/// `PermissionRequest` and neither can be answered from Brioche — the answer has
/// to be typed in the terminal, so these carry no Allow / Deny.
enum AgentAttention: Equatable, Sendable, Codable {
    case question(count: Int, multiSelect: Bool)
    case plan
}

enum AgentToolSummary {
    /// One row line. A longer headline is cut to 79 characters plus "…".
    static let maxHeadlineLength = 80
    /// The expanded block. A longer detail is cut to 4095 characters plus "…".
    static let maxDetailLength = 4096
    /// The most spaces and tabs in a row that a command keeps when it has to be cut.
    static let maxBlankRun = 64
    /// The most spaces of its indent that a leading line after the first keeps. A tab counts as one.
    static let maxExcerptIndent = 4
    /// An MCP tool's arguments have no shape we know, so its detail is a compact
    /// JSON of the whole input — kept short, because it is a debugging aid.
    static let maxMCPDetailLength = 1024

    /// The last line of a detail the helper had to cut. Said here, once, so every
    /// surface that shows a detail shows it — a 4 KB command that stops mid-word
    /// otherwise reads as the whole command.
    static let truncationNotice = "[truncated by Brioche — see the terminal for the full text]"

    /// nil when there is no input, and, for one that arrived whole, when it lacks the key the rule
    /// reads, or everything it carries is blank. For one the helper cut that is no answer: what it
    /// cut can run, so the notice stands alone, without a headline.
    static func make(toolName: String?, toolInput: [String: Any]?) -> ToolSummary? {
        guard let toolInput else { return nil }
        let toolName = toolName ?? ""
        let summary = toolName.isEmpty ? nil : summarize(toolName: toolName, toolInput: toolInput)
        // `_omelette_truncated` is the helper's own flag (`shrinkingToolInput`), set
        // on the whole shrunken payload rather than on the field we happened to read.
        guard toolInput["_omelette_truncated"] as? Bool == true else { return summary }
        return markingTruncated(summary ?? showingNothing(toolName: toolName, toolInput: toolInput))
    }

    private static func showingNothing(toolName: String, toolInput: [String: Any]) -> ToolSummary {
        var summary = ToolSummary(headline: "", detail: nil, attention: nil)
        if toolName == "Bash" { summary.runMarks = runMarks(toolInput) }
        return summary
    }

    /// The notice is added to the detail rather than taken out of it: the text the
    /// helper did send is the part worth reading, and shortening it further to make
    /// room would hide where the cut actually fell.
    private static func markingTruncated(_ summary: ToolSummary) -> ToolSummary {
        let body = summary.detail.map { $0 + "\n" } ?? ""
        var marked = ToolSummary(
            headline: summary.headline,
            detail: body + truncationNotice,
            attention: summary.attention,
            truncated: true,
            headlineIsDescription: summary.headlineIsDescription
        )
        marked.runMarks = summary.runMarks
        return marked
    }

    private static func summarize(toolName: String, toolInput: [String: Any]) -> ToolSummary? {
        switch toolName {
        case "Bash":
            var summary = commandCall(toolInput)
            summary?.runMarks = runMarks(toolInput)
            return summary
        case "Edit", "Write", "MultiEdit", "Read":
            return file(verb: toolName, path: toolInput["file_path"] as? String)
        case "NotebookEdit":
            return file(verb: toolName, path: toolInput["notebook_path"] as? String)
        case "Grep", "Glob":
            guard let pattern = collapse(toolInput["pattern"] as? String), !pattern.isEmpty else { return nil }
            return plain(headline: "\(toolName) \(pattern)", detail: nil)
        case "WebFetch", "WebSearch":
            return web(toolInput)
        case "AskUserQuestion":
            return question(toolInput)
        case "ExitPlanMode":
            return plan(toolInput)
        case "apply_patch":
            return applyPatchSummary(toolInput)
        default:
            if let parts = mcpParts(toolName) { return mcp(parts, toolInput) }
            // A tool nobody knows can still run a command (Claude Code's Monitor does), and then it is
            // read as Bash's, its marks too: the names of the two flags say what they do. Without a
            // command to read, its description is all there is.
            var summary = commandCall(toolInput)
            if !trimmedDetail(toolInput["command"] as? String).isEmpty { summary?.runMarks = runMarks(toolInput) }
            return summary
        }
    }

    // MARK: - Rules

    /// A call that runs a command, Bash's or an unknown tool's. The tool's own description
    /// first — it is a sentence someone wrote for a human — with the command underneath.
    /// Never "Bash: …": the tool name is already the banner's subtitle and the row's label.
    private static func commandCall(_ input: [String: Any]) -> ToolSummary? {
        // Cut first: the headline is read from what the detail shows, never from more.
        let command = commandText(input["command"] as? String ?? "")
        // A command of other spaces or of carriage returns alone has no word for a headline, and a
        // shell runs it as a name: what stands between its spaces, tabs and line feeds is the headline.
        let words = collapse(command) ?? ""
        let line = words.isEmpty
            ? command.unicodeScalars.split(whereSeparator: isBlankOrBreak).map { String($0) }.joined(separator: " ")
            : words
        let description = collapse(input["description"] as? String) ?? ""
        // A description that is the command says nothing about it.
        guard !description.isEmpty, description != line else { return plain(headline: line, detail: command) }
        return plain(headline: description, detail: command, isDescription: true)
    }

    /// A command as its detail shows it: as it was written when it fits `maxDetailLength`, else cut
    /// to it. What shows nothing is taken out before the cut, so blanks cannot push a line that runs
    /// past it: the lines of spaces and tabs, the spaces and tabs at a line's end, and a run of them
    /// past `maxBlankRun`. A CR is a character of its line, before an LF too, and stays.
    private static func commandText(_ command: String) -> String {
        guard command.count > maxDetailLength else { return command }
        var lines: [String] = []
        for raw in command.unicodeScalars.split(separator: "\n", omittingEmptySubsequences: false) where !isBlank(raw) {
            var line = raw
            while let last = line.last, isSpaceOrTab(last) { line.removeLast() }
            lines.append(String(cuttingBlankRuns(line)))
        }
        return cap(lines.joined(separator: "\n"), maxDetailLength)
    }

    private static func cuttingBlankRuns(_ line: Substring.UnicodeScalarView) -> String.UnicodeScalarView {
        var kept = String.UnicodeScalarView()
        var run = 0
        for scalar in line {
            run = isSpaceOrTab(scalar) ? run + 1 : 0
            if run <= maxBlankRun { kept.append(scalar) }
        }
        return kept
    }

    /// Whether a line holds nothing but spaces and tabs. A CR, the one before an LF too, and any
    /// other space (U+00A0, U+3000 and the rest) are part of a word to a shell, so a line that holds
    /// one can run.
    private static func isBlank(_ line: Substring.UnicodeScalarView) -> Bool {
        line.allSatisfy(isSpaceOrTab)
    }

    private static func isSpaceOrTab(_ scalar: Unicode.Scalar) -> Bool {
        scalar == " " || scalar == "\t"
    }

    /// What stands around a detail and between its words without being one of its characters:
    /// U+0020, the tab and LF. Not a CR.
    private static func isBlankOrBreak(_ scalar: Unicode.Scalar) -> Bool {
        isSpaceOrTab(scalar) || scalar == "\n"
    }

    private static func runMarks(_ input: [String: Any]) -> AgentRunMarks {
        AgentRunMarks(
            sandboxOff: isOn(input["dangerouslyDisableSandbox"]), inBackground: isOn(input["run_in_background"])
        )
    }

    /// A flag that is on, or a string that says so: a mark too many costs a glance, a missing one
    /// hides that the sandbox is off. Any other value is no flag.
    private static func isOn(_ value: Any?) -> Bool {
        if let flag = value as? Bool { return flag }
        return (value as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "true"
    }

    /// "Edit WalletView.swift" — the verb is the tool, and the file is the part a
    /// person recognises. The whole path is one click away.
    private static func file(verb: String, path: String?) -> ToolSummary? {
        guard let path, !path.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        let name = (path as NSString).lastPathComponent
        return plain(headline: "\(verb) \(name.isEmpty ? path : name)", detail: path)
    }

    /// "docs.example.com/hooks/reference" reads as a place; the whole URL is a line
    /// of percent-escapes. WebSearch has no URL at all, only a query.
    private static func web(_ input: [String: Any]) -> ToolSummary? {
        if let raw = collapse(input["url"] as? String), !raw.isEmpty {
            return plain(headline: shortURL(raw), detail: raw)
        }
        guard let query = collapse(input["query"] as? String), !query.isEmpty else { return nil }
        return plain(headline: query, detail: nil)
    }

    /// Host plus path, without the scheme or the query string. A URL we cannot
    /// parse is shown as it arrived — better a long line than a blank row.
    static func shortURL(_ raw: String) -> String {
        guard let components = parsed(raw), let host = components.host, !host.isEmpty else { return raw }
        let path = components.path
        return path.isEmpty || path == "/" ? host : host + path
    }

    /// Agents paste bare hosts — "example.com/hooks?tab=json" — which URLComponents
    /// reads as one long path with no host at all. Parsing it again as https tells
    /// the two apart; the scheme is for the parser only and is never shown.
    ///
    /// A host with a port ("example.com:8443/hooks", a local dev server) is the same
    /// paste wearing a scheme it doesn't have: URLComponents takes "example.com" for
    /// the scheme and still finds no host. So it is the missing *host*, not a missing
    /// scheme, that says the string has to be read again.
    private static func parsed(_ raw: String) -> URLComponents? {
        guard let components = URLComponents(string: raw) else { return nil }
        guard components.host == nil else { return components }
        return URLComponents(string: "https://" + raw) ?? components
    }

    /// The agent asked something. The headline is the first question, the detail is
    /// every question with its options — the same list the terminal is showing.
    private static func question(_ input: [String: Any]) -> ToolSummary? {
        let questions = (input["questions"] as? [[String: Any]]) ?? []
        let first = questions.compactMap { collapse($0["question"] as? String) }.first(where: { !$0.isEmpty }) ?? ""
        let multiSelect = questions.contains { ($0["multiSelect"] as? Bool) == true }
        // A malformed payload still asked *something*: one question is the honest
        // floor, and "0 questions for you" would read as a bug.
        let attention = AgentAttention.question(count: max(1, questions.count), multiSelect: multiSelect)

        let headline: String
        if questions.count > 1 {
            headline = first.isEmpty ? "\(questions.count) questions for you" : "\(questions.count) questions: \(first)"
        } else {
            headline = first.isEmpty ? "Question for you" : "Question: \(first)"
        }

        var blocks: [String] = []
        for entry in questions {
            let text = collapse(entry["question"] as? String) ?? ""
            let labels = (entry["options"] as? [[String: Any]] ?? [])
                .compactMap { collapse($0["label"] as? String) }
                .filter { !$0.isEmpty }
            var lines: [String] = text.isEmpty ? [] : [text]
            lines.append(contentsOf: labels.map { "• \($0)" })
            if !lines.isEmpty { blocks.append(lines.joined(separator: "\n")) }
        }
        return ToolSummary(
            headline: cap(headline, maxHeadlineLength),
            detail: blocks.isEmpty ? nil : cap(blocks.joined(separator: "\n\n"), maxDetailLength),
            attention: attention
        )
    }

    /// A plan waiting for approval. Its first real line is its title, so that is the
    /// headline; the plan itself is the detail.
    private static func plan(_ input: [String: Any]) -> ToolSummary? {
        let text = input["plan"] as? String ?? ""
        let title = text
            .split(separator: "\n", omittingEmptySubsequences: false)
            .lazy
            .map { titleLine(String($0)) }
            .first(where: { !$0.isEmpty }) ?? ""
        let headline = title.isEmpty ? "Plan ready for review" : "Plan ready for review: \(title)"
        let hasText = !trimmedDetail(text).isEmpty
        return ToolSummary(
            headline: cap(headline, maxHeadlineLength),
            detail: hasText ? cap(text, maxDetailLength) : nil,
            attention: .plan
        )
    }

    /// A markdown heading is a title, not a row of hashes: "## The plan" reads as
    /// "The plan".
    private static func titleLine(_ line: String) -> String {
        collapse(String(line.drop(while: { $0 == "#" || $0 == " " || $0 == "\t" }))) ?? ""
    }

    /// `mcp__orion_gemini__gemini_research` → server "orion_gemini", tool
    /// "gemini_research". nil when the name is not an MCP one.
    static func mcpParts(_ toolName: String) -> (server: String, tool: String)? {
        let parts = toolName.components(separatedBy: "__")
        guard parts.count >= 3, parts[0] == "mcp", !parts[1].isEmpty else { return nil }
        let tool = parts.dropFirst(2).joined(separator: "__")
        guard !tool.isEmpty else { return nil }
        return (parts[1], tool)
    }

    /// "Notion", "Orion gemini". Underscores are how these names are spelled, not
    /// how they are read; only the first letter is raised, because the rest may
    /// already carry capitals the author meant.
    static func mcpServerName(_ server: String) -> String {
        let words = server.replacingOccurrences(of: "_", with: " ")
        guard let first = words.first else { return words }
        return first.uppercased() + words.dropFirst()
    }

    private static func mcp(_ parts: (server: String, tool: String), _ input: [String: Any]) -> ToolSummary? {
        let tool = parts.tool.replacingOccurrences(of: "_", with: " ")
        let headline = "\(mcpServerName(parts.server)): \(tool)"
        return ToolSummary(headline: cap(headline, maxHeadlineLength), detail: compactJSON(input), attention: nil)
    }

    /// Sorted keys so the same input always produces the same line — a detail that
    /// reshuffles itself between two events looks like a change that never happened.
    private static func compactJSON(_ input: [String: Any]) -> String? {
        guard !input.isEmpty, JSONSerialization.isValidJSONObject(input),
              let data = try? JSONSerialization.data(withJSONObject: input, options: [.sortedKeys, .withoutEscapingSlashes]),
              let text = String(data: data, encoding: .utf8)
        else { return nil }
        return cap(text, maxMCPDetailLength)
    }

    // MARK: - Shared

    /// How many lines of the full text a held row draws without a click.
    static let excerptLines = 3

    /// `text` as a person can check it before pressing Allow: a scalar that would not be drawn, or
    /// would draw the line in another order, is written out as "\u{1B}" (`isHidden`). LF breaks a
    /// line; tabs and U+0020 stay. A CR is written out, before an LF too: a shell takes it as the
    /// last character of its line. Any other space stays between two characters of its line that
    /// have ink, where it reads as a gap, and is written out before the first of them and after
    /// the last, where nothing would show it. A run of joiners and variation selectors stays where
    /// it has characters to shape, and is written out anywhere else (`hasCharactersToShape`).
    static func legible(_ text: String) -> String {
        text.unicodeScalars
            .split(separator: "\n", omittingEmptySubsequences: false)
            .map(legibleLine)
            .joined(separator: "\n")
    }

    private static func legibleLine(_ line: Substring.UnicodeScalarView) -> String {
        let scalars = Array(line)
        let first = scalars.firstIndex(where: hasInk), last = scalars.lastIndex(where: hasInk)
        var out = String.UnicodeScalarView()
        var index = 0
        while index < scalars.count {
            let scalar = scalars[index]
            if shapesItsNeighbours(scalar) {
                // A maximal run of them stays or is written out as one.
                let run = scalars[index...].prefix(while: shapesItsNeighbours)
                if hasCharactersToShape(run, in: scalars) {
                    out.append(contentsOf: run)
                } else {
                    run.forEach { writeOut($0, to: &out) }
                }
                index = run.endIndex
            } else {
                let isInside = first.map { $0 < index } == true && last.map { index < $0 } == true
                let isEdgeSpace = scalar.properties.isWhitespace && !isSpaceOrTab(scalar) && !isInside
                if isHidden(scalar) || isEdgeSpace { writeOut(scalar, to: &out) } else { out.append(scalar) }
                index += 1
            }
        }
        return String(out)
    }

    private static func writeOut(_ scalar: Unicode.Scalar, to text: inout String.UnicodeScalarView) {
        text.append(contentsOf: "\\u{\(String(scalar.value, radix: 16, uppercase: true))}".unicodeScalars)
    }

    /// Whether a run of joiners and variation selectors stands where it can shape something: the
    /// scalar before it has ink and is not ASCII, and so has the one after it when the run holds a
    /// joiner. At a line's start, beside a space and beside an ASCII character it shapes nothing:
    /// "bu", a joiner, "ild" is drawn as "build" and is another path.
    private static func hasCharactersToShape(_ run: ArraySlice<Unicode.Scalar>, in line: [Unicode.Scalar]) -> Bool {
        func canBeShaped(_ index: Int) -> Bool {
            line.indices.contains(index) && hasInk(line[index]) && !line[index].isASCII
        }
        let holdsAJoiner = run.contains { TerminalString.joiners.contains($0.value) }
        return canBeShaped(run.startIndex - 1) && (!holdsAJoiner || canBeShaped(run.endIndex))
    }

    /// A tool's, a server's or a project's name beside Allow, or a headline made of them, where one
    /// line is drawn or spoken: `legible`, with a space for each CR LF, LF, CR and tab. By scalar:
    /// Foundation's search does not find a break that a combining mark follows.
    static func legibleName(_ name: String) -> String {
        var line = String.UnicodeScalarView()
        var followsCR = false
        for scalar in name.unicodeScalars {
            switch scalar {
            case "\n" where followsCR: break // its CR left the space
            case "\r", "\n", "\t": line.append(" ")
            default: line.append(scalar)
            }
            followsCR = scalar == "\r"
        }
        return legible(String(line))
    }

    /// A project's name wherever the app draws or speaks it: the folder's, which is anyone's text,
    /// or the one you gave it. `status.json`, the CLI and the MCP server clean theirs themselves
    /// (`TerminalString`), so `AgentSession.projectName` stays raw.
    static func shownProject(_ name: String) -> String {
        legibleName(name)
    }

    /// What is written out wherever it stands: a scalar that draws nothing, or one that no standard
    /// gives a character (`hasNoCharacter`), save the tab, and save the joiners and the variation
    /// selectors, which answer to `hasCharactersToShape`.
    private static func isHidden(_ scalar: Unicode.Scalar) -> Bool {
        scalar != "\t" && (drawsNothing(scalar) || hasNoCharacter(scalar)) && !shapesItsNeighbours(scalar)
    }

    /// The scalars with no ink of their own, but for the spaces. First `TerminalString.isInvisible`:
    /// the controls, the line separators, and the format characters that hide or reorder. Then two
    /// symbols by their category: U+2800, the blank Braille pattern, imaged as a fixed-width blank
    /// (Unicode's code chart), and U+FFFC, the object replacement character, measured: Core Text
    /// draws no ink for it in the system monospaced font. The rest have the property
    /// Default_Ignorable_Code_Point, not drawn unless a font supports them (UAX #44): the Hangul
    /// fillers U+115F, U+1160, U+3164 and U+FFA0, the combining grapheme joiner U+034F, the Khmer
    /// inherent vowels U+17B4 and U+17B5, the joiners, the variation selectors, and the code points
    /// reserved for more of the kind.
    static func drawsNothing(_ scalar: Unicode.Scalar) -> Bool {
        TerminalString.isInvisible(scalar)
            || scalar.value == 0x2800 || scalar.value == 0xFFFC || scalar.properties.isDefaultIgnorableCodePoint
    }

    /// Those of `drawsNothing`, `TerminalString.isInvisible` apart, that stand where a letter would
    /// and leave a blank: the two symbols, the Hangul fillers (letters by category) and the reserved
    /// code points. In a name each is a space (`SessionTitle.words`). The rest are the marks, which
    /// hang on the letter before them, and the joiners (`Cf`): they are part of a word.
    static func drawsABlank(_ scalar: Unicode.Scalar) -> Bool {
        guard !scalar.isASCII, drawsNothing(scalar), !TerminalString.isInvisible(scalar) else { return false }
        switch scalar.properties.generalCategory {
        case .nonspacingMark, .format: return false
        default: return true
        }
    }

    /// The code points no standard gives a character: private use (`Co`) and unassigned (`Cn`, the
    /// noncharacters among them). What a font draws for one is its own affair: a box, an icon, or
    /// nothing. Measured with Core Text in the row's fonts: of the 48 code points from U+F850 to
    /// U+F87F, 30 leave no ink and 29 of those no advance either (the other 18 are a box), and
    /// unassigned code points inside Thai, Mongolian, Yi and the Hebrew presentation forms (U+0E00,
    /// U+181A, U+A48D, U+FB0F) are drawn as a blank. So none is trusted to be seen, the Apple logo
    /// (U+F8FF) and a terminal font's icons included.
    private static func hasNoCharacter(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.properties.generalCategory {
        case .privateUse, .unassigned: return true
        default: return false
        }
    }

    /// The joiners and the variation selectors. They change how the characters beside them are
    /// drawn, so a run of them stays where it has characters to shape: an emoji or a Persian word
    /// written out would not be readable.
    private static func shapesItsNeighbours(_ scalar: Unicode.Scalar) -> Bool {
        TerminalString.joiners.contains(scalar.value) || scalar.properties.isVariationSelector
    }

    /// Whether a scalar is drawn as it is, with ink of its own: no space, none of `drawsNothing`
    /// and none of `hasNoCharacter`. The cut's mark has it, so a space or a joiner before the mark
    /// is inside its line.
    private static func hasInk(_ scalar: Unicode.Scalar) -> Bool {
        !scalar.properties.isWhitespace && !drawsNothing(scalar) && !hasNoCharacter(scalar)
    }

    /// The first `limit` lines of a detail that are not blank (`isBlank`), each as `legible` writes
    /// it. A line that only looks blank can run, so it is written out and counts; one of spaces and
    /// tabs is left out. A run of spaces and tabs inside a line is one space, and those at a line's
    /// end go: the island's row draws 28 characters on a line and a banner's body holds 200, so a
    /// run far under `maxBlankRun` pushes what follows it out of both. Of its indent a line after
    /// the first keeps `maxExcerptIndent` spaces at most, a tab counting as one, and the first line
    /// keeps none. The full text keeps every blank as it was written.
    ///
    /// The row's three lines, the banner's body and the buttons' label read a command or a patch
    /// through here. They promise that it is seen, not that it is parsed: this is no shell parser,
    /// and it does not judge a command. What holds:
    /// - Two characters may go unseen: U+0020 and the tab.
    /// - One character breaks a line: LF. Every break between two of these lines is seen, drawn or
    ///   marked with `lineBreakMark`. A CR breaks nothing, before an LF too.
    /// - Every other character is seen where it stands: drawn, or written out as its escape. A
    ///   code point that is no character (private use, unassigned) is always written out.
    ///
    /// The limits:
    /// - Two commands that differ only in blank lines, in blanks at a line's end or in how many
    ///   blanks stand in a row read the same in these lines, though a shell can tell them apart: an
    ///   empty line ends a heredoc whose delimiter is empty, a backslash before a trailing space
    ///   continues nothing, and the blanks inside quotes are part of a word.
    /// - A space other than U+0020 between two characters with ink looks like a space.
    /// - A joiner or a variation selector between two characters that are not ASCII stays, whether
    ///   or not it shapes them; a selector asks only for the one before it.
    /// - A text past `maxDetailLength` characters is cut and the cut is marked, whatever fills it.
    static func leadingLines(_ detail: String?, limit: Int) -> [String] {
        guard let detail else { return [] }
        var lines: [String] = []
        for raw in detail.unicodeScalars.split(separator: "\n") where !isBlank(raw) {
            let indent = lines.isEmpty ? 0 : min(raw.prefix(while: isSpaceOrTab).count, maxExcerptIndent)
            let line = legibleLine(joiningBlankRuns(raw)[...])
            lines.append(String(repeating: " ", count: indent) + line)
            if lines.count == limit { break }
        }
        return lines
    }

    /// `line` with one space for each run of spaces and tabs inside it, and none at its ends.
    private static func joiningBlankRuns(_ line: Substring.UnicodeScalarView) -> String.UnicodeScalarView {
        var joined = String.UnicodeScalarView()
        var followsBlanks = false
        for scalar in line {
            if isSpaceOrTab(scalar) {
                followsBlanks = true
            } else {
                if followsBlanks, !joined.isEmpty { joined.append(" ") }
                joined.append(scalar)
                followsBlanks = false
            }
        }
        return joined
    }

    /// A headline that is all there is to run, where one line of it is drawn or spoken:
    /// `legibleName`, with one space for a run of blanks, as `leadingLines` writes it on the row.
    static func legibleCall(_ headline: String) -> String {
        String(joiningBlankRuns(legibleName(headline).unicodeScalars[...]))
    }

    /// What stands between the summary and Allow: three lines, and "…" when there are more. nil
    /// when there is nothing to show.
    static func excerpt(_ detail: String?) -> String? {
        let lines = leadingLines(detail, limit: excerptLines + 1)
        guard !lines.isEmpty else { return nil }
        let shown = lines.prefix(excerptLines).joined(separator: "\n")
        return lines.count > excerptLines ? shown + " …" : shown
    }

    /// The headline is only the start of the detail ("swift build --configuration rel…" over the
    /// whole command), so showing both says it twice, and the headline alone hides where the
    /// detail breaks a line. Whitespace is left out of both sides, so the answer is the same
    /// whoever trimmed the headline and by whichever definition. A headline of nothing but U+0020,
    /// tabs, line feeds and carriage returns is no headline and opens nothing; one of other spaces
    /// alone opens a detail that holds nothing but whitespace.
    static func headline(_ headline: String, opens detail: String?) -> Bool {
        guard let detail, !trimmedName(headline).isEmpty else { return false }
        let start = ink(of: headline)
        return start.isEmpty ? ink(of: detail).isEmpty : ink(of: detail).starts(with: start)
    }

    /// `text` without its whitespace and the cut's mark at its end.
    private static func ink(of text: String) -> String.UnicodeScalarView {
        var ink = text.unicodeScalars.filter { !isWhitespaceToAnyone($0) }
        if ink.last == cutMark { ink.removeLast() }
        return ink
    }

    /// Foundation counts U+200B, the zero-width space, and Unicode does not.
    private static func isWhitespaceToAnyone(_ scalar: Unicode.Scalar) -> Bool {
        scalar.properties.isWhitespace || CharacterSet.whitespacesAndNewlines.contains(scalar)
    }

    /// A headline or a tool's name without the spaces, tabs, line feeds and carriage returns around
    /// it, "" when there is nothing else: in a name a CR is a space (`legibleName`). Foundation's set
    /// would take U+200B and the other spaces too. Never for a detail, where a CR is a character:
    /// that is `trimmedDetail`.
    static func trimmedName(_ name: String?) -> String {
        trimmed(name) { isBlankOrBreak($0) || $0 == "\r" }
    }

    /// A detail without the spaces, tabs and line feeds around it, "" when there is nothing else. A
    /// CR stays, like every other space: a shell runs them.
    static func trimmedDetail(_ detail: String?) -> String {
        trimmed(detail, isBlankOrBreak)
    }

    private static func trimmed(_ text: String?, _ goes: (Unicode.Scalar) -> Bool) -> String {
        guard let scalars = text?.unicodeScalars,
              let first = scalars.firstIndex(where: { !goes($0) }),
              let last = scalars.lastIndex(where: { !goes($0) })
        else { return "" }
        return String(scalars[first...last])
    }

    /// The first of the leading lines, its own U+23CE written out, and "…" when more follow it.
    static func openingLine(_ detail: String?) -> String? {
        let lines = leadingLines(detail.map(writingOutMarks), limit: 2)
        guard let first = lines.first else { return nil }
        return lines.count > 1 ? first + " …" : first
    }

    /// What stands on one line where the text broke into the next, and nothing else in a banner's
    /// body: the character a text holds itself goes through `writingOutMarks`.
    static let lineBreakMark = " ⏎ "

    /// `text` with its own U+23CE written out. Drawn, "rm -rf build ⏎ ~" on one line would be the
    /// banner of two. By scalar, as a variation selector can follow it, and before the text is made
    /// legible: beside the escape a selector or a joiner has nothing to shape, and is written out.
    static func writingOutMarks(_ text: String) -> String {
        text.unicodeScalars.split(separator: "⏎", omittingEmptySubsequences: false)
            .map { String($0) }.joined(separator: #"\u{23CE}"#)
    }

    /// Every leading line, on one line. The breaks are drawn: a command after a comment runs, and
    /// joined with a space it would read as part of the comment.
    static func oneLine(_ detail: String?) -> String? {
        let lines = leadingLines(detail.map(writingOutMarks), limit: .max).compactMap(collapse)
        return lines.isEmpty ? nil : lines.joined(separator: lineBreakMark)
    }

    /// A headline is one line: a multi-line shell command must not break the row. Split by scalar:
    /// a space and the combining mark after it are one whitespace `Character`, and the mark stays.
    private static func collapse(_ text: String?) -> String? {
        guard let text else { return nil }
        return text.unicodeScalars.split(whereSeparator: \.properties.isWhitespace).map { String($0) }.joined(separator: " ")
    }

    /// nil when there is no headline; the detail is dropped when it only repeats it,
    /// which is what keeps the row's chevron off a one-word command. A headline that
    /// *ends* with the detail repeats it too — "Edit WalletView.swift" over
    /// "WalletView.swift" is a chevron that opens onto the line above it.
    ///
    /// Not under a description: those are words about the command, and the command under them
    /// is what Allow runs, whatever the words end with. And never a detail that holds a CR: the
    /// headline is a name, which shows a CR as a space, so only the detail shows it.
    private static func plain(headline: String, detail: String?, isDescription: Bool = false) -> ToolSummary? {
        let headline = cap(headline, maxHeadlineLength)
        guard !headline.isEmpty else { return nil }
        let body = detail.map { cap($0, maxDetailLength) } ?? ""
        let text = trimmedDetail(body)
        let holdsCR = text.unicodeScalars.contains("\r")
        let repeats = text.isEmpty || (!isDescription && !holdsCR && headline.hasSuffix(text))
        return ToolSummary(
            headline: headline, detail: repeats ? nil : body, attention: nil, headlineIsDescription: isDescription
        )
    }

    /// What a cut text ends in.
    private static let cutMark: Unicode.Scalar = "…"

    private static func cap(_ text: String, _ limit: Int) -> String {
        guard text.count > limit else { return text }
        return String(text.prefix(limit - 1)) + String(cutMark)
    }

    /// Codex's editor tool. `tool_input.command` is the patch itself, and its header
    /// lines name the files — `*** Update File: src/main.rs`. The headline is the
    /// first of those in the app's own verbs, with a count when the patch spans more
    /// than one file; the detail is the patch (`commandText`), so the expanded row shows it whole.
    ///
    /// The cap is applied here rather than trusted to the caller: a patch can name a
    /// file whose basename alone overruns the row.
    private static func applyPatchSummary(_ toolInput: [String: Any]) -> ToolSummary? {
        guard let patch = toolInput["command"] as? String else { return nil }
        let files = patchFiles(in: patch)
        guard let first = files.first else { return nil }
        var headline = "\(first.verb) \((first.path as NSString).lastPathComponent)"
        if files.count > 1 { headline += " +\(files.count - 1) more" }
        return ToolSummary(
            headline: cap(headline, maxHeadlineLength),
            detail: commandText(patch),
            attention: nil
        )
    }

    /// `*** Update File: <path>` / `*** Add File:` / `*** Delete File:`, in order.
    private static func patchFiles(in patch: String) -> [(verb: String, path: String)] {
        let markers = [("*** Update File:", "Edit"), ("*** Add File:", "Create"), ("*** Delete File:", "Delete")]
        var out: [(verb: String, path: String)] = []
        for raw in patch.components(separatedBy: "\n") {
            // `.whitespacesAndNewlines`, not `.whitespaces`: a patch written on
            // Windows ends every line with a carriage return, and it would otherwise
            // become the last character of the filename.
            let line = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            for (marker, verb) in markers where line.hasPrefix(marker) {
                let path = line.dropFirst(marker.count).trimmingCharacters(in: .whitespacesAndNewlines)
                if !path.isEmpty { out.append((verb, path)) }
            }
        }
        return out
    }
}
