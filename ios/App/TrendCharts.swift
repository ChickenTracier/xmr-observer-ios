import Charts
import SwiftUI

enum ChartScreen: Hashable {
    case details, charts
}

enum ChartLayout: CaseIterable, Hashable, Identifiable {
    case combined, separate

    var id: Self { self }
    var title: LocalizedStringKey { self == .combined ? "Combined" : "Separate" }
}

struct ChartOptions<Key: Hashable & Identifiable>: View {
    let keys: [Key]
    let title: (Key) -> Text
    @Binding var selected: Set<Key>
    @Binding var layout: ChartLayout

    var body: some View {
        Menu("Chart options", systemImage: "slider.horizontal.3") {
            Picker("Chart layout", selection: $layout) {
                ForEach(ChartLayout.allCases) { Text($0.title).tag($0) }
            }
            if !keys.isEmpty {
                Section("Series") {
                    ForEach(keys) { key in
                        Toggle(isOn: Binding(
                            get: { selected.contains(key) },
                            set: { enabled in
                                if enabled { selected.insert(key) } else { selected.remove(key) }
                            }
                        )) { title(key) }
                    }
                }
            }
        }
        .accessibilityIdentifier("chartOptions")
    }
}

struct TrendPoint: Identifiable {
    let bucket: Int
    let value: Double
    let displayValue: String
    let limits: ClosedRange<Double>?

    var id: Int { bucket }

    init(bucket: Int, value: Double, displayValue: String, limits: ClosedRange<Double>? = nil) {
        self.bucket = bucket
        self.value = value
        self.displayValue = displayValue
        self.limits = limits
    }
}

struct TrendSeries: Identifiable {
    let title: String
    let color: Color
    let points: [TrendPoint]

    var id: String { title }
}

struct TrendCharts: View {
    enum Style { case stacked, grouped, line }

    let title: LocalizedStringKey
    let unit: String
    let buckets: ChartBuckets
    let series: [TrendSeries]
    let style: Style
    let layout: ChartLayout

    var body: some View {
        let available = series.filter { !$0.points.isEmpty }
        if !available.isEmpty {
            Section(title) {
                if style != .line && (layout == .separate || available.count == 1) {
                    ForEach(available) { item in
                        VStack(alignment: .leading, spacing: 12) {
                            Text(item.title).font(.subheadline.weight(.semibold))
                            plot([item]).accessibilityLabel(Text(item.title))
                        }
                    }
                } else {
                    plot(available).accessibilityLabel(Text(title))
                }
            }
        }
    }

    private func plot(_ items: [TrendSeries]) -> some View {
        Chart {
            ForEach(items) { series in
                if style == .line {
                    line(series)
                } else {
                    ForEach(series.points) { point in
                        if style == .stacked {
                            bar(point, title: series.title)
                        } else {
                            bar(point, title: series.title)
                                .position(by: .value("Series", series.title))
                        }
                    }
                }
            }
        }
        .chartXScale(domain: -0.5...max(0.5, Double(buckets.buckets.count) - 0.5))
        .chartXAxis {
            AxisMarks(values: ticks) { value in
                AxisTick()
                if let index = value.as(Double.self).map(Int.init), buckets.buckets.indices.contains(index) {
                    AxisValueLabel {
                        Text(buckets.buckets[index].anchor, format: buckets.hourly ? .dateTime.hour() : .dateTime.month(.abbreviated).day())
                    }
                }
            }
        }
        .chartYAxis {
            AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { value in
                AxisGridLine()
                if let amount = value.as(Double.self) {
                    AxisValueLabel { Text(amount, format: .number.precision(.significantDigits(1...4))) }
                }
            }
        }
        .chartYAxisLabel(unit, position: .leading)
        .chartForegroundStyleScale(domain: items.map(\.title), range: items.map(\.color))
        .chartLegend(items.count > 1 ? .visible : .hidden)
        .frame(minHeight: 190)
    }

    private func bar(_ point: TrendPoint, title: String) -> some ChartContent {
        BarMark(x: .value("Time bucket", Double(point.bucket)), y: .value(unit, point.value))
            .foregroundStyle(by: .value("Series", title))
            .accessibilityLabel(Text(title) + Text(" · ") + Text(buckets.buckets[point.bucket].interval.start, format: .dateTime))
            .accessibilityValue(Text(point.displayValue))
    }

    @ChartContentBuilder
    private func line(_ series: TrendSeries) -> some ChartContent {
        ForEach(Array(segments(series.points).enumerated()), id: \.offset) { index, points in
            ForEach(points) { point in
                LineMark(x: .value("Time bucket", Double(point.bucket)), y: .value(unit, point.value),
                         series: .value("Sample sequence", index))
                    .foregroundStyle(by: .value("Series", series.title))
                    .lineStyle(StrokeStyle(lineWidth: 2))
                    .accessibilityHidden(true)
            }
        }
        ForEach(series.points) { point in
            if let limits = point.limits {
                RuleMark(x: .value("Time bucket", Double(point.bucket)), yStart: .value(unit, limits.lowerBound),
                         yEnd: .value(unit, limits.upperBound))
                    .foregroundStyle(series.color.opacity(0.30))
                    .lineStyle(StrokeStyle(lineWidth: 3))
                    .accessibilityHidden(true)
            }
            PointMark(x: .value("Time bucket", Double(point.bucket)), y: .value(unit, point.value))
                .foregroundStyle(by: .value("Series", series.title))
                .accessibilityLabel(Text(series.title) + Text(" · ") + Text(buckets.buckets[point.bucket].interval.start, format: .dateTime))
                .accessibilityValue(Text(point.displayValue))
        }
    }

    private func segments(_ points: [TrendPoint]) -> [[TrendPoint]] {
        points.reduce(into: []) { segments, point in
            if segments.last?.last?.bucket == point.bucket - 1 {
                segments[segments.count - 1].append(point)
            } else {
                segments.append([point])
            }
        }
    }

    private var ticks: [Double] {
        let count = buckets.buckets.count
        let step = max(1, (count + 3) / 4)
        return stride(from: 0, to: count, by: step).map(Double.init)
    }
}

extension EventKind {
    var chartColor: Color {
        switch self {
        case .payout: return .orange
        case .share: return .blue
        case .uncle: return .teal
        case .orphan: return .purple
        default:
            let palette: [Color] = [.pink, .indigo, .mint, .cyan, .brown, .red, .green, .gray]
            let index = Self.allCases.firstIndex(of: self) ?? 0
            return palette[index % palette.count]
        }
    }
}
