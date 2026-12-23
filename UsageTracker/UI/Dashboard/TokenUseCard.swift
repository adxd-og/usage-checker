import SwiftUI

/// Insights' "Where the tokens went" (spec 2026-12-23 features 4.5 § F3): three shares of the
/// last 30 days, one under the other. The figures are `TokenUseRules`', worked out by the cost
/// log's actor, the words `TokenUseCopy`'s. `InsightsView` puts it on its card.
struct TokenUseCard: View {
    let use: TokenUse

    var body: some View {
        VStack(alignment: .leading, spacing: InsightsMetrics.tokenUseSpacing) {
            header
            VStack(spacing: 0) {
                ForEach(Array(TokenUseCopy.rows(use).enumerated()), id: \.element.id) { index, row in
                    line(row)
                        .overlay(alignment: .top) {
                            if index > 0 {
                                Rectangle()
                                    .fill(.om(.hairline))
                                    .frame(height: InsightsMetrics.projectDividerHeight)
                                    .accessibilityHidden(true)
                            }
                        }
                }
            }
            Text(TokenUseCopy.caption)
                .font(.system(size: InsightsMetrics.figureCaptionSize))
                .foregroundStyle(.om(.secondary))
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// The title with the period on its baseline, as the session window's header has its start.
    private var header: some View {
        HStack(alignment: .firstTextBaseline, spacing: InsightsMetrics.sessionHeaderSpacing) {
            Text(TokenUseCopy.title)
                .font(.system(size: InsightsMetrics.sessionTitleSize, weight: .semibold))
                .foregroundStyle(.om(.text))
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: InsightsMetrics.sessionHeaderSpacing)
            Text(TokenUseCopy.period)
                .font(.system(size: InsightsMetrics.sessionTrailingSize))
                .foregroundStyle(.om(.secondary))
                .lineLimit(1)
        }
    }

    /// Name · share · dollars or a count.
    private func line(_ row: TokenUseRow) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: InsightsMetrics.projectColumnGap) {
            Text(row.title)
                .font(.system(size: InsightsMetrics.projectNameSize, weight: .semibold))
                .foregroundStyle(.om(.text))
                .lineLimit(1)
                .frame(width: InsightsMetrics.tokenUseNameWidth, alignment: .leading)
            Text(row.share)
                .font(OMFont.numerals(size: InsightsMetrics.projectCostSize, weight: .semibold))
                .foregroundStyle(.om(.text))
                .lineLimit(1)
                .frame(width: InsightsMetrics.tokenUseShareWidth, alignment: .trailing)
            Text(row.detail ?? "")
                .font(.system(size: InsightsMetrics.projectTurnsSize))
                .foregroundStyle(.om(.secondary))
                .lineLimit(1)
                .frame(width: InsightsMetrics.tokenUseDetailWidth, alignment: .trailing)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, InsightsMetrics.projectRowVerticalPadding)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(row.spoken)
    }
}
