import CoreGraphics
import Foundation

/// One line of the strip, for the eyes and for VoiceOver.
struct HotkeyAnswerLine: Equatable, Sendable {
    /// "Allowed · Usage tracker · fix the login"
    let title: String
    /// "Bash: npm test", or "Sandbox off · Bash: npm test"
    let text: String
    /// All of it, the answer first. The row's line is announced at the same moment
    /// (`AgentRowTraces.show`), and whether both are heard is not known.
    let spoken: String
}

/// What the strip says and where it hangs (features 4.5 § F7). The words are the row's.
enum HotkeyAnswerRules {
    /// Twice the row's line: that one replaces a text the person has read, this may be the first of it.
    static let duration: TimeInterval = 4
    /// The most the second line holds, how it ran included.
    static let maxCall = 120
    /// The most the strip takes; two lines of the call fit.
    static let room = CGSize(width: 420, height: 200)
    /// Between the notch, or the menu bar, and the strip.
    static let gap: CGFloat = 6

    /// The place is the row's label, so two agents of one project are told apart. The name is the
    /// agent's own, or its user's, and a banner never shows it, because macOS shows banners on a
    /// locked screen. It may stand here: a locked screen silences the keys, so no strip comes up.
    static func line(
        _ kind: AgentRowTrace.Kind, request: PendingPermission, project: String?, name: String?
    ) -> HotkeyAnswerLine {
        let answer = AgentRowTraceRules.text(kind)
        let place = project.map { AgentToolSummary.legibleName(SessionCopy.liveLabel(project: $0, name: name)) } ?? ""
        let call = AgentRowText.heldCall(request)
        let marks = request.runMarks.words
        // How it ran stands first: the strip draws two lines and cuts what is left over.
        let room = maxCall - (marks.map { $0.count + 3 } ?? 0)
        let shown: [String?] = [marks, AgentNotificationRules.truncate(call, limit: room)]
        let spoken: [String?] = [call, marks, place.isEmpty ? nil : "in \(place)"]
        return HotkeyAnswerLine(
            title: place.isEmpty ? answer : "\(answer) · \(place)",
            text: shown.compactMap { $0 }.joined(separator: " · "),
            spoken: "\(answer). " + spoken.compactMap { $0 }.joined(separator: ", ")
        )
    }

    /// A press that answered nothing. It names no request: which one was meant is what is not known.
    static func line(notAnswered miss: HotkeyMiss) -> HotkeyAnswerLine {
        let next = HotkeyCopy.notAnswered(miss)
        return HotkeyAnswerLine(
            title: HotkeyCopy.notAnsweredTitle, text: next, spoken: "\(HotkeyCopy.notAnsweredTitle). \(next)"
        )
    }

    /// Centred under the notch, physical or virtual, else under the menu bar, else under the top edge.
    static func frame(size: CGSize, on screen: IslandScreen) -> CGRect {
        let notch = screen.islandNotch
        let ceiling = min(
            screen.visibleFrame.maxY, screen.frame.maxY - screen.menuBarHeight, notch?.minY ?? .infinity
        )
        let width = size.width.rounded(.up)
        let height = size.height.rounded(.up)
        return CGRect(
            x: ((notch?.midX ?? screen.frame.midX) - width / 2).rounded(),
            y: (ceiling - gap - height).rounded(.down),
            width: width, height: height
        )
    }
}

/// Which line is up. A later one replaces it and has its own time.
struct HotkeyStripState: Equatable {
    private(set) var line: HotkeyAnswerLine?
    private var number = 0

    /// `next` goes up. Its number is for the timer that ends it. The same line again starts its time
    /// over and is not news, so it is not spoken again.
    mutating func show(_ next: HotkeyAnswerLine) -> (number: Int, isNew: Bool) {
        let isNew = next != line
        line = next
        number += 1
        return (number, isNew)
    }

    /// The time of line `number` is over. True when it is still the one that is up, and now gone.
    mutating func ended(_ number: Int) -> Bool {
        guard number == self.number else { return false }
        line = nil
        return true
    }
}
