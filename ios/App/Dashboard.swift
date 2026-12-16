import Charts
import SwiftData
import SwiftUI

@MainActor
struct DashboardRoot: View {
    @Environment(\.modelContext) private var context
    @Environment(\.scenePhase) private var phase
    @Query(sort: \MinerProfile.created) private var profiles: [MinerProfile]
    @Query private var stored: [StoredFeed]
    @AppStorage(WalletSelection.key) private var selected = ""
    @State private var navigation = NavigationState.shared
    @State private var refreshing = Set<UUID>()
    @State private var failed = false

    private var profile: MinerProfile? {
        WalletSelection.current(in: profiles, preferred: selected)
    }

    private var feeds: [Chain: Feed] {
        guard let profile else { return [:] }
        return stored.reduce(into: [:]) { result, item in
            if item.profile == profile.id, item.fingerprint == profile.streamFingerprint,
               let chain = item.chain, let feed = item.read() { result[chain] = feed }
        }
    }

    var body: some View {
        Group {
            if let profile { tabs(profile) }
            else { NavigationStack { WalletSetup(currentWallet: nil) } }
        }
        .task(id: profile?.id) {
            try? Monitoring.shared.updateWidget(context)
            await refresh(force: false)
        }
        .onChange(of: phase) { _, phase in
            if phase == .active { Task { await refresh(force: false) } }
        }
        .alert("Could not save monitoring data", isPresented: $failed) {
            Button("OK", role: .cancel) {}
        }
    }

    private func tabs(_ profile: MinerProfile) -> some View {
        @Bindable var navigation = navigation
        return TabView(selection: $navigation.tab) {
            Tab("Overview", systemImage: "rectangle.grid.2x2", value: .overview) {
                NavigationStack {
                    Overview(profile: profile, feeds: feeds)
                        .navigationTitle("Overview")
                        .toolbar { toolbar }
                }
            }
            Tab("Activity", systemImage: "list.bullet.rectangle", value: .activity) {
                ActivityView(profile: profile, feeds: feeds, route: navigation.route?.profile == profile.id.uuidString ? navigation.route : nil)
                    .toolbar { toolbar }
            }
            Tab("Analytics", systemImage: "chart.xyaxis.line", value: .analytics) {
                NavigationStack {
                    AnalyticsView(profile: profile, feeds: feeds)
                        .navigationTitle("Analytics")
                        .toolbar { toolbar }
                }
            }
            Tab("Raffle", systemImage: "ticket", value: .raffle) {
                NavigationStack {
                    RaffleView(profile: profile)
                        .id(profile.id)
                        .navigationTitle("Raffle")
                        .toolbar { toolbar }
                }
            }
            Tab("Settings", systemImage: "gearshape", value: .settings) {
                NavigationStack {
                    SettingsView(profile: profile)
                        .navigationTitle("Settings")
                }
            }
        }
        .tabViewStyle(.sidebarAdaptable)
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) {
            Button {
                Task { await refresh(force: true) }
            } label: {
                if let id = profile?.id, refreshing.contains(id) { ProgressView() } else { Label("Refresh Observer", systemImage: "arrow.clockwise") }
            }
            .disabled(profile.map { refreshing.contains($0.id) } ?? true)
        }
    }

    private func refresh(force: Bool) async {
        guard let id = profile?.id, refreshing.insert(id).inserted else { return }
        defer { refreshing.remove(id) }
        do { try await Monitoring.shared.refresh(context, force: force) }
        catch is CancellationError {}
        catch { failed = true }
    }
}

struct PeriodPicker: View {
    @Binding var range: Int
    @Binding var start: Date
    @Binding var end: Date
    var body: some View {
        Picker("Period", selection: $range) {
            Text("24h").tag(1)
            Text("7d").tag(7)
            Text("30d").tag(30)
            Text("90d").tag(90)
            Text("Custom").tag(0)
        }
        .pickerStyle(.segmented)
        if range == 0 {
            DatePicker("From", selection: $start, in: ...end, displayedComponents: .date)
            DatePicker("Through", selection: $end, in: start...Date.now, displayedComponents: .date)
        }
    }

