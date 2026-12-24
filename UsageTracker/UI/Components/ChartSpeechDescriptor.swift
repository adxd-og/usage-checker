import Accessibility
import SwiftUI

extension View {
    /// The chart as one element: its name, what it comes to, and its points in VoiceOver's chart
    /// details. Its marks would each be a stop under the raw names of their scales.
    func omChartSpeech(_ speech: ChartSpeech) -> some View {
        accessibilityElement(children: .ignore)
            .accessibilityLabel(speech.label)
            .accessibilityValue(speech.summary)
            .accessibilityChartDescriptor(ChartSpeechDescriptor(speech: speech))
    }
}

private struct ChartSpeechDescriptor: AXChartDescriptorRepresentable {
    let speech: ChartSpeech

    func makeChartDescriptor() -> AXChartDescriptor {
        let speech = self.speech
        let from = speech.domain.lowerBound.timeIntervalSinceReferenceDate
        let to = speech.domain.upperBound.timeIntervalSinceReferenceDate
        return AXChartDescriptor(
            title: speech.title,
            summary: speech.summary,
            xAxis: AXNumericDataAxisDescriptor(title: HistoryCopy.timeAxis, range: from...to, gridlinePositions: []) {
                speech.dateText(Date(timeIntervalSinceReferenceDate: $0))
            },
            yAxis: AXNumericDataAxisDescriptor(title: speech.valueTitle, range: speech.valueRange, gridlinePositions: []) {
                speech.valueText($0)
            },
            additionalAxes: [],
            series: speech.series().map { series in
                AXDataSeriesDescriptor(
                    name: series.name,
                    isContinuous: speech.isLine,
                    dataPoints: series.points.map {
                        AXDataPoint(x: $0.x.timeIntervalSinceReferenceDate, y: $0.y, additionalValues: [], label: $0.text)
                    }
                )
            }
        )
    }

    /// Without this the first chart's points stay when the range or the provider changes.
    func updateChartDescriptor(_ descriptor: AXChartDescriptor) {
        let now = makeChartDescriptor()
        descriptor.title = now.title
        descriptor.summary = now.summary
        descriptor.xAxis = now.xAxis
        descriptor.yAxis = now.yAxis
        descriptor.series = now.series
    }
}
