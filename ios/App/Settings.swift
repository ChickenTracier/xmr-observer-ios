import SwiftData
import SwiftUI
import UserNotifications

struct SettingsView: View {
    let profile: MinerProfile
    let refreshing: Bool
    let refresh: @MainActor @Sendable () async -> Void
    @Environment(\.modelContext) private var context
    @AppStorage(WalletSelection.key) private var selected = ""
    @Query(sort: \MinerProfile.created) private var profiles: [MinerProfile]
    @Query private var cache: [StoredFeed]
    @State private var changingAddress = false
    @State private var editing: MinerProfile?
    @State private var archiving: MinerProfile?
    @State private var failed = false

    var body: some View {
        List {
            Section("Wallets") {
                ForEach(profiles.filter { $0.rules.archived != true }) { item in
                    let feeds = feeds(for: item)
                    Button {
                        choose(item)
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: item.id == profile.id ? "checkmark.circle.fill" : "wallet.bifold")
                                .foregroundStyle(item.id == profile.id ? Color.accentColor : Color.secondary)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(item.displayName(feeds)).foregroundStyle(.primary)
                                Text(ProfileValidation.abbreviated(item.wallet))
                                    .font(.caption.monospaced()).foregroundStyle(.secondary)
                            }
                            Spacer()
                            if item.rules.background == false {
                                Image(systemName: "pause.circle").foregroundStyle(.secondary)
                                    .accessibilityLabel("Background watch paused")
                            }
                        }
                    }
                    .accessibilityIdentifier("watch-\(ProfileValidation.abbreviated(item.wallet))")
                    .contextMenu {
                        Button("Wallet preferences", systemImage: "slider.horizontal.3") { editing = item }
                    }
                    .swipeActions(allowsFullSwipe: false) {
                        Button("Remove wallet", systemImage: "archivebox", role: .destructive) { archiving = item }
                        Button("Edit", systemImage: "slider.horizontal.3") { editing = item }.tint(.accentColor)
                    }
                }
                Button("Add or switch wallet", systemImage: "plus.circle") { changingAddress = true }
                    .accessibilityIdentifier("changeWallet")
            }
            Section("Selected wallet") {
                Text(profile.wallet)
                    .font(.system(.footnote, design: .monospaced)).textSelection(.enabled)
                Button("Wallet preferences", systemImage: "slider.horizontal.3") { editing = profile }
                    .accessibilityIdentifier("walletPreferences")
            }
            Section("Data refresh") {
                Button {
                    Task { await refresh() }
                } label: {
                    HStack {
                        Label("Refresh Observer", systemImage: "arrow.clockwise")
                        if refreshing {
                            Spacer()
                            ProgressView()
                        }
                    }
                }
                .disabled(refreshing)
                .accessibilityIdentifier("refreshObserver")
            }
            Section("Notifications") {
                Button("Request notification permission", systemImage: "bell") {
                    Task {
                        _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])
                    }
                }
                Button("Send local test alert", systemImage: "bell.badge") { Task { await testAlert() } }
                Text("iOS schedules standalone refresh opportunistically. Refresh intervals and real-time notification delivery vary.")
                    .font(.footnote)
            }
        }
        .sheet(isPresented: $changingAddress) {
            NavigationStack { WalletSetup(currentWallet: profile.wallet) }
        }
        .sheet(item: $editing) { item in
            WalletPreferences(profile: item, feeds: feeds(for: item))
        }
        .confirmationDialog("Remove this wallet from watches?", isPresented: Binding(
            get: { archiving != nil }, set: { if !$0 { archiving = nil } }
        ), presenting: archiving) { item in
            Button("Remove wallet", role: .destructive) { archive(item) }
        } message: { _ in
            Text("Its history will be available if you add the address again.")
        }
        .alert("Could not save monitoring data", isPresented: $failed) { Button("OK", role: .cancel) {} }
    }

    private func feeds(for item: MinerProfile) -> [Chain: Feed] {
        cache.reduce(into: [:]) { result, row in
            if row.profile == item.id && row.fingerprint == item.streamFingerprint, let chain = row.chain {
                result[chain] = row.read()
            }
        }
    }

    private func choose(_ item: MinerProfile) {
        selected = item.id.uuidString
        NavigationState.shared.route = nil
        NavigationState.shared.tab = .overview
    }

    private func archive(_ item: MinerProfile) {
        do {
            let id = item.id
            let events = try context.fetch(FetchDescriptor<StoredEvent>(predicate: #Predicate { $0.profile == id }))
            var rules = item.rules
            rules.archived = true
            item.rules = rules
            for event in events where event.notificationState == "queued" { event.notificationState = "suppressed" }
            try context.save()
            UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: events.map(\.id))
            if id == profile.id { selected = "" }
            try Monitoring.shared.updateWidget(context)
        } catch {
            context.rollback()
            failed = true
        }
    }

    private func testAlert() async {
        let center = UNUserNotificationCenter.current()
        do {
            guard try await center.requestAuthorization(options: [.alert, .sound]) else { return }
            let content = UNMutableNotificationContent()
            content.title = String(localized: "XMR Observer test")
            content.body = String(localized: "Local notifications are available on this device.")
            if profile.rules.sound != false { content.sound = .default }
            try await center.add(UNNotificationRequest(identifier: "xmr-local-test", content: content, trigger: nil))
        } catch { failed = true }
    }
}

