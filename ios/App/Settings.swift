import SwiftData
import SwiftUI
import UserNotifications

struct SettingsView: View {
    let profile: MinerProfile
    @State private var changingAddress = false
    @State private var editing = false

    var body: some View {
        List {
            Section("Wallet") {
                Text(profile.wallet)
                    .font(.system(.footnote, design: .monospaced))
                    .textSelection(.enabled)
                Button("Change wallet address") { changingAddress = true }
                    .accessibilityIdentifier("changeWallet")
                Button("Wallet preferences") { editing = true }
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
        .sheet(isPresented: $changingAddress) {
            NavigationStack { WalletSetup(currentWallet: profile.wallet) }
        }
        .sheet(isPresented: $editing) {
            NavigationStack { ProfileEditor(profile: profile) }
        }
    }
}

struct WalletSetup: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @AppStorage(WalletSelection.key) private var selected = ""
    @Query(sort: \MinerProfile.created) private var profiles: [MinerProfile]
    let currentWallet: String?
    @State private var input = ""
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
        .navigationTitle(currentWallet == nil ? Text("Monitor a wallet") : Text("Change wallet address"))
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
            let previous = WalletSelection.current(in: profiles, preferred: selected)
            let next: MinerProfile
            if let cached = profiles.first(where: { $0.wallet == wallet }) {
                next = cached
            } else {
                next = MinerProfile(name: ProfileValidation.abbreviated(wallet), wallet: wallet, chain: .auto)
                context.insert(next)
            }
            let pending: [String]
            if let id = previous?.id {
                let old = try context.fetch(FetchDescriptor<StoredEvent>(predicate: #Predicate { $0.profile == id }))
                pending = old.map(\.id)
                for event in old where event.notificationState == "queued" { event.notificationState = "suppressed" }
            } else {
                pending = []
            }
            try context.save()
            UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: pending)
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

struct ProfileEditor: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    let profile: MinerProfile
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
        .navigationTitle("Wallet preferences")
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
        guard !initialized else { return }
        initialized = true
        hashrate = profile.hashrate.map { $0.formatted(.number.grouping(.never)) } ?? ""
        donation = profile.donation.map { $0.formatted(.number.grouping(.never)) } ?? ""
        wattage = profile.watts.map { $0.formatted(.number.grouping(.never)) } ?? ""
        cost = profile.costText ?? ""
        conversion = profile.xmrPriceText ?? ""
        registration = profile.registration ?? ""
        rules = profile.rules
    }

    private func save() {
        profile.hashrate = double(hashrate)
        profile.donation = double(donation)
        profile.watts = double(wattage)
        profile.costText = decimal(cost)?.description
        profile.xmrPriceText = decimal(conversion)?.description
        profile.registration = trim(registration).isEmpty ? nil : trim(registration)
        profile.rules = rules
        do {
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
