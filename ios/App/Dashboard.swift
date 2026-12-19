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
        .onChange(of: navigation.route?.profile, initial: true) { _, id in
            if let id, profiles.contains(where: { $0.id.uuidString == id && $0.rules.archived != true }) {
                selected = id
            }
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
            Tab("Dashboard", systemImage: "rectangle.grid.2x2", value: .overview) {
                NavigationStack {
                    Dashboard(profile: profile, feeds: feeds)
                        .refreshable { await refresh(force: true) }
                        .navigationTitle("Dashboard")
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbar { toolbar }
                }
            }
            Tab("Activity", systemImage: "list.bullet.rectangle", value: .activity) {
                ActivityView(profile: profile, feeds: feeds, route: navigation.route?.profile == profile.id.uuidString ? navigation.route : nil)
                    .refreshable { await refresh(force: true) }
                    .toolbar { toolbar }
            }
            Tab("Analytics", systemImage: "chart.xyaxis.line", value: .analytics) {
                NavigationStack {
                    AnalyticsView(profile: profile, feeds: feeds)
                        .refreshable { await refresh(force: true) }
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
                        .refreshable { await refresh(force: true) }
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

struct SidechainDetail: View {
    let chain: Chain
    let feed: Feed
    let profile: MinerProfile

    var body: some View {
        List {
            Section("Sidechain status") {
                let status = ChainStatus(feed)
                Label(status.title, systemImage: status.icon).foregroundStyle(status.tint)
                if let last = feed.health.lastSuccess {
                    LabeledContent("Last successful update") { Text(last, format: .dateTime) }
                }
                if feed.indexed == false {
                    Text("Address has no miner record on this sidechain.").foregroundStyle(.secondary)
                }
            }
            Section("PPLNS position") {
                Metric("Active shares", value: feed.indexed.map { _ in feed.active.count.formatted() })
                Metric("Effective PPLNS weight", value: feed.effectiveActiveWeight?.formatted())
                Metric("Reward Share", value: feed.rewardShare?.formatted(.percent.precision(.fractionLength(3))))
                Metric("Estimated next-block reward", value: xmr(feed.estimatedReward))
                TimelineChart(feed: feed)
            }
            if let pool = feed.pool {
                Section("Pool and network") {
                    let stats = Statistics.compute(feed,
                        period: DateInterval(start: .now.addingTimeInterval(-86400), end: .now),
                        inputs: .init(configuredHashrate: profile.hashrate, donationPercent: profile.donation, nextSeconds: 3600))
                    Metric("Estimated hashrate", value: stats.map { "\($0.hashrate.formatted(.number.precision(.fractionLength(0)))) H/s" })
                    Metric("Configured hashrate", value: profile.hashrate.map { "\($0.formatted()) H/s" })
                    Metric("Estimated pool hashrate", value: "\(pool.sidechain.estimatedHashrate.formatted(.number.precision(.fractionLength(0)))) H/s")
                    Metric("Pool share difficulty", value: pool.sidechain.difficulty.formatted())
                    Metric("Monero network difficulty", value: pool.mainchain.difficulty.formatted())
                    Metric("Current pool effort", value: pool.sidechain.effort?.current.map { ($0 / 100).formatted(.percent.precision(.fractionLength(1))) })
                }
                Section("Pool block history") {
                    ForEach(feed.blocks) { block in
                        VStack(alignment: .leading) {
                            Text("Monero height \(block.mainBlock.height)")
                            if let time = block.mainBlock.timestamp {
                                Text(Date(timeIntervalSince1970: Double(time)), format: .dateTime)
                                    .font(.footnote).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle(chain.label)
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
