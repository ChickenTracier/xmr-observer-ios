import SwiftUI
import WidgetKit

private struct Entry: TimelineEntry {
    let date: Date
    let snapshot: WidgetSnapshot?
}

private struct Provider: TimelineProvider {
    func placeholder(in context: Context) -> Entry { Entry(date: .now, snapshot: nil) }
    func getSnapshot(in context: Context, completion: @escaping (Entry) -> Void) {
        completion(Entry(date: .now, snapshot: WidgetSnapshot.load()))
    }
    func getTimeline(in context: Context, completion: @escaping (Timeline<Entry>) -> Void) {
        let now = Date.now
        completion(Timeline(entries: [Entry(date: now, snapshot: WidgetSnapshot.load())], policy: .after(now.addingTimeInterval(1800))))
    }
}

private enum MetricKind: String, CaseIterable {
    case revenue, active, payout, pplns

    var title: LocalizedStringKey {
        switch self {
        case .revenue: "24h observed revenue"
        case .active: "Active shares"
        case .payout: "Last payout"
        case .pplns: "PPLNS status"
        }
    }

    var symbol: String {
        switch self {
        case .revenue: "chart.bar"
        case .active: "circle.grid.3x3.fill"
        case .payout: "clock"
        case .pplns: "chart.xyaxis.line"
        }
    }
}

@MainActor
private struct MetricConfiguration {
    let metric: MetricKind
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "xmr." + metric.rawValue, provider: Provider()) { entry in
            VStack(alignment: .leading, spacing: 5) {
                Label(metric.title, systemImage: metric.symbol)
                    .font(.caption).foregroundStyle(.secondary)
                if let snapshot = entry.snapshot {
                    value(snapshot).font(.headline).minimumScaleFactor(0.55).monospacedDigit()
                    Text(snapshot.miner).font(.caption).lineLimit(1)
                    if let updated = snapshot.updated {
                        Text(updated, style: .relative).font(.caption2).foregroundStyle(.secondary)
                    }
                } else { Text("Unavailable").font(.headline) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .containerBackground(.fill.tertiary, for: .widget)
            .widgetURL(URL(string: metric == .payout ? "xmrobserver://activity" : "xmrobserver://overview"))
        }
        .configurationDisplayName(Text(metric.title))
        .description("Shows the last synchronized XMR Observer snapshot.")
        .supportedFamilies([.systemSmall,.systemMedium])
    }

    @ViewBuilder private func value(_ snapshot: WidgetSnapshot) -> some View {
        switch metric {
        case .revenue:
            if let amount = snapshot.revenue { Text("\(amount) XMR") } else { Text("Unavailable") }
        case .active:
            if let count = snapshot.active { Text(count, format: .number) } else { Text("Unavailable") }
        case .payout:
            if let at = snapshot.latestPayout { Text(at, style: .relative) } else { Text("Unavailable") }
        case .pplns:
            if let fraction = snapshot.shareFraction { Text(fraction, format: .percent.precision(.fractionLength(3))) }
            else { Text("Unavailable") }
        }
    }
}

private struct RevenueWidget: Widget {
    var body: some WidgetConfiguration { MetricConfiguration(metric: .revenue).body }
}

private struct ActiveSharesWidget: Widget {
    var body: some WidgetConfiguration { MetricConfiguration(metric: .active).body }
}

private struct LastPayoutWidget: Widget {
    var body: some WidgetConfiguration { MetricConfiguration(metric: .payout).body }
}

private struct PPLNSWidget: Widget {
    var body: some WidgetConfiguration { MetricConfiguration(metric: .pplns).body }
}

@main
struct XMRWidgets: WidgetBundle {
    var body: some Widget {
        RevenueWidget()
        ActiveSharesWidget()
        LastPayoutWidget()
        PPLNSWidget()
    }
}
