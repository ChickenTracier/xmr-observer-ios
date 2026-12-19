import Charts
import SwiftUI

struct Dashboard: View {
    private enum Destination: Hashable {
        case poolAnalytics, poolRules, sidechain(Chain)
    }

    let profile: MinerProfile
    let feeds: [Chain: Feed]
    let refresh: @MainActor @Sendable () async -> Void

    @Environment(\.dynamicTypeSize) private var dynamicType
    @State private var range = 7
    @State private var start = Date.now.addingTimeInterval(-7 * 86400)
    @State private var end = Date.now
    @State private var destination: Destination?

    private var overview: WalletOverview { WalletOverview(feeds: feeds) }

    var body: some View {
        List {
            dashboardRow(hero)
            dashboardRow(summary)
            dashboardRow(payouts)
            dashboardRow(poolLinks)
            dashboardRow(sidechains)
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background(Color(uiColor: .systemGroupedBackground))
        .refreshable { await refresh() }
        .accessibilityIdentifier("dashboardFeed")
        .navigationDestination(item: $destination) { item in
            switch item {
            case .poolAnalytics: PoolAnalytics(defaultFeeds: feeds)
            case .poolRules: MiningRules(kind: .pool)
            case .sidechain(let chain):
                if let feed = feeds[chain] {
                    SidechainDetail(chain: chain, feed: feed, profile: profile)
                }
            }
        }
    }

    private func dashboardRow(_ content: some View) -> some View {
        content
            .frame(maxWidth: 1050)
            .frame(maxWidth: .infinity)
            .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
            .listRowSeparator(.hidden)
            .listRowBackground(Color.clear)
    }

    private var hero: some View {
        VStack(alignment: .leading, spacing: 15) {
            HStack(spacing: 9) {
                Image(systemName: "wallet.bifold")
                    .font(.subheadline.weight(.semibold)).padding(9)
                    .background(.white.opacity(0.13), in: Circle())
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    let abbreviated = ProfileValidation.abbreviated(profile.wallet)
                    if profile.displayName(feeds) != abbreviated {
                        Text(profile.displayName(feeds)).font(.subheadline.weight(.semibold))
                    }
                    Text(abbreviated)
                        .font(.subheadline.monospaced().weight(.medium))
                        .accessibilityIdentifier("activeWallet")
                }
                Spacer(minLength: 0)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text("Total observed").font(.subheadline.weight(.medium)).foregroundStyle(.white.opacity(0.75))
                if let total = xmr(overview.total()) {
                    Text(total)
                        .font(.system(.largeTitle, design: .rounded).weight(.semibold))
                        .monospacedDigit()
                        .contentTransition(.numericText())
                } else {
                    Text("Unavailable").font(.title2.weight(.semibold))
                }
            }
            if overview.coverage() == .partial {
                Label("Partial or cached totals", systemImage: "exclamationmark.triangle")
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(Color(red: 1, green: 0.79, blue: 0.55))
                    .accessibilityIdentifier("partialTotals")
            } else if let updated = feeds.values.compactMap(\.health.lastSuccess).min() {
                Text("Last successful update \(updated, style: .relative) ago")
                    .font(.footnote).foregroundStyle(.white.opacity(0.72))
            } else {
                Label("Awaiting synchronization", systemImage: "clock")
                    .font(.footnote).foregroundStyle(.white.opacity(0.72))
            }
        }
        .foregroundStyle(.white)
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            RoundedRectangle(cornerRadius: 22)
                .fill(LinearGradient(colors: [Color(red: 0.12, green: 0.13, blue: 0.17),
                                               Color(red: 0.26, green: 0.15, blue: 0.12)],
                                     startPoint: .topLeading, endPoint: .bottomTrailing))
        }
    }

    private var summary: some View {
        let activeFeeds = feeds.values.filter { $0.indexed != nil }
        let count = activeFeeds.reduce(0) { $0 + $1.active.count }
        let layout = dynamicType.isAccessibilitySize
            ? AnyLayout(VStackLayout(spacing: 10))
            : AnyLayout(HStackLayout(alignment: .top, spacing: 10))
        return layout {
            summaryTile("Active shares", icon: "square.stack") {
                if !activeFeeds.isEmpty { Text(count.formatted()).monospacedDigit() }
                else { Text("Unavailable") }
            }
            summaryTile("Last payout", icon: "arrow.down.to.line") {
                if let last = overview.payouts.map(\.date).max() { Text(last, style: .relative).monospacedDigit() }
                else { Text("Unavailable") }
            }
        }
    }

    private func summaryTile<Content: View>(_ title: LocalizedStringKey, icon: String,
                                            @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(title, systemImage: icon)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.secondary)
            content()
                .font(.title3.weight(.semibold))
                .frame(minHeight: 30, alignment: .topLeading)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .dashboardSurface()
        .accessibilityElement(children: .combine)
    }

    private var payouts: some View {
        let period = PeriodPicker.interval(range, start, end)
        let amount = overview.total(in: period)
        let days = amount == nil ? [] : dailyPayouts(period)
        let calendar = Calendar.current
        let firstDay = calendar.startOfDay(for: period.start)
        let lastDay = calendar.startOfDay(for: period.end)
        let chartEnd = calendar.date(byAdding: .day, value: 1, to: lastDay) ?? period.end
        return VStack(alignment: .leading, spacing: 14) {
            Text("Observed payouts").font(.headline)
            PeriodPicker(range: $range, start: $start, end: $end)
            Metric("Period revenue", value: xmr(amount))
            if !days.isEmpty {
                Chart(days) { item in
                    BarMark(x: .value("Date", item.day, unit: .day), y: .value("XMR", item.amount))
                        .foregroundStyle(Color(red: 0.86, green: 0.33, blue: 0.09).gradient)
                        .cornerRadius(3)
                        .accessibilityLabel(Text(item.day, format: .dateTime.month().day()))
                        .accessibilityValue(Text(item.amount.formatted(.number.precision(.fractionLength(0...12))) + " XMR"))
                }
                .chartXScale(domain: firstDay...chartEnd)
                .chartYAxis { AxisMarks(position: .leading, values: .automatic(desiredCount: 3)) }
                .chartXAxis { AxisMarks(values: .automatic(desiredCount: 4)) }
                .frame(height: 120)
                .accessibilityLabel("Daily payouts")
            }
            Text("Public outputs observed by Observer. History starts at the first synchronized range.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .padding(16)
        .dashboardSurface()
    }

    private var poolLinks: some View {
        VStack(spacing: 0) {
            Button { destination = .poolAnalytics } label: {
                dashboardLink("Pool analytics", icon: "chart.xyaxis.line")
            }
            .buttonStyle(.plain)
            Divider().padding(.leading, 15)
            Button { destination = .poolRules } label: {
                dashboardLink("Pool rules", icon: "book")
            }
            .buttonStyle(.plain)
        }
        .dashboardSurface()
    }

    private func dashboardLink(_ title: LocalizedStringKey, icon: String) -> some View {
        HStack {
            Label(title, systemImage: icon).font(.subheadline.weight(.semibold))
            Spacer()
            Image(systemName: "chevron.right").font(.caption.weight(.semibold))
                .foregroundStyle(.tertiary).accessibilityHidden(true)
        }
        .foregroundStyle(.primary)
        .padding(15)
        .contentShape(Rectangle())
    }

    private var sidechains: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Sidechains").font(.headline)
            LazyVGrid(columns: [GridItem(dynamicType.isAccessibilitySize ? .flexible() : .adaptive(minimum: 250), spacing: 10)],
                      alignment: .leading, spacing: 10) {
                ForEach(Chain.observed) { chain in
                    if let feed = feeds[chain] {
                        Button {
                            destination = .sidechain(chain)
                        } label: {
                            sidechainCard(chain, feed: feed, canOpen: true)
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("dashboard-sidechain-\(chain.rawValue)")
                    } else {
                        sidechainCard(chain, feed: nil, canOpen: false)
                    }
                }
            }
        }
    }

    private func sidechainCard(_ chain: Chain, feed: Feed?, canOpen: Bool) -> some View {
        let status = ChainStatus(feed)
        return VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 8) {
                Text(chain.label).font(.headline)
                Spacer()
                if canOpen {
                    Image(systemName: "chevron.right").font(.caption.weight(.semibold))
                        .foregroundStyle(.tertiary).accessibilityHidden(true)
                }
            }
            Label(status.title, systemImage: status.icon)
                .font(.footnote.weight(.medium)).foregroundStyle(status.tint)
            if let feed, feed.indexed == true {
                Metric("Active shares", value: feed.active.count.formatted())
                Metric("Reward Share", value: feed.rewardShare?.formatted(.percent.precision(.fractionLength(3))))
            } else if feed?.indexed == false {
                Text("Address has no miner record on this sidechain.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if let last = feed?.health.lastSuccess {
                Text(last, format: .dateTime.month().day().hour().minute())
                    .font(.caption2).foregroundStyle(.secondary).monospacedDigit()
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(15)
        .dashboardSurface()
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private struct PayoutDay: Identifiable {
        let day: Date
        let amount: Double
        var id: Date { day }
    }

    private func dailyPayouts(_ period: DateInterval) -> [PayoutDay] {
        var seen = Set<String>()
        var grouped: [Date: Decimal] = [:]
        for payment in overview.payouts where period.contains(payment.date) && seen.insert(payment.id).inserted {
            grouped[Calendar.current.startOfDay(for: payment.date), default: 0] += Decimal(payment.coinbaseReward)
        }
        return grouped.sorted { $0.key < $1.key }.map { day, value in
            PayoutDay(day: day, amount: NSDecimalNumber(decimal: Money.xmr(value)).doubleValue)
        }
    }
}

struct ChainStatus {
    let title: LocalizedStringKey
    let icon: String
    let tint: Color

    init(_ feed: Feed?) {
        if let feed {
            if feed.health.failed {
                (title, icon, tint) = ("Observer unavailable", "exclamationmark.circle", .orange)
            } else if feed.health.stale() {
                (title, icon, tint) = ("Cached data is stale", "clock.badge.exclamationmark", .orange)
            } else {
                (title, icon, tint) = ("Observer synchronized", "checkmark.circle", .green)
            }
        } else {
            (title, icon, tint) = ("Awaiting synchronization", "clock", .secondary)
        }
    }
}

private extension View {
    func dashboardSurface() -> some View {
        background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
            .overlay { RoundedRectangle(cornerRadius: 16).strokeBorder(Color.primary.opacity(0.07)) }
    }
}
