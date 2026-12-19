import Foundation
import SwiftData
import WidgetKit
import UserNotifications

@MainActor
final class Monitoring {
    static let shared = Monitoring()
    private var running = Set<UUID>()
    private let synchronizer: ObserverSync

    private init() {
        #if DEBUG
        if UITestScenario.id != nil {
            synchronizer = ObserverSync(client: UITestScenario())
            return
        }
        #endif
        synchronizer = ObserverSync(client: ObserverClient.shared)
    }

    func refresh(_ context: ModelContext, profile: MinerProfile, force: Bool) async throws {
        try await syncWallet(context, profile: profile, force: force)
        try updateWidget(context)
    }

    func refreshSubscribed(_ context: ModelContext) async throws {
        let profiles = try context.fetch(FetchDescriptor<MinerProfile>())
        let rows = try context.fetch(FetchDescriptor<StoredFeed>())
        let current = try WalletSelection.current(context)
        var lastAttempt: [UUID: Date] = [:]
        for row in rows {
            if let attempt = row.read()?.health.lastAttempt {
                lastAttempt[row.profile] = max(lastAttempt[row.profile] ?? .distantPast, attempt)
            }
        }
        let watched = profiles.filter { $0.rules.archived != true && $0.rules.background != false }
            .sorted { (lastAttempt[$0.id] ?? .distantPast) < (lastAttempt[$1.id] ?? .distantPast) }
        let others = watched.filter { $0.id != current?.id }.prefix(2)
        let foreground = current.flatMap { $0.rules.background == false ? nil : $0 }
        // Put one waiting subscription first so a short background grant can still rotate through watches.
        let batch = Array(others.prefix(1)) + (foreground.map { [$0] } ?? []) + Array(others.dropFirst())
        for profile in batch {
            try Task.checkCancellation()
            try await syncWallet(context, profile: profile, force: false)
        }
        try updateWidget(context)
    }

