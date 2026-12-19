import Foundation
import SwiftData

struct Rules: Codable, Equatable {
    var enabled: Set<EventKind> = [.payout]
    var quiet = false
    var quietStart = 22
    var quietEnd = 7
    var shareHours = 24
    var payoutHours = 72
    var orphanPercent = 20.0
    var chains: Set<Chain>?
    var muted: Bool?
    var sound: Bool?
    var background: Bool?
    var archived: Bool?
    var minimumPayoutAtomic: Int64?

    func allows(_ kind: EventKind, on chain: Chain, payoutAtomic: Int64?) -> Bool {
        guard muted != true, archived != true, enabled.contains(kind), chains?.contains(chain) ?? true else { return false }
        guard kind == .payout, let minimumPayoutAtomic else { return true }
        return payoutAtomic.map { $0 >= minimumPayoutAtomic } ?? false
    }

    func deliveryDate(_ now: Date, calendar: Calendar = .current) -> Date {
        let hour = calendar.component(.hour, from: now)
        let overnight = quietStart > quietEnd
        let quietNow = overnight ? hour >= quietStart || hour < quietEnd : hour >= quietStart && hour < quietEnd
        guard quiet && quietStart != quietEnd && quietNow else { return now }
        return calendar.nextDate(after: now, matching: DateComponents(hour: quietEnd, minute: 0), matchingPolicy: .nextTime) ?? now
    }
}

@Model
final class MinerProfile {
    @Attribute(.unique) var id = UUID()
    var name: String
    var wallet: String
    var chainCode: String
    var hashrate: Double?
    var donation: Double?
    var costText: String?
    var watts: Double?
    var xmrPriceText: String?
    var registration: String?
    var endpoint: String?
    var rulesData: Data?
    var created = Date.now

    init(name: String, wallet: String, chain: Chain) {
        self.name = name
        self.wallet = wallet
        chainCode = chain.rawValue
    }

    var rules: Rules {
        get { rulesData.flatMap { try? JSONDecoder().decode(Rules.self, from: $0) } ?? Rules() }
        set { rulesData = try? JSONEncoder().encode(newValue) }
    }

    var localNickname: String? {
        let addressLabel = ProfileValidation.abbreviated(wallet)
        return name.isEmpty || name == addressLabel ? nil : name
    }

    func displayName(_ feeds: [Chain: Feed]) -> String {
        localNickname ?? Chain.observed.compactMap { feeds[$0]?.alias }.first ?? ProfileValidation.abbreviated(wallet)
    }

    // Keep compatible public-endpoint snapshots from earlier versions.
    var streamFingerprint: String { "\(wallet):\(chainCode):" }
}

@MainActor
enum WalletSelection {
    static let key = "selectedMiner"

    static func current(in profiles: [MinerProfile], preferred: String) -> MinerProfile? {
        let available = profiles.filter { $0.rules.archived != true }
        return available.first { $0.id.uuidString == preferred } ?? available.first
    }

    static func current(_ context: ModelContext) throws -> MinerProfile? {
        let profiles = try context.fetch(FetchDescriptor<MinerProfile>(sortBy: [SortDescriptor(\.created)]))
        return current(in: profiles, preferred: UserDefaults.standard.string(forKey: key) ?? "")
    }
}

@Model
final class StoredFeed {
    @Attribute(.unique) var id: String
    var profile: UUID
    var chainCode: String
    var fingerprint: String
    var data: Data

    init(profile: UUID, chain: Chain, fingerprint: String, value: Feed) throws {
        self.profile = profile
        chainCode = chain.rawValue
        id = "\(profile.uuidString):\(chain.rawValue)"
        self.fingerprint = fingerprint
        data = try JSONEncoder().encode(value)
    }

    var chain: Chain? { Chain(rawValue: chainCode) }
    func read() -> Feed? { try? JSONDecoder().decode(Feed.self, from: data) }
    func write(_ value: Feed) throws { data = try JSONEncoder().encode(value) }
}

@Model
final class StoredEvent {
    @Attribute(.unique) var id: String
    var profile: UUID
    var kindCode: String
    var chainCode: String
    var subject: String
    var date: Date
    var notificationState: String

    init(profile: UUID, event: MonitorEvent, notify: Bool) {
        id = "\(profile.uuidString):\(event.id)"
        self.profile = profile
        kindCode = event.kind.rawValue
        chainCode = event.chain.rawValue
        subject = event.subject
        date = event.date
        notificationState = notify ? "queued" : "suppressed"
    }

    var kind: EventKind? { EventKind(rawValue: kindCode) }
    var chain: Chain? { Chain(rawValue: chainCode) }
}

struct StoredRaffle: Codable {
    var stats: RaffleStats?
    var history: RaffleHistory?
    var log: RaffleHistory?
    var publicHealth = ProviderHealth()
    var historyHealth = ProviderHealth()
    var logHealth = ProviderHealth()
}
