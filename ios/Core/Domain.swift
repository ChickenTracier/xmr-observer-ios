import Foundation

enum Chain: String, CaseIterable, Codable, Identifiable, Sendable {
    case main, mini, nano, auto
    var id: Self { self }
    var label: String { rawValue.capitalized }
    static let observed: [Self] = [.main, .mini, .nano]
    var endpoint: URL {
        URL(string: self == .main ? "https://p2pool.observer" : "https://\(rawValue).p2pool.observer")!
    }
}

enum ProfileValidation {
    static func wallet(_ value: String) -> Bool {
        value.range(of: #"^[48][123456789ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz]{94}$"#, options: .regularExpression) != nil
    }

    static func abbreviated(_ value: String) -> String {
        "\(value.prefix(8))…\(value.suffix(8))"
    }
}

struct Pool: Codable, Sendable {
    struct Side: Codable, Sendable {
        struct Window: Codable, Sendable { let blocks, weight: Int64 }
        struct Effort: Codable, Sendable { let current: Double? }
        let height, timestamp, difficulty, blockTime, maxWindowSize: Int64
        let unclePenalty: Int64?
        let window: Window
        let effort: Effort?
        var estimatedHashrate: Double { Double(difficulty) / Double(blockTime) }
    }
    struct Main: Codable, Sendable {
        struct Consensus: Codable, Sendable { let minerRewardUnlockTime: Int64? }
        let height, difficulty: Int64
        let nextDifficulty, reward, baseReward: Int64?
        let consensus: Consensus?
    }
    let sidechain: Side
    let mainchain: Main

    var valid: Bool {
        sidechain.height > 0 && sidechain.timestamp > 0 && sidechain.difficulty > 0 &&
        sidechain.blockTime > 0 && sidechain.window.blocks > 0 &&
        sidechain.window.blocks <= sidechain.maxWindowSize && sidechain.window.weight > 0 &&
        mainchain.height > 0 && mainchain.difficulty > 0
    }
}

struct MainBlock: Codable, Sendable, Identifiable {
    let id: String
    let height: Int64
    let timestamp: Int64?
    let reward, difficulty: Int64?
}

struct FoundBlock: Codable, Sendable, Identifiable {
    let mainBlock: MainBlock
    let sideHeight: Int64
    var id: String { mainBlock.id }
}

enum ShareKind: String, CaseIterable, Codable, Sendable {
    case normal, uncle, orphan, unknown
}

struct Share: Codable, Sendable, Identifiable {
    struct IncludedUncle: Codable, Sendable {
        let templateId: String
        let sideHeight, difficulty: Int64
    }
    let mainId, templateId: String
    let sideHeight, effectiveHeight, timestamp, difficulty: Int64
    let inclusion: Int
    let uncleOf: String?
    let softwareId, softwareVersion: UInt64?
    var uncles: [IncludedUncle]? = nil
    var id: String { mainId }
    var valid: Bool { !id.isEmpty && !templateId.isEmpty && sideHeight > 0 && timestamp > 0 && difficulty > 0 }
    var kind: ShareKind {
        if inclusion == 0 { return .orphan }
        if inclusion != 1 { return .unknown }
        return uncleOf?.contains(where: { $0 != "0" }) == true ? .uncle : .normal
    }

    func weight(penalty: Int64?) -> Decimal? {
        switch kind {
        case .normal: Decimal(difficulty)
        case .orphan: 0
        case .uncle: penalty.flatMap { (0...100).contains($0) ? Decimal(difficulty) - Money.floor(Decimal(difficulty) * Decimal($0) / 100) : nil }
        case .unknown: nil
        }
    }

    var version: String? {
        guard softwareId == 0, let v = softwareVersion else { return nil }
        return "\(v >> 16).\((v >> 8) & 255).\(v & 255)"
    }
}

struct Payout: Codable, Sendable, Identifiable {
    let mainId, coinbaseId: String
    let mainHeight, sideHeight, timestamp, coinbaseReward: Int64
    let coinbaseOutputIndex: UInt64
    let globalOutputIndex: UInt64?
    var id: String { "\(coinbaseId):\(coinbaseOutputIndex)" }
    var valid: Bool {
        !mainId.isEmpty && !coinbaseId.isEmpty && mainHeight > 0 &&
        sideHeight > 0 && timestamp > 0 && coinbaseReward > 0
    }

    func proof(base: URL, wallet: String) -> URL {
        let url = base.appending(path: "proof/\(mainId)/\(coinbaseOutputIndex)")
        guard wallet.hasPrefix("8") else { return url }
        return url.appending(queryItems: [URLQueryItem(name: "address", value: wallet)])
    }
}

enum Money {
    static let scale = Decimal(1_000_000_000_000 as Int64)

    static func xmr(_ atomic: Decimal) -> Decimal { atomic / scale }

    static func floor(_ value: Decimal) -> Decimal {
        var value = value
        var rounded = Decimal()
        NSDecimalRound(&rounded, &value, 0, .down)
        return rounded
    }

