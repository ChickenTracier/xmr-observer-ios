import SwiftData
import SwiftUI
import UniformTypeIdentifiers

struct ActivityView: View {
    private struct ShareRow: Identifiable {
        let chain: Chain
        let share: Share
        var id: String { "\(chain):\(share.id)" }
    }
    private struct PaymentRow: Identifiable {
        let chain: Chain
        let payout: Payout
        var id: String { "\(chain):\(payout.id)" }
    }

    let profile: MinerProfile?
    let feeds: [Chain: Feed]
    let route: Route?
    @Environment(\.horizontalSizeClass) private var horizontalSize
    @Query(sort: \StoredEvent.date, order: .reverse) private var events: [StoredEvent]
    @State private var chain: Chain = .auto
    @State private var kind = ""
    @State private var range = 90
    @State private var start = Date.now.addingTimeInterval(-7 * 86400)
    @State private var end = Date.now
    @State private var screen = ChartScreen.details
    @State private var chartLayout = ChartLayout.combined
    @State private var chartKinds: Set<EventKind> = [.payout, .share, .uncle, .orphan]
    @State private var exporter = false
    @State private var exportType: UTType = .json
    @State private var exportFailed = false

    private var period: DateInterval { PeriodPicker.interval(range, start, end) }
    private var payments: [PaymentRow] {
        var unique: [String: PaymentRow] = [:]
        for sidechain in feeds.keys.sorted(by: { $0.rawValue < $1.rawValue }) where chain == .auto || sidechain == chain {
            guard let feed = feeds[sidechain] else { continue }
            for payout in feed.payouts.values where period.contains(payout.date) {
                if unique[payout.id] == nil || feed.reorged.contains(payout.id) == false {
                    unique[payout.id] = PaymentRow(chain: sidechain, payout: payout)
                }
            }
        }
        return unique.values.sorted { $0.payout.timestamp > $1.payout.timestamp }
    }
    private var shares: [ShareRow] {
        feeds.flatMap { sidechain, feed -> [ShareRow] in
            guard chain == .auto || sidechain == chain else { return [] }
            return feed.shares.values.filter { period.contains(Date(timeIntervalSince1970: Double($0.timestamp))) }
                .map { ShareRow(chain: sidechain, share: $0) }
        }.sorted { $0.share.timestamp > $1.share.timestamp }
    }
    private var filteredEvents: [StoredEvent] {
        events.filter {
            $0.profile == profile?.id && (chain == .auto || $0.chain == chain) &&
            (kind.isEmpty || $0.kindCode == kind) && period.contains($0.date)
        }
    }

    var body: some View {
        if horizontalSize == .regular {
            NavigationSplitView {
                List { filters }
                    .navigationTitle("Filter")
            } detail: {
                NavigationStack { activity }
            }
        } else {
            NavigationStack { activity }
        }
    }

    private var filters: some View {
        Section("Filter") {
            Picker("Sidechain", selection: $chain) {
                Text("All sidechains").tag(Chain.auto)
                ForEach(Chain.observed) { Text($0.label).tag($0) }
            }
            Picker("Event type", selection: $kind) {
                Text("All events").tag("")
                ForEach(EventKind.allCases.filter { !$0.isRaffle }) { Text($0.title).tag($0.rawValue) }
            }
            PeriodPicker(range: $range, start: $start, end: $end)
        }
    }


