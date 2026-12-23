import SwiftUI
import XCTest
@testable import Omelette

/// Spec 2026-12-23 features 4.5 § F4: "The name gives way first when the row is narrow (the
/// island's half column is 220 pt); the project, "Needs you" and the tool line are never pushed out
/// by it. One rule decides the parts." The rule is tested by `AgentRowTitleTests`; this is the
/// layout that carries it to the screen: what `AgentTitleLayout` places, part by part, at each
/// width it can be offered.
@MainActor
final class AgentTitleLayoutVerificationTests: XCTestCase {
    /// What each part was last placed at. A part's placed width is what it draws in.
    private final class Sink: @unchecked Sendable {
        var placed: [String: CGRect] = [:]
    }

    /// Forwards everything to its one child and writes down the frame it was given.
    private struct Recorded: Layout {
        let sink: Sink
        let key: String

        func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
            subviews.first?.sizeThatFits(proposal) ?? .zero
        }

        func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
            sink.placed[key] = bounds
            subviews.first?.place(at: bounds.origin, proposal: proposal)
        }
    }

    private let size = OMAgentRowMetrics.popover.titleSize

    /// The row's title with its parts written as `OMAgentRow.titleLine` writes them.
    private func title(_ sink: Sink, project: String, name: String?, badge: String?) -> some View {
        Recorded(sink: sink, key: "title") {
            AgentTitleLayout(hasName: name != nil) {
                Recorded(sink: sink, key: "project") {
                    Text(project).lineLimit(1).truncationMode(.middle)
                }
                if let name {
                    Recorded(sink: sink, key: "name") {
                        Text(verbatim: " · \(name)").fontWeight(.regular).lineLimit(1).truncationMode(.tail)
                            .frame(minWidth: 0, alignment: .leading).clipped()
                    }
                }
                if let badge {
                    Recorded(sink: sink, key: "badge") {
                        Text(" · \(badge)").lineLimit(1).fixedSize()
                    }
                }
            }
            .font(.system(size: size, weight: .semibold))
        }
    }

    private func place(_ view: some View) {
        let renderer = ImageRenderer(content: view)
        _ = renderer.cgImage
    }

    private func wide(project: String, name: String?, badge: String?) -> [String: CGRect] {
        let sink = Sink()
        place(title(sink, project: project, name: name, badge: badge).frame(width: 2_000, alignment: .leading))
        return sink.placed
    }

    private func placed(project: String, name: String?, badge: String?, room: CGFloat) -> [String: CGRect] {
        let sink = Sink()
        place(title(sink, project: project, name: name, badge: badge).frame(width: room, alignment: .leading))
        return sink.placed
    }

    /// Every width from "the project does not fit" to "everything fits", in the island (no badge)
    /// and in the dashboard's row (with Needs you).
    func testWhatIsPlacedFollowsTheRuleAtEveryWidth() throws {
        for badge in [nil, "Needs you"] as [String?] {
            let whole = wide(project: "Usage tracker", name: "auth refactor", badge: badge)
            let project = try XCTUnwrap(whole["project"]).width
            let name = try XCTUnwrap(whole["name"]).width
            let badgeWidth = whole["badge"]?.width ?? 0
            XCTAssertGreaterThan(name, AgentRowText.minimumNameWidth, "the fixture's name can be cut")

            var room = (project + badgeWidth - 12).rounded(.down)
            while room <= (project + name + badgeWidth + 12).rounded(.up) {
                let rule = AgentRowText.titleWidths(project: project, name: name, badge: badgeWidth, room: room)
                let parts = placed(project: "Usage tracker", name: "auth refactor", badge: badge, room: room)
                let drawnProject = try XCTUnwrap(parts["project"]).width
                let drawnName = try XCTUnwrap(parts["name"]).width
                let at = "room \(room), badge \(badge ?? "none"), rule \(rule), drawn \(drawnProject) + \(drawnName)"

                if rule.project == project {
                    XCTAssertEqual(drawnProject, project, accuracy: 0.5, "the project is whole: \(at)")
                } else {
                    XCTAssertLessThanOrEqual(drawnProject, rule.project + 0.5, at)
                }
                if let ruled = rule.name {
                    XCTAssertGreaterThan(drawnName, 20, "the name the rule keeps is drawn: \(at)")
                    XCTAssertLessThanOrEqual(drawnName, ruled + 0.5, at)
                } else {
                    XCTAssertEqual(drawnName, 0, accuracy: 0.5, "left out, it takes no width: \(at)")
                }
                if badge != nil {
                    let drawnBadge = try XCTUnwrap(parts["badge"])
                    XCTAssertEqual(drawnBadge.width, badgeWidth, accuracy: 0.5, "Needs you is never cut: \(at)")
                }
                // The parts stand end to end and fill what the title said it needs.
                let sum = drawnProject + drawnName + (parts["badge"]?.width ?? 0)
                XCTAssertEqual(try XCTUnwrap(parts["title"]).width, sum, accuracy: 0.5, at)
                if rule.project == project { XCTAssertLessThanOrEqual(sum, room + 0.5, at) }
                room += 1
            }
        }
    }

    /// The row as it stands: a logo, the title over the second line, the elapsed time. Here the
    /// title is not offered a fixed frame, so what it was sized for and what it is placed for could
    /// part; a name the size counted and the placement dropped would leave a gap.
    func testInTheRowsOwnStacksTheTitleIsPlacedAsItWasSized() throws {
        let second = "Edit ChatName.swift and a long tail of words that needs cutting in any row this narrow"
        var drawnSomewhere = false
        var leftOutSomewhere = false
        for width in stride(from: CGFloat(150), through: 340, by: 1) {
            let sink = Sink()
            place(
                HStack(spacing: OMAgentRow.leadingSpacing) {
                    Color.clear.frame(width: 20, height: 20)
                    VStack(alignment: .leading, spacing: 1) {
                        title(sink, project: "Usage tracker", name: "auth refactor", badge: nil)
                        Text(second).font(.system(size: 11.5)).lineLimit(1)
                    }
                    Spacer(minLength: OMSpacing.xs)
                    Text("4m").font(.system(size: 11.5)).fixedSize()
                }
                .frame(width: width)
            )
            let project = try XCTUnwrap(sink.placed["project"]).width
            let name = try XCTUnwrap(sink.placed["name"]).width
            let all = try XCTUnwrap(sink.placed["title"]).width
            XCTAssertEqual(all, project + name, accuracy: 0.5, "row \(width): \(project) + \(name) in \(all)")
            if name > 0 { drawnSomewhere = true } else { leftOutSomewhere = true }
        }
        XCTAssertTrue(drawnSomewhere && leftOutSomewhere, "the sweep crosses the point where the name goes")
    }
}
