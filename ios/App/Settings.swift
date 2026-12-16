import SwiftData
import SwiftUI
import UIKit
import UserNotifications

struct SettingsView: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \MinerProfile.created) private var profiles: [MinerProfile]
    @State private var editor = false
    @State private var editing: MinerProfile?
    @State private var removing: MinerProfile?
    @State private var storageFailed = false

    var body: some View {
        List {
            Section("Miner profiles") {
                ForEach(profiles) { miner in
                    Button {
                        editing = miner
                        editor = true
                    } label: {
                        VStack(alignment: .leading) {
                            Text(miner.name)
                            Text(miner.chain.label).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .swipeActions {
                        Button("Remove", role: .destructive) { removing = miner }
                    }
                }
                Button("Add miner", systemImage: "plus") {
                    editing = nil
                    editor = true
                }
            }
            Section("Notifications") {
                Button("Request notification permission") {
                    Task {
                        _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])
                    }
                }
                Text("iOS schedules standalone refresh opportunistically. Refresh intervals and real-time notification delivery vary.")
                    .font(.footnote)
            }
        }
        .sheet(isPresented: $editor) {
            NavigationStack { ProfileEditor(profile: editing) }
        }
        .alert("Remove miner and cached history?", isPresented: Binding(
            get: { removing != nil }, set: { if !$0 { removing = nil } }
        ), presenting: removing) { miner in
            Button("Remove", role: .destructive) { remove(miner) }
            Button("Cancel", role: .cancel) {}
        }
        .alert("Could not save monitoring data", isPresented: $storageFailed) { Button("OK", role: .cancel) {} }
    }

    private func remove(_ miner: MinerProfile) {
        do {
            let id = miner.id
            for item in try context.fetch(FetchDescriptor<StoredFeed>(predicate: #Predicate { $0.profile == id })) {
                context.delete(item)
            }
            let events = try context.fetch(FetchDescriptor<StoredEvent>(predicate: #Predicate { $0.profile == id }))
            UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: events.map(\.id))
            for item in events { context.delete(item) }
            context.delete(miner)
            try context.save()
            try Monitoring.shared.updateWidget(context)
        } catch { context.rollback(); storageFailed = true }
    }
}

struct ProfileEditor: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @Query private var profiles: [MinerProfile]
    let profile: MinerProfile?
    @State private var name = ""
    @State private var wallet = ""
    @State private var chain: Chain = .auto
    @State private var endpoint = ""
    @State private var hashrate = ""
    @State private var donation = ""
    @State private var wattage = ""
    @State private var cost = ""
    @State private var conversion = ""
    @State private var registration = ""
    @State private var rules = Rules()
    @State private var failed = false
    @State private var initialized = false

    var body: some View {
        Form {
            Section("Miner identity") {
                TextField("Display name", text: $name)
                TextField("Public Monero address", text: $wallet)
                    .font(.system(.body, design: .monospaced))
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                Picker("Sidechain", selection: $chain) {
                    ForEach(Chain.allCases) { Text($0.label).tag($0) }
                }
                TextField("Custom HTTPS Observer URL", text: $endpoint)
                    .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                if !wallet.isEmpty && !ProfileValidation.wallet(trim(wallet)) {
                    Text("Enter a 95-character public mainnet address.").foregroundStyle(.orange)
                }
            }
            Section("Optional estimates") {
                numberField("Average hashrate (H/s)", $hashrate)
                numberField("XMRig donation (%)", $donation)
                numberField("Power consumption (W)", $wattage)
                numberField("Electricity price per kWh", $cost)
                numberField("Price per XMR in the same currency", $conversion)
                TextField("Public raffle registration note", text: $registration)
            }
            Section("Notification categories") {
                ForEach(EventKind.allCases) { kind in
                    Toggle(kind.title, isOn: Binding(
                        get: { rules.enabled.contains(kind) },
                        set: { if $0 { rules.enabled.insert(kind) } else { rules.enabled.remove(kind) } }
                    ))
                    .disabled(kind.isRaffle)
                }
                Text("Raffle alerts require verified wallet-specific provider records.").font(.footnote)
            }
            Section("Notification thresholds") {
                Stepper("Share gap · \(rules.shareHours) h", value: $rules.shareHours, in: 1...720)
                Stepper("Payout gap · \(rules.payoutHours) h", value: $rules.payoutHours, in: 1...2160)
                Stepper("Orphan rate · \(Int(rules.orphanPercent))%", value: $rules.orphanPercent, in: 1...100)
                Toggle("Quiet hours", isOn: $rules.quiet)
                if rules.quiet {
                    Stepper("Start hour · \(rules.quietStart)", value: $rules.quietStart, in: 0...23)
                    Stepper("End hour · \(rules.quietEnd)", value: $rules.quietEnd, in: 0...23)
                }
            }
        }
        .navigationTitle(profile == nil ? Text("Add miner") : Text("Edit miner"))
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) { Button("Save") { save() }.disabled(!valid) }
        }
        .onAppear { initialize() }
        .alert("Could not save monitoring data", isPresented: $failed) { Button("OK", role: .cancel) {} }
    }

    private func numberField(_ title: LocalizedStringKey, _ field: Binding<String>) -> some View {
        TextField(title, text: field).keyboardType(.decimalPad)
    }

    private var valid: Bool {
        !trim(name).isEmpty && ProfileValidation.wallet(trim(wallet)) &&
        (trim(endpoint).isEmpty || (chain != .auto && ProfileValidation.endpoint(trim(endpoint)) != nil)) &&
        [hashrate, donation, wattage, cost, conversion].allSatisfy { trim($0).isEmpty || decimal($0) != nil } &&
        (decimal(donation) ?? 0) <= 100
    }

    private func trim(_ s: String) -> String { s.trimmingCharacters(in: .whitespacesAndNewlines) }

    private func decimal(_ s: String) -> Decimal? {
        let sep = Locale.current.decimalSeparator ?? "."
        let value = trim(s).replacingOccurrences(of: sep, with: ".")
        guard value.range(of: #"^[0-9]{1,15}(\.[0-9]{1,12})?$"#, options: .regularExpression) != nil else { return nil }
        return Decimal(string: value, locale: Locale(identifier: "en_US_POSIX"))
    }

    private func double(_ s: String) -> Double? { decimal(s).map { NSDecimalNumber(decimal: $0).doubleValue } }

    private func initialize() {
        guard !initialized, let profile else { return }
        initialized = true
        name = profile.name
        wallet = profile.wallet
        chain = profile.chain
        endpoint = profile.endpoint ?? ""
        hashrate = profile.hashrate.map { $0.formatted(.number.grouping(.never)) } ?? ""
        donation = profile.donation.map { $0.formatted(.number.grouping(.never)) } ?? ""
        wattage = profile.watts.map { $0.formatted(.number.grouping(.never)) } ?? ""
        cost = profile.costText ?? ""
        conversion = profile.xmrPriceText ?? ""
        registration = profile.registration ?? ""
        rules = profile.rules
    }

    private func save() {
        let miner = profile ?? MinerProfile(name: trim(name), wallet: trim(wallet), chain: chain)
        let oldFingerprint = miner.streamFingerprint
        miner.name = trim(name)
        miner.wallet = trim(wallet)
        miner.chain = chain
        miner.hashrate = double(hashrate)
        miner.donation = double(donation)
        miner.watts = double(wattage)
        miner.costText = decimal(cost)?.description
        miner.xmrPriceText = decimal(conversion)?.description
        miner.registration = trim(registration).isEmpty ? nil : trim(registration)
        miner.endpoint = trim(endpoint).isEmpty ? nil : trim(endpoint)
        miner.rules = rules
        if profile == nil { context.insert(miner) }
        do {
            if oldFingerprint != miner.streamFingerprint {
                let id = miner.id
                for item in try context.fetch(FetchDescriptor<StoredFeed>(predicate: #Predicate { $0.profile == id })) { context.delete(item) }
                let events = try context.fetch(FetchDescriptor<StoredEvent>(predicate: #Predicate { $0.profile == id }))
                UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: events.map(\.id))
                for item in events { context.delete(item) }
            }
            try context.save()
            dismiss()
        } catch { context.rollback(); failed = true }
    }
}

struct RaffleView: View {
    let profile: MinerProfile?
    @State private var cached = StoredRaffle()
    @State private var running = false

    var body: some View {
        List {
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
            Section("History") {
                if let body = cached.history?.body { Text(body).font(.system(.footnote, design: .monospaced)).textSelection(.enabled) }
                else { Text("No verified history records") }
                health(cached.historyHealth)
            }
            Section("Log") {
                if let body = cached.log?.body { Text(body).font(.system(.footnote, design: .monospaced)).textSelection(.enabled) }
                else { Text("No verified log records") }
                health(cached.logHealth)
            }
        }
        .task(id: profile?.wallet) { await refresh() }
        .refreshable { await refresh() }
    }

    @ViewBuilder private func health(_ status: ProviderHealth) -> some View {
        if status.failed { Text("Provider unavailable").foregroundStyle(.orange) }
        if let last = status.lastSuccess {
            LabeledContent("Last successful update") { Text(last, format: .dateTime) }
        }
    }

    private func refresh() async {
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