    private var activity: some View {
        List {
            if horizontalSize != .regular { filters }
            Section {
                Picker("Display mode", selection: $screen) {
                    Text("List").tag(ChartScreen.details)
                    Text("Charts").tag(ChartScreen.charts)
                }
                .pickerStyle(.segmented)
                .accessibilityIdentifier("activityDisplayMode")
                if screen == .charts {
                    ChartOptions(keys: kind.isEmpty ? EventKind.allCases.filter { !$0.isRaffle } : [],
                                 title: { Text($0.title) }, selected: $chartKinds, layout: $chartLayout)
                }
            }
            if let route, !route.subject.isEmpty, ![EventKind.daily.rawValue, EventKind.weekly.rawValue, EventKind.monthly.rawValue].contains(route.kind) {
                let payment = payments.first { $0.payout.id == route.subject }
                let share = shares.first { $0.share.id == route.subject }
                Section("Notification detail") {
                    if let payment { paymentLink(payment) }
                    else if let share { shareLink(share) }
                    else if let block = feeds.values.flatMap(\.blocks).first(where: { $0.id == route.subject }) {
                        Metric("Monero height", value: block.mainBlock.height.formatted())
                        Metric("P2Pool height", value: block.sideHeight.formatted())
                        Metric("Observed amount", value: xmr(block.mainBlock.reward.map { Decimal($0) }))
                    } else {
                        Text(EventKind(rawValue: route.kind)?.title ?? "XMR Observer")
                        Text(route.subject).font(.caption).textSelection(.enabled)
                    }
                }
            }
            if screen == .charts {
                charts
            } else {
                records
            }
        }
        .navigationTitle("Activity")
        .toolbar {
            ToolbarItem(placement: .bottomBar) {
                Menu("Export payouts", systemImage: "square.and.arrow.up") {
                    Button("CSV") { exportType = .commaSeparatedText; exporter = true }
                    Button("JSON") { exportType = .json; exporter = true }
                }
                .disabled(payments.isEmpty)
            }
        }
        .fileExporter(isPresented: $exporter, document: ExportFile(data: exportData()),
                      contentType: exportType, defaultFilename: "xmr-observer-payouts") { result in
            if case .failure = result { exportFailed = true }
        }
        .alert("Export failed", isPresented: $exportFailed) { Button("OK", role: .cancel) {} }
    }

    @ViewBuilder
    private var records: some View {
        let filtered = filteredEvents
        if !filtered.isEmpty {
            Section("Monitoring events") {
                ForEach(filtered) { entry in
                    VStack(alignment: .leading) {
                        Text(entry.kind?.title ?? "XMR Observer")
                        Text(entry.date, format: .dateTime).foregroundStyle(.secondary)
                        if !entry.subject.isEmpty { Text(entry.subject).font(.caption).textSelection(.enabled) }
                    }
                }
            }
        }
        if kind.isEmpty || [EventKind.payout,.payoutReorg,.mature].map(\.rawValue).contains(kind) {
            Section("Payout history") {
                ForEach(payments.filter { item in
                    switch EventKind(rawValue: kind) {
                    case .payoutReorg: feeds[item.chain]?.reorged.contains(item.payout.id) == true
                    case .mature: feeds[item.chain]?.mature.contains(item.payout.id) == true
                    default: true
                    }
                }) { paymentLink($0) }
                if payments.isEmpty { Text("No cached payouts for this period").foregroundStyle(.secondary) }
            }
        }
        if kind.isEmpty || [EventKind.share,.uncle,.orphan,.entered,.expired,.canonical].map(\.rawValue).contains(kind) {
            Section("Share history") {
                ForEach(shares.filter { item in
                    switch EventKind(rawValue: kind) {
                    case .share: item.share.kind == .normal
                    case .uncle: item.share.kind == .uncle
                    case .orphan: item.share.kind == .orphan
                    case .entered: feeds[item.chain]?.active.contains(item.share.id) == true
                    case .expired: isExpired(item)
                    default: true
                    }
                }) { shareLink($0) }
                if shares.isEmpty { Text("No cached shares for this period").foregroundStyle(.secondary) }
            }
        }
    }

    @ViewBuilder
    private var charts: some View {
        let visible = EventKind(rawValue: kind).map { [$0] } ?? EventKind.allCases.filter { chartKinds.contains($0) }
        let buckets = ChartBuckets(period)
        let series = chartSeries(visible, buckets: buckets)
        if visible.isEmpty {
            ContentUnavailableView("Choose chart series", systemImage: "slider.horizontal.3")
        } else if series.allSatisfy({ $0.points.isEmpty }) {
            ContentUnavailableView("No cached events match the filters", systemImage: "chart.bar.xaxis")
        } else {
            TrendCharts(title: "Events over time", unit: String(localized: "Events"),
                        buckets: buckets, series: series, style: .stacked, layout: chartLayout)
        }
    }

