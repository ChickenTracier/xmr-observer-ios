import Foundation
import SwiftData
import WidgetKit
import UserNotifications

@MainActor
final class Monitoring {
    static let shared = Monitoring()
    private var running = false
    private let synchronizer = ObserverSync(client: .shared)

    func refresh(_ context: ModelContext) async throws {
        guard !running else { return }
        running = true
        defer { running = false }
        let profiles = try context.fetch(FetchDescriptor<MinerProfile>())
        let feeds = try context.fetch(FetchDescriptor<StoredFeed>())
        var existing = Set(try context.fetch(FetchDescriptor<StoredEvent>()).map(\.id))
        for profile in profiles {
            let profileID = profile.id
            let fingerprint = profile.streamFingerprint
            let wallet = profile.wallet
            let chains = profile.chain.concrete
            let rules = profile.rules
            for chain in chains {
                try Task.checkCancellation()
                let prior = feeds.first { $0.profile == profileID && $0.chain == chain && $0.fingerprint == fingerprint }
                let now = Date.now
                let result = try await synchronizer.update(prior?.read() ?? Feed(), base: profile.base(chain), chain: chain, wallet: wallet, now: now)
                guard !profile.isDeleted, profile.streamFingerprint == fingerprint else { break }
                if let prior { try prior.write(result.feed) }
                else { context.insert(try StoredFeed(profile: profileID, chain: chain, fingerprint: fingerprint, value: result.feed)) }
                var events = result.events
                if result.feed.health.lastSuccess == now, let first = result.feed.firstHistory {
                    let baseline = max(profile.created, first)
                    let lastShare = result.feed.shares.values.max { $0.timestamp < $1.timestamp }?.timestamp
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
                    let record = StoredEvent(profile: profileID, event: event,
                                             notify: rules.enabled.contains(event.kind))
                    if existing.insert(record.id).inserted { context.insert(record) }
                }
                try context.save()
            }
        }
        try await deliver(context)
        try updateWidget(context)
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

    private func deliver(_ context: ModelContext) async throws {
        let center = UNUserNotificationCenter.current()
        let status = await center.notificationSettings().authorizationStatus
        guard status == .authorized || status == .provisional || status == .ephemeral else { return }
        let profiles = try context.fetch(FetchDescriptor<MinerProfile>())
        let queued = try context.fetch(FetchDescriptor<StoredEvent>(predicate: #Predicate { $0.notificationState == "queued" }))
        for event in queued {
            guard let profile = profiles.first(where: { $0.id == event.profile }), let kind = event.kind,
                  profile.rules.enabled.contains(kind), Date.now.timeIntervalSince(event.date) < 86400 else {
                event.notificationState = "suppressed"
                continue
            }
            let content = UNMutableNotificationContent()
            content.title = kind.title
            content.subtitle = profile.name
            if [.daily,.weekly,.monthly,.orphanRate].contains(kind) { content.body = event.subject }
            content.sound = .default
            content.threadIdentifier = "\(profile.id):\(kind.rawValue)"
            content.userInfo = ["kind": kind.rawValue, "subject": event.subject, "profile": profile.id.uuidString,
                                "chain": event.chainCode]
            let at = profile.rules.deliveryDate(.now)
            let delay = at.timeIntervalSinceNow
            let trigger = delay > 1 ? UNTimeIntervalNotificationTrigger(timeInterval: delay, repeats: false) : nil
            try await center.add(UNNotificationRequest(identifier: event.id, content: content, trigger: trigger))
            event.notificationState = "scheduled"
            try context.save()
        }
        try context.save()
    }

    func updateWidget(_ context: ModelContext) throws {
        let list = try context.fetch(FetchDescriptor<MinerProfile>(sortBy: [SortDescriptor(\.created)]))
        let chosen = UserDefaults.standard.string(forKey: "selectedMiner")
        guard let profile = list.first(where: { $0.id.uuidString == chosen }) ?? list.first else {
            WidgetSnapshot.save(nil)
            WidgetCenter.shared.reloadAllTimelines()
            return
        }
        let states = try context.fetch(FetchDescriptor<StoredFeed>()).filter {
            $0.profile == profile.id && $0.fingerprint == profile.streamFingerprint
        }.compactMap { $0.read() }
        let payouts = observedPayouts(states)
        let day = payouts.filter { $0.timestamp >= Int64(Date.now.timeIntervalSince1970 - 86400) }
        let complete = states.count == profile.chain.concrete.count && states.allSatisfy { !$0.health.stale() && !$0.health.failed }
        let total = complete ? try? Money.payoutTotal(day) : nil
        let fraction = states.compactMap(\.rewardShare).max()
        WidgetSnapshot.save(.init(
            miner: profile.name, revenue: total.map { Money.xmr($0).description },
            active: complete ? states.reduce(0) { $0 + $1.active.count } : nil,
            latestPayout: payouts.map { Date(timeIntervalSince1970: Double($0.timestamp)) }.max(),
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
