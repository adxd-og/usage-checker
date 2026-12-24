import SwiftUI

/// What the Dashboard's tabs share: the column, a card and its title line, a list of chats, from
/// the `Dashboard-*.dc.html` mockups. Numbers only; the views read them and set the weight. What
/// one tab alone draws stays in that tab's own enum, also where the number happens to be the same.
enum DashboardCardLayout {}

// MARK: - The column (`padding: 24px 32px 32px 30px; gap: 20px`)

extension DashboardCardLayout {
    /// Under the title row: the mockups' 20 pt, less the 12 pt `DashboardHeader` leaves under
    /// itself.
    static let headerGap: CGFloat = 8
    /// Between cards, and between a controls row and the first of them.
    static let spacing: CGFloat = 20
    /// Under the last card. The sides and the top are `DashboardShellLayout`'s. History's page ends
    /// in a spacer of this height, which stands `spacing` under the last card, not against it.
    static let columnBottom: CGFloat = 32
    /// Between the controls of a row (`gap: 10px`).
    static let controlSpacing: CGFloat = 10
}

// MARK: - A card's title line

extension DashboardCardLayout {
    /// "Cost per day", "Live", "What filled this week": 15 px, the mockups' weight 650.
    static let titleSize: CGFloat = 15
    /// The caption on the title's line: 12.5 px.
    static let captionSize: CGFloat = 12.5
    /// Between the title and the caption beside it (`gap: 10px`).
    static let captionSpacing: CGFloat = 10
    /// Between the title and what sits at the line's trailing edge (`gap: 12px`).
    static let titleSpacing: CGFloat = 12
    /// Under the title line of a list of chats (`padding-bottom: 12px`).
    static let headerBottom: CGFloat = 12
}

// MARK: - A card's padding (`padding: 20px 24px`)

extension DashboardCardLayout {
    static let verticalPadding: CGFloat = 20
    static let horizontalPadding: CGFloat = 24
    /// Under a list, whose last row has a padding of its own (`padding: 20px 24px 8px`).
    static let listBottomPadding: CGFloat = 8
    static var listPadding: EdgeInsets { EdgeInsets(top: verticalPadding, leading: horizontalPadding, bottom: listBottomPadding, trailing: horizontalPadding) }
    /// Around a chart, and between its title line and the plot (`padding: 20px 24px 14px; gap: 10px`).
    static var chartPadding: EdgeInsets { EdgeInsets(top: verticalPadding, leading: horizontalPadding, bottom: 14, trailing: horizontalPadding) }
    static let chartSpacing: CGFloat = 10
}

// MARK: - A chat's row, in History's list and in Limits'

extension DashboardCardLayout {
    /// The name 13.5 px 650, the project 12 px. History draws more at the project's size: the
    /// legends of its two charts, and in an open chat a token kind's name and note and a sub-agent's
    /// line. Limits draws the sentence of a window with no chats at it too.
    static let rowTitleSize: CGFloat = 13.5
    static let rowSubtitleSize: CGFloat = 12
    /// Between the row's columns (`column-gap: 18px`).
    static let columnGap: CGFloat = 18
    /// The least a chat's name keeps before the row folds: 2.7's figure (the mockups'
    /// `minmax(0, 1fr)` has no floor).
    static let titleMinWidth: CGFloat = 160
    /// The chevron before the name: its square, and the mark in it.
    static let chevronWidth: CGFloat = 22
    static let chevronSize: CGFloat = 11
}
