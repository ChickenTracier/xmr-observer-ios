import SwiftData
import SwiftUI
import UserNotifications

struct WalletPreferences: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @State private var failed = false

    let profile: MinerProfile
    let feeds: [Chain: Feed]

    var body: some View {
        NavigationStack {
            List {
                Section {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(profile.displayName(feeds)).font(.headline)
                        Text(ProfileValidation.abbreviated(profile.wallet))
                            .font(.footnote.monospaced()).foregroundStyle(.secondary)
                    }
                }

                Section {
                    NavigationLink {
                        WalletIdentity(profile: profile, feeds: feeds, save: saveProfile, saveRules: saveRules)
                            .toolbar { PreferenceDone(close: { dismiss() }) }
                    } label: {
                        PreferenceLabel(title: "Wallet", detail: "Nickname & address",
                                        icon: "wallet.bifold", tint: .accentColor)
                    }

                    NavigationLink {
                        WalletNotifications(profile: profile, save: saveRules, close: { dismiss() })
                    } label: {
                        PreferenceLabel(title: "Notifications", detail: profile.rules.presetLabel,
                                        icon: "bell.badge", tint: .blue)
                    }
                    .accessibilityIdentifier("notificationPreferences")

                    NavigationLink {
                        WalletEstimates(profile: profile, save: saveProfile)
                            .toolbar { PreferenceDone(close: { dismiss() }) }
                    } label: {
                        PreferenceLabel(title: "Estimates", detail: "Hashrate & costs",
                                        icon: "gauge.with.dots.needle.50percent", tint: .teal)
                    }
                } footer: {
                    Text("Changes save automatically.")
                }
            }
            .navigationTitle("Wallet preferences")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { PreferenceDone(close: { dismiss() }) }
        }
        .alert("Could not save monitoring data", isPresented: $failed) {
            Button("OK", role: .cancel) {}
        }
    }

    private func saveProfile(_ edit: (MinerProfile) -> Void) {
        edit(profile)
        guard context.hasChanges else { return }
        do { try context.save() }
        catch {
            context.rollback()
            failed = true
        }
    }

    private func saveRules(_ rules: Rules) {
        let previous = profile.rules
        guard previous != rules else { return }
        do {
            var canceled: [String] = []
            if previous.enabled != rules.enabled || previous.chains != rules.chains ||
                previous.muted != rules.muted || previous.minimumPayoutAtomic != rules.minimumPayoutAtomic {
                let id = profile.id
                let pending = try context.fetch(FetchDescriptor<StoredEvent>(predicate: #Predicate {
                    $0.profile == id && ($0.notificationState == "queued" || $0.notificationState == "scheduled")
                }))
                for event in pending {
                    if let kind = event.kind, let chain = event.chain,
                       rules.allows(kind, on: chain, payoutAtomic: feeds[chain]?.payouts[event.subject]?.coinbaseReward) {
                        continue
                    }
                    if event.notificationState == "queued" { event.notificationState = "suppressed" }
                    canceled.append(event.id)
                }
            }
            profile.rules = rules
            try context.save()
            if !canceled.isEmpty {
                UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: canceled)
            }
        } catch {
            context.rollback()
            failed = true
        }
    }
}

private struct WalletIdentity: View {
    let profile: MinerProfile
    let feeds: [Chain: Feed]
    let save: ((MinerProfile) -> Void) -> Void
    let saveRules: (Rules) -> Void

    @State private var nickname: String
    @State private var registration: String

    init(profile: MinerProfile, feeds: [Chain: Feed],
         save: @escaping ((MinerProfile) -> Void) -> Void, saveRules: @escaping (Rules) -> Void) {
        self.profile = profile
        self.feeds = feeds
        self.save = save
        self.saveRules = saveRules
        _nickname = State(initialValue: profile.localNickname ?? "")
        _registration = State(initialValue: profile.registration ?? "")
    }

    var body: some View {
        Form {
            Section("Public Monero address") {
                Text(profile.wallet).font(.footnote.monospaced()).textSelection(.enabled)
            }
            Section("Wallet nickname") {
                TextField("Wallet nickname (optional)", text: $nickname)
                    .onChange(of: nickname) { _, value in
                        let name = String(value.trimmingCharacters(in: .whitespacesAndNewlines).prefix(64))
                        save { $0.name = name.isEmpty ? ProfileValidation.abbreviated($0.wallet) : name }
                    }
                ForEach(Chain.observed) { chain in
                    if let alias = feeds[chain]?.alias { Metric("Observer alias", value: "\(alias) · \(chain.label)") }
                }
            }
            Section("Data refresh") {
                Toggle("Refresh this wallet in background", isOn: Binding(
                    get: { profile.rules.background != false },
                    set: { value in
                        var rules = profile.rules
                        rules.background = value
                        saveRules(rules)
                    }
                ))
            }
            Section("Miner registration") {
                TextField("Public raffle registration note", text: $registration)
                    .onChange(of: registration) { _, value in
                        let note = value.trimmingCharacters(in: .whitespacesAndNewlines)
                        save { $0.registration = note.isEmpty ? nil : note }
                    }
            }
        }
        .navigationTitle("Wallet")
    }
}