    static func payoutTotal(_ payouts: [Payout]) throws -> Decimal {
        var seen: [String: Int64] = [:]
        var total = Decimal.zero
        for payout in payouts {
            guard payout.valid else { throw ProviderError.invalidPayload }
            if let previous = seen[payout.id] {
                guard previous == payout.coinbaseReward else { throw ProviderError.conflictingPayout }
                continue
            }
            seen[payout.id] = payout.coinbaseReward
            total += Decimal(payout.coinbaseReward)
        }
        return total
    }
}

struct ProviderHealth: Codable, Sendable {
    var lastSuccess: Date?
    var lastAttempt: Date?
    var failed = false

    func stale(at date: Date = .now) -> Bool {
        lastSuccess.map { date.timeIntervalSince($0) > 1800 } ?? true
    }
}

struct Feed: Codable, Sendable {
    var health = ProviderHealth()
    var pool: Pool?
    var blocks: [FoundBlock] = []
    var shares: [String: Share] = [:]
    var active = Set<String>()
    var payouts: [String: Payout] = [:]
    var reorged = Set<String>()
    var mature = Set<String>()
    var indexed: Bool?
    var alias: String?
    var firstHistory: Date?
    var earliestHeight: Int64?
    var observations: [Observation] = []

    struct Observation: Codable, Sendable {
        let at: Date
        let pool: Pool
        let rewardShare: Decimal?
    }

    var effectiveActiveWeight: Decimal? {
        guard let pool, indexed != nil else { return nil }
        var total = Decimal.zero
        for id in active {
            guard let share = shares[id], let weight = share.weight(penalty: pool.sidechain.unclePenalty) else { return nil }
            total += weight
            if share.kind == .normal, let uncles = share.uncles, !uncles.isEmpty {
                guard let penalty = pool.sidechain.unclePenalty, (0...100).contains(penalty) else { return nil }
                let boundary = pool.sidechain.height - pool.sidechain.window.blocks
                for uncle in uncles where uncle.sideHeight > boundary && uncle.difficulty > 0 {
                    total += Money.floor(Decimal(uncle.difficulty) * Decimal(penalty) / 100)
                }
            }
        }
        return total
    }

    var rewardShare: Decimal? {
        guard let pool, let weight = effectiveActiveWeight, pool.sidechain.window.weight > 0 else { return nil }
        return weight / Decimal(pool.sidechain.window.weight)
    }

    var estimatedReward: Decimal? {
        guard let rewardShare, let reward = pool?.mainchain.reward, reward > 0 else { return nil }
        return Money.floor(rewardShare * Decimal(reward))
    }
}

enum EventKind: String, CaseIterable, Codable, Identifiable, Sendable {
    case payout, share, uncle, orphan, canonical, entered, expired, poolBlock = "pool_block"
    case mature, payoutReorg = "payout_reorg", shareGap = "share_gap", payoutGap = "payout_gap"
    case orphanRate = "orphan_rate", unavailable, recovered
    case raffleWon = "raffle_won", eligibility, bonusStarted = "bonus_started", bonusEnded = "bonus_ended"
    case daily, weekly, monthly
    var id: Self { self }
    var isRaffle: Bool { [.raffleWon, .eligibility, .bonusStarted, .bonusEnded].contains(self) }
}

enum NotificationPreset: String, CaseIterable, Identifiable {
    case payouts, payoutsAndShares, shares, all, off

    var id: Self { self }

    var kinds: Set<EventKind> {
        switch self {
        case .payouts: [.payout]
        case .payoutsAndShares: [.payout, .share, .uncle, .orphan]
        case .shares: [.share, .uncle, .orphan]
        case .all: Set(EventKind.allCases.filter { !$0.isRaffle })
        case .off: []
        }
    }

    static func matching(_ kinds: Set<EventKind>) -> Self? {
        allCases.first { $0.kinds == kinds }
    }
}

struct WalletOverview {
    enum Coverage: Equatable { case unavailable, partial, current }

    let feeds: [Chain: Feed]

    func coverage(at now: Date = .now) -> Coverage {
        let providers = Chain.observed.compactMap { feeds[$0]?.health }
        guard providers.contains(where: { $0.lastSuccess != nil }) else { return .unavailable }
        return providers.count == Chain.observed.count && providers.allSatisfy { !$0.failed && !$0.stale(at: now) }
            ? .current : .partial
    }

    var payouts: [Payout] {
        Chain.observed.compactMap { feeds[$0] }.flatMap { feed in
            feed.payouts.values.filter { !feed.reorged.contains($0.id) }
        }
    }

    func total(in period: DateInterval? = nil) -> Decimal? {
        guard coverage() != .unavailable else { return nil }
        return try? Money.payoutTotal(payouts.filter {
            period?.contains(Date(timeIntervalSince1970: Double($0.timestamp))) ?? true
        })
    }
}

struct MonitorEvent: Codable, Identifiable, Sendable {
    let id: String
    let kind: EventKind
    let chain: Chain
    let subject: String
    let date: Date
}