struct WalletSetup: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @AppStorage(WalletSelection.key) private var selected = ""
    @Query(sort: \MinerProfile.created) private var profiles: [MinerProfile]
    let currentWallet: String?
    @State private var input = ""
    @State private var nickname = ""
    @State private var failed = false

    private var wallet: String { input.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var valid: Bool { wallet != currentWallet && ProfileValidation.wallet(wallet) }

    var body: some View {
        Form {
            Section {
                TextField("Public Monero address", text: $input)
                    .font(.system(.body, design: .monospaced))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.go)
                    .onSubmit { if valid { save() } }
                    .accessibilityIdentifier("walletAddress")
                TextField("Wallet nickname (optional)", text: $nickname)
                if !wallet.isEmpty && !ProfileValidation.wallet(wallet) {
                    Text("Enter a 95-character public mainnet address.").foregroundStyle(.orange)
                }
            } footer: {
                Text("The app uses your public address to check Main, Mini, and Nano automatically.")
            }
            Section {
                Button("Monitor wallet", systemImage: "arrow.right.circle.fill", action: save)
                    .disabled(!valid)
                    .accessibilityIdentifier("monitorWallet")
            }
        }
        .navigationTitle(currentWallet == nil ? Text("Monitor a wallet") : Text("Add or switch wallet"))
        .toolbar {
            if currentWallet != nil {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
        }
        .alert("Could not save monitoring data", isPresented: $failed) { Button("OK", role: .cancel) {} }
    }

    private func save() {
        guard valid else { return }
        do {
            let localName = String(nickname.trimmingCharacters(in: .whitespacesAndNewlines).prefix(64))
            let next: MinerProfile
            if let cached = profiles.first(where: { $0.wallet == wallet }) {
                next = cached
                if !localName.isEmpty { next.name = localName }
                if next.rules.archived == true {
                    var rules = next.rules
                    rules.archived = false
                    next.rules = rules
                }
            } else {
                next = MinerProfile(name: localName.isEmpty ? ProfileValidation.abbreviated(wallet) : localName,
                                    wallet: wallet, chain: .auto)
                context.insert(next)
            }
            try context.save()
            selected = next.id.uuidString
            NavigationState.shared.route = nil
            NavigationState.shared.tab = .overview
            if currentWallet != nil { dismiss() }
        } catch {
            context.rollback()
            failed = true
        }
    }
}

struct RaffleView: View {
    let profile: MinerProfile?
    @State private var cached = StoredRaffle()
    @State private var running = false