    private func syncWallet(_ context: ModelContext, profile: MinerProfile, force: Bool) async throws {
        let profileID = profile.id
        while force && running.contains(profileID) {
            try await Task.sleep(for: .milliseconds(120))
        }
        try Task.checkCancellation()
        guard !profile.isDeleted, profile.rules.archived != true else { return }
        guard running.insert(profileID).inserted else { return }
        defer { running.remove(profileID) }

        let fingerprint = profile.streamFingerprint
        let wallet = profile.wallet
        let stored = try context.fetch(FetchDescriptor<StoredFeed>(predicate: #Predicate { $0.profile == profileID }))
        let now = Date.now
        var originals: [Chain: Feed] = [:]
        for chain in Chain.observed {
            let prior = stored.first { $0.chain == chain && $0.fingerprint == fingerprint }?.read() ?? Feed()
            if force || prior.health.lastAttempt.map({ now.timeIntervalSince($0) >= 300 }) != false {
                originals[chain] = prior
            }
        }

        let sync = synchronizer
        var existing = Set(try context.fetch(FetchDescriptor<StoredEvent>(predicate: #Predicate { $0.profile == profileID })).map(\.id))
        try await withThrowingTaskGroup(of: (Chain, SyncResult).self) { group in
            for (chain, prior) in originals {
                group.addTask {
                    (chain, try await sync.update(prior, base: chain.endpoint, chain: chain, wallet: wallet, now: now))
                }
            }
            for try await (chain, result) in group {
                try Task.checkCancellation()
                guard !profile.isDeleted, profile.rules.archived != true else { group.cancelAll(); break }
                if let entry = stored.first(where: { $0.chain == chain }) {
                    entry.fingerprint = fingerprint
                    try entry.write(result.feed)
                } else {
                    context.insert(try StoredFeed(profile: profileID, chain: chain, fingerprint: fingerprint, value: result.feed))
                }
                let rules = profile.rules
                var events = result.events
                if originals[chain]?.health.lastSuccess != nil,
                   result.feed.health.lastSuccess == now, let first = result.feed.firstHistory {
                    let baseline = max(profile.created, first)
                    let lastShare = result.feed.shares.values.map(\.timestamp).max()
                    let lastPayout = result.feed.payouts.values.filter { !result.feed.reorged.contains($0.id) }.map(\.timestamp).max()
                    for (kind, hours, timestamp) in [(EventKind.shareGap, rules.shareHours, lastShare), (.payoutGap, rules.payoutHours, lastPayout)] {
                        let last = max(baseline, Date(timeIntervalSince1970: Double(timestamp ?? 0)))
                        if hours > 0 && now.timeIntervalSince(last) >= Double(hours) * 3600 {
                            events.append(MonitorEvent(id: "\(chain):\(kind):\(Int64(last.timeIntervalSince1970))",
                                                       kind: kind, chain: chain, subject: "", date: now))
                        }
                    }
                    events += reports(feed: result.feed, profile: profile, chain: chain, now: now)
                }
                for event in events {
                    let amount = result.feed.payouts[event.subject]?.coinbaseReward
                    let notify = rules.allows(event.kind, on: chain, payoutAtomic: amount)
                    let record = StoredEvent(profile: profileID, event: event, notify: notify)
                    if existing.insert(record.id).inserted { context.insert(record) }
                }
                try context.save()
            }
        }
        try await deliver(context, profile: profile)
    }

    private func reports(feed: Feed, profile: MinerProfile, chain: Chain, now: Date) -> [MonitorEvent] {
        let calendar = Calendar.current
        let end = calendar.startOfDay(for: now)
        let configured: [(EventKind, Calendar.Component)] = [(.daily,.day), (.weekly,.weekOfYear), (.monthly,.month), (.orphanRate,.day)]
        return configured.compactMap { kind, component in
            if kind == .weekly && calendar.component(.weekday, from: end) != calendar.firstWeekday { return nil }
            if kind == .monthly && calendar.component(.day, from: end) != 1 { return nil }
            guard profile.rules.enabled.contains(kind),
                  let start = calendar.date(byAdding: component, value: -1, to: end),
                  let earliest = feed.observations.first?.at, earliest <= start,
                  let report = Statistics.compute(feed, period: DateInterval(start: start, end: end),
                                                  inputs: .init(configuredHashrate: profile.hashrate, donationPercent: profile.donation, nextSeconds: 3600))
            else { return nil }
            if kind == .orphanRate && (report.discoveries < 10 || (report.orphanRate ?? 0) * 100 < profile.rules.orphanPercent) { return nil }
            let message = String(localized: "\(report.discoveries) shares · \(Int(report.hashrate)) H/s estimated")
            return MonitorEvent(id: "\(chain):\(kind):\(Int64(end.timeIntervalSince1970))",
                                kind: kind, chain: chain, subject: message, date: now)
        }
    }

    private func deliver(_ context: ModelContext, profile: MinerProfile) async throws {
        let center = UNUserNotificationCenter.current()
        let status = await center.notificationSettings().authorizationStatus
        guard status == .authorized || status == .provisional || status == .ephemeral else { return }
        let id = profile.id
        let queued = try context.fetch(FetchDescriptor<StoredEvent>(predicate: #Predicate { $0.profile == id && $0.notificationState == "queued" }))
        let feedRows = try context.fetch(FetchDescriptor<StoredFeed>(predicate: #Predicate { $0.profile == id }))
        let feeds = feedRows.reduce(into: [Chain: Feed]()) { if let chain = $1.chain { $0[chain] = $1.read() } }
        for event in queued {
            let rules = profile.rules
            guard let kind = event.kind, let chain = event.chain,
                  rules.allows(kind, on: chain, payoutAtomic: feeds[chain]?.payouts[event.subject]?.coinbaseReward),
                  Date.now.timeIntervalSince(event.date) < 86400 else {
                event.notificationState = "suppressed"
                continue
            }
            let content = UNMutableNotificationContent()
            content.title = kind.title
            content.subtitle = "\(profile.displayName(feeds)) · \(chain.label)"
            if kind == .payout, let payment = feeds[chain]?.payouts[event.subject] {
                content.body = xmr(Decimal(payment.coinbaseReward)) ?? ""
            } else if [.daily,.weekly,.monthly,.orphanRate].contains(kind) { content.body = event.subject }
            content.sound = rules.sound == false ? nil : .default
            content.threadIdentifier = "\(profile.id):\(kind.rawValue)"
            content.userInfo = ["kind": kind.rawValue, "subject": event.subject, "profile": profile.id.uuidString,
                                "chain": event.chainCode]
            let at = profile.rules.deliveryDate(.now)
            let delay = at.timeIntervalSinceNow
            let trigger = delay > 1 ? UNTimeIntervalNotificationTrigger(timeInterval: delay, repeats: false) : nil
            try await center.add(UNNotificationRequest(identifier: event.id, content: content, trigger: trigger))
            if event.notificationState == "queued" {
                event.notificationState = "scheduled"
            } else {
                center.removePendingNotificationRequests(withIdentifiers: [event.id])
            }
            try context.save()
        }
        try context.save()
    }

    func updateWidget(_ context: ModelContext) throws {
        guard let profile = try WalletSelection.current(context) else {
            WidgetSnapshot.save(nil)
            WidgetCenter.shared.reloadAllTimelines()
            return
        }
        let id = profile.id
        let rows = try context.fetch(FetchDescriptor<StoredFeed>(predicate: #Predicate { $0.profile == id }))
        let feeds = rows.reduce(into: [Chain: Feed]()) { values, row in
            if row.fingerprint == profile.streamFingerprint, let chain = row.chain, let value = row.read() {
                values[chain] = value
            }
        }
        let wallet = WalletOverview(feeds: feeds)
        let period = DateInterval(start: Date.now.addingTimeInterval(-86400), end: .now)
        let complete = wallet.coverage() == .current
        let total = complete ? wallet.total(in: period) : nil
        let states = Array(feeds.values)
        let fraction = states.compactMap(\.rewardShare).max()
        WidgetSnapshot.save(.init(
            miner: profile.displayName(feeds), revenue: total.map { Money.xmr($0).description },
            active: complete ? states.reduce(0) { $0 + $1.active.count } : nil,
            latestPayout: wallet.payouts.map { Date(timeIntervalSince1970: Double($0.timestamp)) }.max(),
            shareFraction: complete ? fraction.map { NSDecimalNumber(decimal: $0).doubleValue } : nil,
            updated: states.compactMap { $0.health.lastSuccess }.min()))
        WidgetCenter.shared.reloadAllTimelines()
    }
}

func observedPayouts(_ feeds: [Feed]) -> [Payout] {
    feeds.flatMap { feed in feed.payouts.values.filter { !feed.reorged.contains($0.id) } }
}

extension EventKind {
    var title: String {
        switch self {
        case .payout: String(localized: "Observed payout")
        case .share: String(localized: "Normal share")
        case .uncle: String(localized: "Uncle share")
        case .orphan: String(localized: "Orphaned share")
        case .canonical: String(localized: "Canonical status changed")
        case .entered: String(localized: "Entered PPLNS")
        case .expired: String(localized: "Left PPLNS")
        case .poolBlock: String(localized: "Pool block found")
        case .mature: String(localized: "Estimated maturity")
        case .payoutReorg: String(localized: "Payout reorganization")
        case .shareGap: String(localized: "Long share gap")
        case .payoutGap: String(localized: "Long payout gap")
        case .orphanRate: String(localized: "Elevated orphan rate")
        case .unavailable: String(localized: "Observer unavailable")
        case .recovered: String(localized: "Observer recovered")
        case .raffleWon: String(localized: "Raffle won")
        case .eligibility: String(localized: "Raffle eligibility changed")
        case .bonusStarted: String(localized: "Bonus hashrate started")
        case .bonusEnded: String(localized: "Bonus hashrate ended")
        case .daily: String(localized: "Daily report")
        case .weekly: String(localized: "Weekly report")
        case .monthly: String(localized: "Monthly report")
        }
    }
}
