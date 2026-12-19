#if DEBUG
import Foundation

// Only launched by the UI test bundle. The public providers never receive synthetic addresses.
struct UITestScenario: ObserverSource {
    static var id: UUID? {
        ProcessInfo.processInfo.environment["XMR_UI_TEST_ID"].flatMap(UUID.init(uuidString:))
    }

    func pool(_ base: URL) async throws -> Pool {
        if base.host == Chain.mini.endpoint.host { throw ProviderError.status(503) }
        return Pool(
            sidechain: .init(height: 7_000, timestamp: Int64(Date.now.timeIntervalSince1970),
                             difficulty: 147_000_000, blockTime: 30, maxWindowSize: 2160, unclePenalty: 10,
                             window: .init(blocks: 2160, weight: 300_000_000), effort: nil),
            mainchain: .init(height: 3_000_001, difficulty: 700_000_000_000, nextDifficulty: nil,
                             reward: 600_000_000_000, baseReward: 600_000_000_000,
                             consensus: .init(minerRewardUnlockTime: 60)))
    }

    func miner(_ base: URL, _ wallet: String) async throws -> ObserverMiner? { ObserverMiner(id: 1, alias: "Test miner") }
    func found(_ base: URL) async throws -> [FoundBlock] { [] }
    func shares(_ base: URL, _ wallet: String, orphan: Bool) async throws -> [Share] { [] }
    func window(_ base: URL, _ wallet: String, top: Int64, depth: Int64, includeUncles: Bool) async throws -> [Share] { [] }

    func payouts(_ base: URL, _ wallet: String, since: Int64) async throws -> [Payout] {
        // Main and Nano deliberately report the same payout.
        [Payout(mainId: "synthetic-block", coinbaseId: "synthetic-coinbase", mainHeight: 3_000_000,
                sideHeight: 6_999, timestamp: Int64(Date.now.timeIntervalSince1970) - 60,
                coinbaseReward: wallet.hasSuffix("A") ? 829_891_245 : 553_381_598,
                coinbaseOutputIndex: 0, globalOutputIndex: nil)]
    }

    func mainAt(_ base: URL, height: Int64) async throws -> MainBlock {
        MainBlock(id: "synthetic-block", height: height, timestamp: nil, reward: nil, difficulty: nil)
    }
}
#endif