    private func chartSeries(_ visible: [EventKind], buckets: ChartBuckets) -> [TrendSeries] {
        let historyKinds: Set<EventKind> = [.payout, .share, .uncle, .orphan]
        var counts: [EventKind: [Int: Int]] = [:]
        func count(_ event: EventKind, at date: Date) {
            guard visible.contains(event), let index = buckets.index(at: date) else { return }
            counts[event, default: [:]][index, default: 0] += 1
        }
        if visible.contains(.payout) {
            for payment in payments where feeds[payment.chain]?.reorged.contains(payment.payout.id) != true {
                count(.payout, at: payment.payout.date)
            }
        }
        if visible.contains(where: { $0 == .share || $0 == .uncle || $0 == .orphan }) {
            for row in shares {
                let event: EventKind? = switch row.share.kind {
                case .normal: .share
                case .uncle: .uncle
                case .orphan: .orphan
                case .unknown: nil
                }
                if let event { count(event, at: Date(timeIntervalSince1970: Double(row.share.timestamp))) }
            }
        }
        for event in filteredEvents {
            if let kind = event.kind, !historyKinds.contains(kind) { count(kind, at: event.date) }
        }
        return visible.map { kind in
            let points = (counts[kind] ?? [:]).sorted { $0.key < $1.key }.map { index, amount in
                TrendPoint(bucket: index, value: Double(amount), displayValue: amount.formatted())
            }
            return TrendSeries(title: kind.title, color: kind.chartColor, points: points)
        }
    }

    private func paymentLink(_ item: PaymentRow) -> some View {
        NavigationLink {
            PayoutDetail(payout: item.payout, feed: feeds[item.chain], base: item.chain.endpoint,
                         wallet: profile?.wallet ?? "")
        } label: {
            VStack(alignment: .leading) {
                Text(xmr(Decimal(item.payout.coinbaseReward)) ?? "—").monospacedDigit()
                Text("\(item.chain.label) · \(item.payout.date.formatted(.dateTime))").font(.caption).foregroundStyle(.secondary)
                if feeds[item.chain]?.reorged.contains(item.payout.id) == true {
                    Text("Reorganized").font(.caption).foregroundStyle(.orange)
                }
            }
        }
    }

    private func isExpired(_ item: ShareRow) -> Bool {
        guard item.share.inclusion == 1, let pool = feeds[item.chain]?.pool else { return false }
        return item.share.sideHeight <= pool.sidechain.height - pool.sidechain.window.blocks
    }