    var body: some View {
        List {
            Section {
                NavigationLink {
                    MiningRules(kind: .raffle)
                } label: {
                    Label("Raffle rules", systemImage: "book")
                }
            }
            Section("Public round") {
                Metric("Round type", value: cached.stats?.roundType)
                Metric("Selected winner as published", value: cached.stats?.winner)
                Metric("Round participants", value: cached.stats?.playersRound?.formatted())
                Metric("Total participants", value: cached.stats?.players?.formatted())
                Metric("Bonus hashrate (provider value)", value: cached.stats?.bonusHr?.formatted())
                Metric("Donation hashrate (provider value)", value: cached.stats?.donateHr?.formatted())
                Metric("Donation workers", value: cached.stats?.donateWorkers?.formatted())
                Metric("Selected share effort", value: cached.stats?.shareEffort)
                Metric("Round payout as published", value: cached.stats?.blockReward)
                health(cached.publicHealth)
            }
            Section("Miner registration") {
                if let note = profile?.registration { Metric("Local registration note", value: note) }
                if cached.history?.registered == false || cached.log?.registered == false {
                    Text("Server reports that the address is unregistered.")
                } else { Text("Server registration status unavailable.") }
                Text("Verified server eligibility is unavailable.")
            }
            records("History", cached.history, icon: "trophy", status: cached.historyHealth)
            records("Log", cached.log, icon: "list.bullet.rectangle", status: cached.logHealth)
        }
        .task(id: profile?.wallet) { await refresh() }
        .refreshable { await refresh() }
    }

    private func records(_ title: LocalizedStringKey, _ history: RaffleHistory?,
                         icon: String, status: ProviderHealth) -> some View {
        Section {
            if let records = history?.records, !records.items.isEmpty {
                ForEach(Array(records.items.prefix(8).enumerated()), id: \.offset) { _, item in
                    RaffleRecordCard(record: item)
                }
                if records.items.count > 8 {
                    NavigationLink("View all records") {
                        List {
                            ForEach(Array(records.items.enumerated()), id: \.offset) { _, item in
                                RaffleRecordCard(record: item)
                            }
                            if records.truncated { Text("Showing the first 300 records.").foregroundStyle(.secondary) }
                        }
                        .navigationTitle(title)
                    }
                }
            } else if history?.registered == false {
                Text("This address is not registered.").foregroundStyle(.secondary)
            } else if status.lastSuccess != nil {
                Text("No records reported.").foregroundStyle(.secondary)
            } else {
                Text("Awaiting synchronization").foregroundStyle(.secondary)
            }
            health(status)
        } header: {
            Label(title, systemImage: icon)
        }
    }

    @ViewBuilder private func health(_ status: ProviderHealth) -> some View {
        if status.failed { Text("Provider unavailable").foregroundStyle(.orange) }
        if let last = status.lastSuccess {
            LabeledContent("Last successful update") { Text(last, format: .dateTime) }
        }
    }

    private func refresh() async {
        #if DEBUG
        if UITestScenario.id != nil { return }
        #endif
        guard !running else { return }
        running = true
        defer { running = false }
        let wallet = profile?.wallet
        let key = "raffle-v1:" + (wallet ?? "public")
        cached = UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode(StoredRaffle.self, from: $0) } ?? StoredRaffle()
        let now = Date.now
        cached.publicHealth.lastAttempt = now
        do {
            cached.stats = try await ObserverClient.shared.raffleStats()
            cached.publicHealth = ProviderHealth(lastSuccess: now, lastAttempt: now, failed: false)
        } catch { cached.publicHealth.failed = true }
        if let wallet, !Task.isCancelled {
            cached.historyHealth.lastAttempt = now
            do {
                cached.history = try await ObserverClient.shared.raffleHistory(wallet, log: false)
                cached.historyHealth = ProviderHealth(lastSuccess: now, lastAttempt: now, failed: false)
            } catch { cached.historyHealth.failed = true }
            cached.logHealth.lastAttempt = now
            do {
                cached.log = try await ObserverClient.shared.raffleHistory(wallet, log: true)
                cached.logHealth = ProviderHealth(lastSuccess: now, lastAttempt: now, failed: false)
            } catch { cached.logHealth.failed = true }
        }
        if !Task.isCancelled { UserDefaults.standard.set(try? JSONEncoder().encode(cached), forKey: key) }
    }
}

private struct RaffleRecordCard: View {
    let record: RaffleRecord

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            if let group = record.group {
                Text(group).font(.subheadline.weight(.semibold))
            }
            ForEach(Array(record.fields.enumerated()), id: \.offset) { _, field in
                if field.label.isEmpty {
                    Text(field.value).font(.subheadline).textSelection(.enabled)
                } else {
                    LabeledContent {
                        Text(field.value).monospacedDigit().multilineTextAlignment(.trailing).textSelection(.enabled)
                    } label: {
                        Text(field.label.capitalized).foregroundStyle(.secondary)
                    }
                    .font(.footnote)
                }
            }
        }
        .padding(.vertical, 5)
    }
}
