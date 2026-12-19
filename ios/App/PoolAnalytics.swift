import Charts
import SwiftUI

struct PoolAnalytics: View {
    let defaultFeeds: [Chain: Feed]

    @State private var chain: Chain = .nano
    @State private var days = 7
    @State private var refreshed: [Chain: Feed] = [:]
    @State private var failed = Set<Chain>()

    private var feed: Feed? { refreshed[chain] ?? defaultFeeds[chain] }
    private var period: DateInterval { DateInterval(start: .now.addingTimeInterval(-Double(days) * 86400), end: .now) }

    var body: some View {
        List {
            Section {
                Picker("Sidechain", selection: $chain) {
                    ForEach(Chain.observed) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented)
                Picker("Period", selection: $days) {
                    Text("7d").tag(7)
                    Text("30d").tag(30)
                    Text("90d").tag(90)
                }
                .pickerStyle(.segmented)
            }
            Section("Pool snapshot") {
                if failed.contains(chain) || feed?.health.failed == true {
                    Label("Observer unavailable", systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                }
                if let pool = feed?.pool {
                    Metric("Estimated pool hashrate", value: "\(pool.sidechain.estimatedHashrate.formatted(.number.precision(.fractionLength(0)))) H/s")
                    Metric("Pool share difficulty", value: pool.sidechain.difficulty.formatted())
                    Metric("Monero network difficulty", value: pool.mainchain.difficulty.formatted())
                    Metric("Sidechain tip", value: pool.sidechain.height.formatted())
                    if let last = feed?.health.lastSuccess {
                        LabeledContent("Last successful update") { Text(last, format: .dateTime) }
                    }
                } else {
                    Text("Awaiting synchronization").foregroundStyle(.secondary)
                }
            }
            Section("Blocks observed") {
                if let feed, feed.health.lastSuccess != nil { discoveries(feed) }
                else { Text("Unavailable").foregroundStyle(.secondary) }
            }
            if let feed {
                let samples = feed.observations.filter { period.contains($0.at) }
                if samples.count > 1 {
                    Section("Pool hashrate trend") {
                        Chart(samples, id: \.at) { sample in
                            LineMark(x: .value("Date", sample.at),
                                     y: .value("Hashrate (H/s)", sample.pool.sidechain.estimatedHashrate))
                                .foregroundStyle(Color.accentColor)
                        }
                        .frame(height: 150)
                        Text("Estimated from Observer snapshots collected on this device.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            Section {
                NavigationLink("Pool rules") { MiningRules(kind: .pool) }
                Link("Open Observer", destination: chain.endpoint)
            }
        }
        .navigationTitle("Pool analytics")
        .task(id: chain) { if feed?.health.stale() ?? true { await refresh(chain) } }
        .refreshable { await refresh(chain) }
    }

    @ViewBuilder private func discoveries(_ feed: Feed) -> some View {
        let all = feed.blocks.compactMap(\.mainBlock.timestamp).map { Date(timeIntervalSince1970: Double($0)) }
        let window = period
        let found = all.filter { window.contains($0) }.sorted()
        let complete = feed.blocks.count < 100 || (all.min().map { $0 <= window.start } ?? false)
        Metric("Observed blocks in period", value: found.count.formatted())
        if found.count > 1, let first = found.first, let last = found.last {
            let average = last.timeIntervalSince(first) / Double(found.count - 1)
            let interval = Duration.seconds(average).formatted(.units(allowed: [.hours, .minutes], width: .abbreviated, maximumUnitCount: 2))
            Metric("Mean observed block interval", value: interval)
        }
        if !complete {
            Text("Observer limits this list to 100 discoveries. Earlier blocks may be outside the returned history.")
                .font(.caption).foregroundStyle(.secondary)
        }
        let grouped = Dictionary(grouping: found) { Calendar.current.startOfDay(for: $0) }
        if !grouped.isEmpty {
            Chart(grouped.keys.sorted(), id: \.self) { day in
                BarMark(x: .value("Date", day, unit: .day), y: .value("Blocks", grouped[day]?.count ?? 0))
                    .foregroundStyle(Color.accentColor.gradient).cornerRadius(3)
            }
            .frame(height: 155)
            .accessibilityLabel("Pool discoveries per day")
        }
    }

    private func refresh(_ selected: Chain) async {
        do {
            async let snapshot = ObserverClient.shared.pool(selected.endpoint)
            async let history = ObserverClient.shared.found(selected.endpoint)
            let (pool, blocks) = try await (snapshot, history)
            try Task.checkCancellation()
            var value = refreshed[selected] ?? defaultFeeds[selected] ?? Feed()
            value.pool = pool
            value.blocks = blocks
            value.health = ProviderHealth(lastSuccess: .now, lastAttempt: .now, failed: false)
            if let last = value.observations.last, Date.now.timeIntervalSince(last.at) >= 300 {
                value.observations.append(.init(at: .now, pool: pool, rewardShare: nil))
            } else if value.observations.isEmpty {
                value.observations = [.init(at: .now, pool: pool, rewardShare: nil)]
            }
            refreshed[selected] = value
            failed.remove(selected)
        } catch {
            if !Task.isCancelled { failed.insert(selected) }
        }
    }
}
