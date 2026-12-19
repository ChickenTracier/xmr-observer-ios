import SwiftUI

enum AnalyticsSeries: String, CaseIterable, Identifiable {
    case observedShares, expectedShares, observedRevenue, expectedRevenue, hashrate

    var id: Self { self }

    var title: String {
        switch self {
        case .observedShares: String(localized: "Observed shares")
        case .expectedShares: String(localized: "Expected share count")
        case .observedRevenue: String(localized: "Observed revenue")
        case .expectedRevenue: String(localized: "Expected gross revenue")
        case .hashrate: String(localized: "Estimated hashrate")
        }
    }

    private var color: Color {
        switch self {
        case .observedShares: .blue
        case .expectedShares: .purple
        case .observedRevenue: .orange
        case .expectedRevenue: .teal
        case .hashrate: .blue
        }
    }

    func series(_ data: [AnalysisBucket]) -> TrendSeries {
        let points = data.compactMap { item -> TrendPoint? in
            let value: Double?
            let display: String?
            var limits: ClosedRange<Double>?
            switch self {
            case .observedShares:
                let count = item.statistics?.discoveries
                value = count.flatMap { $0 > 0 ? Double($0) : nil }
                display = count?.formatted()
            case .expectedShares:
                value = item.statistics?.expected
                display = value?.formatted(.number.precision(.fractionLength(0...2)))
            case .observedRevenue, .expectedRevenue:
                let atomic = self == .observedRevenue ? item.payoutAtomic : item.statistics?.expectedAtomic
                value = atomic.map { NSDecimalNumber(decimal: Money.xmr($0)).doubleValue }
                display = xmr(atomic)
            case .hashrate:
                guard let stats = item.statistics, stats.discoveries > 0,
                      stats.lower95.isFinite, stats.upper95.isFinite else { return nil }
                value = stats.hashrate
                display = "\(stats.hashrate.formatted(.number.precision(.fractionLength(0)))) H/s"
                limits = stats.lower95...stats.upper95
            }
            guard let value, value.isFinite, let display else { return nil }
            return TrendPoint(bucket: item.index, value: value, displayValue: display, limits: limits)
        }
        return TrendSeries(title: title, color: color, points: points)
    }
}

struct AnalyticsCharts: View {
    let feed: Feed
    let period: DateInterval
    let inputs: Statistics.Inputs
    let selected: Set<AnalyticsSeries>
    let layout: ChartLayout

    var body: some View {
        if selected.isEmpty {
            ContentUnavailableView("Choose chart series", systemImage: "slider.horizontal.3")
        } else {
            plots
        }
    }

    @ViewBuilder
    private var plots: some View {
        let buckets = ChartBuckets(period)
        let data = AnalysisBucket.compute(feed, buckets: buckets, inputs: inputs)
        let series = Dictionary(uniqueKeysWithValues: selected.map { ($0, $0.series(data)) })
        let shares = [AnalyticsSeries.observedShares, .expectedShares].compactMap { series[$0] }
        let revenue = [AnalyticsSeries.observedRevenue, .expectedRevenue].compactMap { series[$0] }
        let hashrate = [series[.hashrate]].compactMap { $0 }
        let modeled = [AnalyticsSeries.expectedShares, .expectedRevenue, .hashrate].compactMap { series[$0] }
        let displayed = shares + revenue + hashrate
        if displayed.allSatisfy({ $0.points.isEmpty }) {
            ContentUnavailableView("No cached data for these chart series", systemImage: "chart.bar.xaxis")
        } else {
            TrendCharts(title: "Share production", unit: String(localized: "Share count"), buckets: buckets,
                        series: shares, style: .grouped, layout: layout)
            TrendCharts(title: "Revenue", unit: "XMR", buckets: buckets,
                        series: revenue, style: .grouped, layout: layout)
            TrendCharts(title: "Estimated hashrate", unit: "H/s", buckets: buckets,
                        series: hashrate, style: .line, layout: layout)
            Section {
                if let missing = missingSeries(displayed) {
                    LabeledContent("Unavailable", value: missing)
                }
                if hashrate.contains(where: { !$0.points.isEmpty }) {
                    Text("The ranges show 95% Poisson uncertainty.")
                }
                if data.contains(where: { $0.statistics?.approximated == true }),
                   modeled.contains(where: { !$0.points.isEmpty }) {
                    Text("Latest difficulty and reward fill gaps between snapshots. Estimates may change as history accumulates.")
                }
            }
            .font(.footnote)
        }
    }

    private func missingSeries(_ displayed: [TrendSeries]) -> String? {
        let names = displayed.filter { $0.points.isEmpty }.map(\.title)
        return names.isEmpty ? nil : names.formatted(.list(type: .and))
    }
}