    private func shareLink(_ item: ShareRow) -> some View {
        NavigationLink {
            let share = item.share
            let feed = feeds[item.chain]
            let estimatedEffort: Double? = if let rate = profile?.hashrate, rate > 0, share.difficulty > 0,
                                             let previous = feed?.shares.values.filter({ $0.timestamp < share.timestamp }).max(by: { $0.timestamp < $1.timestamp }) {
                Double(share.timestamp - previous.timestamp) * rate * (1 - (profile?.donation ?? 0) / 100) / Double(share.difficulty)
            } else { nil }
            List {
                Metric("Sidechain height", value: share.sideHeight.formatted())
                Metric("Effective height", value: share.effectiveHeight.formatted())
                Metric("Observed status", value: share.kind.label)
                LabeledContent("Timestamp") { Text(Date(timeIntervalSince1970: Double(share.timestamp)), format: .dateTime) }
                Metric("Share difficulty", value: share.difficulty.formatted())
                Metric("Estimated effort", value: estimatedEffort?.formatted(.percent.precision(.fractionLength(1))))
                Metric("Effective weight", value: share.weight(penalty: feed?.pool?.sidechain.unclePenalty)?.formatted())
                Metric("Software version", value: share.version)
                if feed?.active.contains(share.id) == true {
                    Label("In current PPLNS window", systemImage: "checkmark.circle")
                    if let pool = feed?.pool, let reward = pool.mainchain.reward,
                       let weight = share.weight(penalty: pool.sidechain.unclePenalty) {
                        Metric("Estimated share valuation", value: xmr(Money.floor(Decimal(reward) * weight / Decimal(pool.sidechain.window.weight))))
                    }
                } else if isExpired(item) { Text("Expired share") }
                if share.kind == .uncle { Text("Effective height reflects uncle inclusion.").font(.footnote) }
                Section("Share ID") { Text(share.id).textSelection(.enabled) }
            }.navigationTitle("Share detail")
        } label: {
            VStack(alignment: .leading) {
                Text(item.share.kind.label)
                Text("\(item.chain.label) · \(item.share.sideHeight)").font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func exportData() -> Data {
        let rows = payments.map { row in
            ExportPayout(chain: row.chain.rawValue, payout: row.payout,
                         reorganized: feeds[row.chain]?.reorged.contains(row.payout.id) == true)
        }
        if exportType == .json {
            let encoder = JSONEncoder()
            encoder.keyEncodingStrategy = .convertToSnakeCase
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            return (try? encoder.encode(rows)) ?? Data()
        }
        let header = "sidechain,monero_height,p2pool_height,coinbase_id,output_index,global_output_index,atomic_amount,timestamp,reorganized"
        let lines = rows.map { item in
            let p = item.payout
            let tx = "\"" + p.coinbaseId.replacingOccurrences(of: "\"", with: "\"\"") + "\""
            return [item.chain, String(p.mainHeight), String(p.sideHeight), tx,
                    String(p.coinbaseOutputIndex), p.globalOutputIndex.map { String($0) } ?? "",
                    String(p.coinbaseReward), String(p.timestamp), String(item.reorganized)].joined(separator: ",")
        }
        return Data(([header] + lines).joined(separator: "\r\n").utf8)
    }
}

private struct ExportPayout: Encodable {
    let chain: String
    let payout: Payout
    let reorganized: Bool
}

struct ExportFile: FileDocument {
    static let readableContentTypes: [UTType] = [.json, .commaSeparatedText]
    var data: Data
    init(data: Data) { self.data = data }
    init(configuration: ReadConfiguration) throws { data = configuration.file.regularFileContents ?? Data() }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: data) }
}

private struct PayoutDetail: View {
    let payout: Payout
    let feed: Feed?
    let base: URL
    let wallet: String

    var body: some View {
        List {
            Metric("Observed amount", value: xmr(Decimal(payout.coinbaseReward)))
            Metric("Monero height", value: payout.mainHeight.formatted())
            Metric("P2Pool height", value: payout.sideHeight.formatted())
            Metric("Transaction output index", value: payout.coinbaseOutputIndex.formatted())
            Metric("Global output index", value: payout.globalOutputIndex?.formatted())
            LabeledContent("Timestamp") { Text(payout.date, format: .dateTime) }
            if feed?.reorged.contains(payout.id) == true {
                Label("Reorganized", systemImage: "exclamationmark.triangle")
            } else if let pool = feed?.pool, pool.mainchain.height >= payout.mainHeight {
                Metric("Observer tip confirmations", value: (pool.mainchain.height - payout.mainHeight + 1).formatted())
                if let unlock = pool.mainchain.consensus?.minerRewardUnlockTime, unlock > 0 {
                    if pool.mainchain.height - payout.mainHeight >= unlock { Text("Estimated mature") }
                    else { Text("Estimated unlock height \(payout.mainHeight + unlock)") }
                }
            }
            Section("Coinbase transaction ID") { Text(payout.coinbaseId).textSelection(.enabled) }
            Link("Open Observer payout proof", destination: payout.proof(base: base, wallet: wallet))
        }
        .navigationTitle("Payout detail")
    }
}

extension ShareKind {
    var label: String {
        switch self {
        case .normal: EventKind.share.title
        case .uncle: EventKind.uncle.title
        case .orphan: EventKind.orphan.title
        case .unknown: String(localized: "Unavailable")
        }
    }
}