private struct WalletNotifications: View {
    let profile: MinerProfile
    let save: (Rules) -> Void
    let close: () -> Void

    var body: some View {
        List {
            Section {
                ForEach(NotificationPreset.allCases) { preset in
                    let selected = profile.rules.enabled == preset.kinds
                    Button {
                        var rules = profile.rules
                        rules.enabled = preset.kinds
                        save(rules)
                    } label: {
                        HStack {
                            PreferenceLabel(title: preset.title, detail: preset.detail, icon: preset.icon, tint: .blue)
                            Spacer(minLength: 8)
                            if selected {
                                Image(systemName: "checkmark.circle.fill")
                                    .foregroundStyle(Color.accentColor)
                                    .accessibilityHidden(true)
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                    .accessibilityIdentifier("preset-\(preset.rawValue)")
                }
            } header: {
                Text("Notification presets")
            } footer: {
                Text("Presets change event categories. Sidechains, thresholds, and delivery settings stay the same.")
            }

            Section {
                NavigationLink {
                    AdvancedNotifications(profile: profile, save: save)
                        .toolbar { PreferenceDone(close: close) }
                } label: {
                    PreferenceLabel(title: "Advanced", detail: "Categories, thresholds, and quiet hours",
                                    icon: "slider.horizontal.3", tint: .accentColor)
                }
                .accessibilityIdentifier("advancedNotifications")
            } footer: {
                if profile.rules.muted == true {
                    Label("This wallet is muted.", systemImage: "bell.slash")
                } else if NotificationPreset.matching(profile.rules.enabled) == nil {
                    Text("Custom categories are active.")
                }
            }
        }
        .navigationTitle("Notifications")
        .toolbar { PreferenceDone(close: close) }
    }
}

private struct AdvancedNotifications: View {
    let profile: MinerProfile
    let save: (Rules) -> Void

    var body: some View {
        Form {
            Section("Local notification delivery") {
                Toggle("Mute this wallet", isOn: binding { $0.muted == true } update: { $0.muted = $1 })
                Toggle("Play notification sound", isOn: binding { $0.sound != false } update: { $0.sound = $1 })
                PreferenceNumberField(
                    title: "Minimum payout alert (XMR)",
                    value: profile.rules.minimumPayoutAtomic.map { Money.xmr(Decimal($0)) },
                    maximum: Money.xmr(Decimal(Int64.max))
                ) { value in
                    var rules = profile.rules
                    rules.minimumPayoutAtomic = value.map { NSDecimalNumber(decimal: $0 * Money.scale).int64Value }
                    save(rules)
                }
            }
            Section("Notification sidechains") {
                ForEach(Chain.observed) { chain in
                    Toggle(chain.label, isOn: binding { $0.chains?.contains(chain) ?? true } update: { rules, enabled in
                        var chains = rules.chains ?? Set(Chain.observed)
                        if enabled { chains.insert(chain) } else { chains.remove(chain) }
                        rules.chains = chains
                    })
                }
            }
            Section("Notification categories") {
                ForEach(EventKind.allCases.filter { !$0.isRaffle }) { kind in
                    Toggle(kind.title, isOn: binding { $0.enabled.contains(kind) } update: { rules, enabled in
                        if enabled { rules.enabled.insert(kind) } else { rules.enabled.remove(kind) }
                    })
                }
                Text("Raffle alerts require verified wallet-specific provider records.").font(.footnote)
            }
            Section("Notification thresholds") {
                Stepper("Share gap · \(profile.rules.shareHours) h", value: binding(\.shareHours), in: 1...720)
                Stepper("Payout gap · \(profile.rules.payoutHours) h", value: binding(\.payoutHours), in: 1...2160)
                Stepper("Orphan rate · \(Int(profile.rules.orphanPercent))%", value: binding(\.orphanPercent), in: 1...100)
            }
            Section("Quiet hours") {
                Toggle("Quiet hours", isOn: binding(\.quiet))
                if profile.rules.quiet {
                    Stepper("Start hour · \(profile.rules.quietStart)", value: binding(\.quietStart), in: 0...23)
                    Stepper("End hour · \(profile.rules.quietEnd)", value: binding(\.quietEnd), in: 0...23)
                }
            }
        }
        .navigationTitle("Advanced")
    }

    private func binding<Value>(_ keyPath: WritableKeyPath<Rules, Value>) -> Binding<Value> {
        binding { $0[keyPath: keyPath] } update: { $0[keyPath: keyPath] = $1 }
    }

    private func binding<Value>(_ read: @escaping (Rules) -> Value,
                                update: @escaping (inout Rules, Value) -> Void) -> Binding<Value> {
        Binding(get: { read(profile.rules) }, set: { value in
            var rules = profile.rules
            update(&rules, value)
            save(rules)
        })
    }
}

private struct WalletEstimates: View {
    let profile: MinerProfile
    let save: ((MinerProfile) -> Void) -> Void

    var body: some View {
        Form {
            Section("Mining") {
                estimate("Average hashrate (H/s)", \.hashrate)
                estimate("XMRig donation (%)", \.donation, maximum: 100)
            }
            Section("Electricity and profitability") {
                estimate("Power consumption (W)", \.watts)
                price("Electricity price per kWh", \.costText)
                price("Price per XMR in the same currency", \.xmrPriceText)
            }
        }
        .navigationTitle("Estimates")
    }

    private func estimate(_ title: LocalizedStringKey, _ keyPath: ReferenceWritableKeyPath<MinerProfile, Double?>,
                          maximum: Decimal? = nil) -> some View {
        PreferenceNumberField(title: title, value: profile[keyPath: keyPath].map { Decimal($0) }, maximum: maximum) { value in
            save { $0[keyPath: keyPath] = value.map { NSDecimalNumber(decimal: $0).doubleValue } }
        }
    }

    private func price(_ title: LocalizedStringKey, _ keyPath: ReferenceWritableKeyPath<MinerProfile, String?>) -> some View {
        let value = profile[keyPath: keyPath].flatMap { Decimal(string: $0, locale: Locale(identifier: "en_US_POSIX")) }
        return PreferenceNumberField(title: title, value: value) { number in
            save { $0[keyPath: keyPath] = number?.description }
        }
    }
}

private struct PreferenceNumberField: View {
    let title: LocalizedStringKey
    let maximum: Decimal?
    let save: (Decimal?) -> Void

    @State private var input: String

    init(title: LocalizedStringKey, value: Decimal?, maximum: Decimal? = nil, save: @escaping (Decimal?) -> Void) {
        self.title = title
        self.maximum = maximum
        self.save = save
        _input = State(initialValue: value?.formatted(.number.grouping(.never).precision(.fractionLength(0...12))) ?? "")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            TextField(title, text: $input)
                .keyboardType(.decimalPad)
                .onChange(of: input) {
                    if trimmed.isEmpty { save(nil) }
                    else if let value = number { save(value) }
                }
            if !trimmed.isEmpty && number == nil {
                Text("Enter a number in the allowed range.").font(.footnote).foregroundStyle(.secondary)
            }
        }
    }

    private var trimmed: String { input.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var number: Decimal? {
        let separator = Locale.current.decimalSeparator ?? "."
        let normalized = trimmed.replacingOccurrences(of: separator, with: ".")
        guard normalized.range(of: #"^[0-9]{1,15}(\.[0-9]{1,12})?$"#, options: .regularExpression) != nil,
              let value = Decimal(string: normalized, locale: Locale(identifier: "en_US_POSIX")),
              maximum.map({ value <= $0 }) ?? true else { return nil }
        return value
    }
}

private struct PreferenceLabel: View {
    @ScaledMetric(relativeTo: .body) private var iconSize: CGFloat = 36

    let title: LocalizedStringKey
    let detail: LocalizedStringKey
    let icon: String
    let tint: Color

    var body: some View {
        let spacing: CGFloat = 12
        let titleInset = iconSize + spacing
        HStack(spacing: spacing) {
            Image(systemName: icon)
                .font(.body.weight(.semibold))
                .foregroundStyle(tint)
                .frame(width: iconSize, height: iconSize)
                .background(tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).foregroundStyle(.primary)
                Text(detail).font(.footnote).foregroundStyle(.secondary)
            }
        }
        .alignmentGuide(.listRowSeparatorLeading) { dimensions in dimensions[.leading] + titleInset }
    }
}

private struct PreferenceDone: ToolbarContent {
    let close: () -> Void

    var body: some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) {
            Button("Done", action: close)
                .accessibilityIdentifier("closeWalletPreferences")
        }
    }
}

private extension Rules {
    var presetLabel: LocalizedStringKey {
        if muted == true { return "Muted" }
        return NotificationPreset.matching(enabled)?.title ?? "Custom"
    }
}

private extension NotificationPreset {
    var title: LocalizedStringKey {
        switch self {
        case .payouts: "Payouts"
        case .payoutsAndShares: "Payouts + Shares"
        case .shares: "Shares"
        case .all: "All categories"
        case .off: "Off"
        }
    }

    var detail: LocalizedStringKey {
        switch self {
        case .payouts: "Observed payouts only"
        case .payoutsAndShares: "Observed payouts and share discoveries"
        case .shares: "Normal, uncle, and orphaned shares"
        case .all: "All currently supported alerts and reports"
        case .off: "Pause alerts for this wallet"
        }
    }

    var icon: String {
        switch self {
        case .payouts: "arrow.down.to.line"
        case .payoutsAndShares: "square.stack.3d.up"
        case .shares: "square.stack"
        case .all: "bell"
        case .off: "bell.slash"
        }
    }
}