    static func interval(_ range: Int, _ start: Date, _ end: Date) -> DateInterval {
        if range > 0 { return DateInterval(start: Date.now.addingTimeInterval(-Double(range) * 86400), end: .now) }
        let calendar = Calendar.current
        let from = calendar.startOfDay(for: start)
        let through = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: end)) ?? .now
        return DateInterval(start: from, end: max(from, min(through, .now)))
    }
}

struct Overview: View {
    let profile: MinerProfile
    let feeds: [Chain: Feed]
    @State private var range = 7
    @State private var start = Date.now.addingTimeInterval(-7 * 86400)
    @State private var end = Date.now

    var body: some View {
        let wallet = WalletOverview(feeds: feeds)
        let payouts = wallet.payouts
        let period = PeriodPicker.interval(range, start, end)
        let sum = wallet.total()
        let revenue = wallet.total(in: period)
        let daily = revenue.flatMap { period.duration > 0 ? $0 / Decimal(period.duration / 86400) : nil }
        List {
            Section("Wallet") {
                Text(ProfileValidation.abbreviated(profile.wallet))
                    .font(.system(.body, design: .monospaced))
                    .accessibilityIdentifier("activeWallet")
            }
            Section("Observed payouts") {
                if wallet.coverage() == .partial {
                    Label("Partial or cached totals", systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.orange)
                        .accessibilityIdentifier("partialTotals")
                }
                Metric("Total observed", value: xmr(sum))
                PeriodPicker(range: $range, start: $start, end: $end)
                Metric("Period revenue", value: xmr(revenue))
                Metric("Average daily revenue", value: xmr(daily))
                if let last = payouts.map(\.date).max() {
                    LabeledContent("Last payout") { Text(last, style: .relative) }
                }
                Text("Public outputs observed by Observer. History starts at the first synchronized range.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            Section("Miner") {
                Metric("Configured hashrate", value: profile.hashrate.map { "\($0.formatted()) H/s" })
                if let share = feeds.values.flatMap({ $0.shares.values }).max(by: { $0.timestamp < $1.timestamp }) {
                    LabeledContent("Last share") { Text(Date(timeIntervalSince1970: Double(share.timestamp)), style: .relative) }
                }
            }
            ForEach(Chain.observed) { chain in
                Section(chain.label) {
                    if let feed = feeds[chain] {
                        health(feed)
                        if feed.indexed == false {
                            Text("Address has no miner record on this sidechain.").foregroundStyle(.secondary)
                        }
                        Metric("Active shares", value: feed.indexed.map { _ in feed.active.count.formatted() })
                        Metric("Effective PPLNS weight", value: feed.effectiveActiveWeight?.formatted())
                        Metric("Reward Share", value: feed.rewardShare?.formatted(.percent.precision(.fractionLength(3))))
                        Metric("Estimated next-block reward", value: xmr(feed.estimatedReward))
                        if let pool = feed.pool {
                            let stats = Statistics.compute(feed, period: PeriodPicker.interval(1,start,end),
                                inputs: .init(configuredHashrate: profile.hashrate, donationPercent: profile.donation, nextSeconds: 3600))
                            Metric("Estimated hashrate", value: stats.map { "\($0.hashrate.formatted(.number.precision(.fractionLength(0)))) H/s" })
                            Metric("Estimated pool hashrate", value: "\(pool.sidechain.estimatedHashrate.formatted(.number.precision(.fractionLength(0)))) H/s")
                            Metric("Pool share difficulty", value: pool.sidechain.difficulty.formatted())
                            Metric("Monero network difficulty", value: pool.mainchain.difficulty.formatted())
                            Metric("Current pool effort", value: pool.sidechain.effort?.current.map { ($0 / 100).formatted(.percent.precision(.fractionLength(1))) })
                            TimelineChart(feed: feed)
                            NavigationLink("Pool block history") {
                                List(feed.blocks) { block in
                                    VStack(alignment: .leading) {
                                        Text("Monero height \(block.mainBlock.height)")
                                        if let at = block.mainBlock.timestamp { Text(Date(timeIntervalSince1970: Double(at)), format: .dateTime) }
                                    }
                                }
                                .navigationTitle("Pool block history")
                            }
                        }
                    } else { Text("Awaiting synchronization").foregroundStyle(.secondary) }
                }
            }
        }
    }

    @ViewBuilder private func health(_ feed: Feed) -> some View {
        if feed.health.failed {
            Label("Observer unavailable", systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
        } else if feed.health.stale() {
            Label("Cached data is stale", systemImage: "clock.badge.exclamationmark").foregroundStyle(.orange)
        } else {
            Label("Observer synchronized", systemImage: "checkmark.circle")
        }
        if let last = feed.health.lastSuccess { LabeledContent("Last successful update") { Text(last, format: .dateTime) } }
    }
}

struct Metric: View {
    let label: LocalizedStringKey
    let value: String?
    init(_ label: LocalizedStringKey, value: String?) { self.label = label; self.value = value }
    var body: some View {
        LabeledContent {
            if let value { Text(value).monospacedDigit().multilineTextAlignment(.trailing) }
            else { Text("Unavailable").foregroundStyle(.secondary) }
        } label: { Text(label) }
    }
}

extension Payout {
    var date: Date { Date(timeIntervalSince1970: Double(timestamp)) }
}

func xmr(_ value: Decimal?) -> String? {
    value.map { Money.xmr($0).formatted(.number.precision(.fractionLength(0...12))) + " XMR" }
}

struct TimelineChart: View {
    struct Point: Identifiable {
        let share: Share
        let state: String
        var id: String { share.id }
    }

    let feed: Feed
    @State private var selectedHeight: Int64?
    var body: some View {
        if let pool = feed.pool {
            let boundary = pool.sidechain.height - pool.sidechain.window.blocks
            let beginning = max(0, boundary - pool.sidechain.window.blocks)
            let all = feed.shares.values.filter { $0.sideHeight >= beginning && $0.sideHeight <= pool.sidechain.height }
            let points = all.map { share in
                Point(share: share, state: status(share, active: feed.active.contains(share.id), boundary: boundary))
            }
            if !points.isEmpty {
                Chart {
                    RuleMark(x: .value("PPLNS boundary", boundary)).lineStyle(StrokeStyle(dash: [5, 4]))
                    ForEach(points) { point in
                        PointMark(x: .value("Sidechain height", point.share.sideHeight), y: .value("Share status", point.state))
                            .foregroundStyle(by: .value("Share status", point.state))
                            .symbol(by: .value("Share status", point.state))
                    }
                }
                .chartXScale(domain: beginning...pool.sidechain.height)
                .chartXSelection(value: $selectedHeight)
                .frame(minHeight: 170)
                .accessibilityLabel("PPLNS share positions")
                if let selectedHeight, let point = points.min(by: {
                    abs($0.share.sideHeight - selectedHeight) < abs($1.share.sideHeight - selectedHeight)
                }) {
                    Text("\(point.state) · \(point.share.sideHeight)")
                        .font(.footnote)
                    Text(point.share.id).font(.caption2).textSelection(.enabled)
                }
            }
        }
    }

    private func status(_ share: Share, active: Bool, boundary: Int64) -> String {
        if share.kind == .orphan { return EventKind.orphan.title }
        if active && share.kind == .uncle { return String(localized: "Active uncle") }
        if active { return String(localized: "Active normal share") }
        if share.sideHeight <= boundary && share.inclusion == 1 { return String(localized: "Expired share") }
        if share.kind == .uncle { return EventKind.uncle.title }
        return String(localized: "Outside active window")
    }
}
