import XCTest
import Foundation
#if SWIFT_PACKAGE
@testable import XMRCore
#else
@testable import XMRObserver
#endif

final class CoreTests: XCTestCase {
    func testNotificationPresetsMatchSupportedCategories() {
        XCTAssertEqual(NotificationPreset.payouts.kinds, [.payout])
        XCTAssertEqual(NotificationPreset.shares.kinds, [.share, .uncle, .orphan])
        XCTAssertEqual(NotificationPreset.payoutsAndShares.kinds, [.payout, .share, .uncle, .orphan])
        XCTAssertEqual(NotificationPreset.all.kinds.count, EventKind.allCases.filter { !$0.isRaffle }.count)
        XCTAssertFalse(NotificationPreset.all.kinds.contains(where: \.isRaffle))
        XCTAssertEqual(NotificationPreset.matching([]), .off)
        XCTAssertNil(NotificationPreset.matching([.payout, .daily]))
        for preset in NotificationPreset.allCases {
            XCTAssertEqual(NotificationPreset.matching(preset.kinds), preset)
        }
    }

    private func payout(_ index: UInt64, _ amount: Int64) -> Payout {
        Payout(mainId: "block", coinbaseId: "coinbase", mainHeight: 100, sideHeight: 200,
               timestamp: 1, coinbaseReward: amount, coinbaseOutputIndex: index, globalOutputIndex: nil)
    }

    func testExactPayoutSumAndAutoDeduplication() throws {
        let rows = [829_891_245, 819_837_777, 553_381_598, 552_783_151].enumerated().map {
            payout(UInt64($0.offset), Int64($0.element))
        }
        let money = try Money.payoutTotal(rows + rows)
        XCTAssertEqual(money, Decimal(2_755_893_771 as Int64))
        XCTAssertEqual(Money.xmr(money), Decimal(string: "0.002755893771"))
        XCTAssertThrowsError(try Money.payoutTotal(rows + [payout(0, 1)]))
    }

    func testPoissonZeroAndElevenDiscoveries() {
        XCTAssertEqual(Statistics.poisson95(0).0, 0)
        XCTAssertEqual(Statistics.poisson95(0).1, 3.688879454, accuracy: 0.0000001)
        let interval = Statistics.poisson95(11)
        XCTAssertEqual(interval.0, 5.49116, accuracy: 0.001)
        XCTAssertEqual(interval.1, 19.68204, accuracy: 0.001)
    }

    func testUnknownAmountCannotDecodeAsZero() throws {
        let data = Data("""
        {"main_id":"block","coinbase_id":"coinbase","main_height":1,"side_height":2,"timestamp":3,"coinbase_output_index":0}
        """.utf8)
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        XCTAssertThrowsError(try decoder.decode(Payout.self, from: data))
    }

    func testRoundedUnclePenaltyAndOrphanWeight() {
        func share(_ inclusion: Int, parent: String?) -> Share {
            Share(mainId: "share", templateId: "template", sideHeight: 2, effectiveHeight: 2, timestamp: 1,
                  difficulty: 147_000_009, inclusion: inclusion, uncleOf: parent, softwareId: nil, softwareVersion: nil)
        }
        XCTAssertEqual(share(1, parent: "parent").weight(penalty: 10), 132_300_009)
        XCTAssertNil(share(1, parent: "parent").weight(penalty: nil))
        XCTAssertEqual(share(0, parent: nil).weight(penalty: 10), 0)
    }

    func testNanoScenarioStatisticsAndSnapshotWeight() throws {
        let end = Date(timeIntervalSince1970: 250_000)
        let period = DateInterval(start: end.addingTimeInterval(-216_000), end: end)
        var feed = Feed()
        feed.indexed = true
        feed.pool = Pool(
            sidechain: .init(height: 2_160, timestamp: 250_000, difficulty: 147_000_000, blockTime: 30,
                             maxWindowSize: 2160, unclePenalty: 10,
                             window: .init(blocks: 2160, weight: 300_000_000_000), effort: nil),
            mainchain: .init(height: 3_000_000, difficulty: 700_000_000_000,
                             nextDifficulty: nil, reward: 600_000_000_000, baseReward: 600_000_000_000,
                             consensus: .init(minerRewardUnlockTime: 60)))
        let activeWeights: [Int64] = [147_586_667, 147_586_667, 147_586_666]
        for i in 0..<11 {
            let id = "share-\(i)"
            let share = Share(mainId: id, templateId: "template-\(i)", sideHeight: Int64(100 + i),
                              effectiveHeight: Int64(100 + i), timestamp: Int64(60_000 + i * 16_000),
                              difficulty: i < 3 ? activeWeights[i] : 147_000_000,
                              inclusion: i == 10 ? 0 : 1, uncleOf: i == 9 ? "parent" : nil,
                              softwareId: nil, softwareVersion: nil)
            feed.shares[id] = share
            if i < 3 { feed.active.insert(id) }
        }
        XCTAssertEqual(feed.active.count, 3)
        XCTAssertEqual(feed.effectiveActiveWeight, 442_760_000)
        let report = try XCTUnwrap(Statistics.compute(feed, period: period,
            inputs: .init(configuredHashrate: 7750, donationPercent: 0, nextSeconds: 3600)))
        XCTAssertEqual(report.discoveries, 11)
        XCTAssertEqual(report.hashrate, 7486.111111, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(report.expected), 11.387755, accuracy: 0.001)
        XCTAssertEqual(report.orphanRate, 1.0 / 11)
        XCTAssertEqual(report.uncleRate, 1.0 / 11)
        XCTAssertTrue(report.approximated)
        XCTAssertNil(report.payoutProbability)

        feed.firstHistory = period.start
        feed.health.lastSuccess = period.end
        let timeline = AnalysisBucket.compute(feed, buckets: ChartBuckets(period),
            inputs: .init(configuredHashrate: 7750, donationPercent: 0, nextSeconds: 3600))
        XCTAssertEqual(timeline.compactMap { $0.statistics?.discoveries }.reduce(0, +), report.discoveries)
        XCTAssertEqual(timeline.compactMap { $0.statistics?.expected }.reduce(0, +), try XCTUnwrap(report.expected), accuracy: 0.001)
        XCTAssertTrue(timeline.allSatisfy { $0.payoutAtomic == nil })
    }

    func testChartBucketsKeepBoundaryEventsAndExactCanonicalPayouts() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let period = DateInterval(start: Date(timeIntervalSince1970: 0), duration: 7200)
        let buckets = ChartBuckets(period, calendar: calendar)
        XCTAssertEqual(buckets.index(at: Date(timeIntervalSince1970: 3600)), 1)
        XCTAssertNil(buckets.index(at: period.end))
        let long = ChartBuckets(DateInterval(start: period.start, duration: 86400 * 365 * 10), calendar: calendar)
        XCTAssertLessThanOrEqual(long.buckets.count, 30)
        XCTAssertEqual(long.buckets.last?.interval.end, period.start.addingTimeInterval(86400 * 365 * 10))

        let first = payout(0, 829_891_245)
        let second = payout(1, 819_837_777)
        let reorg = payout(2, 553_381_598)
        var feed = Feed()
        feed.payouts = [first.id: first, second.id: second, reorg.id: reorg]
        feed.reorged = [reorg.id]
        let trends = AnalysisBucket.compute(feed, buckets: buckets,
            inputs: .init(configuredHashrate: nil, donationPercent: nil, nextSeconds: 3600))
        XCTAssertEqual(trends.map(\.payoutAtomic), [Decimal(1_649_729_022), nil])
        XCTAssertTrue(trends.allSatisfy { $0.statistics == nil })
    }

    func testWalletTotalsRemainExplicitlyPartialAfterProviderFailure() {
        let now = Date.now
        var main = Feed()
        main.health.lastSuccess = now
        let payment = payout(0, 829_891_245)
        main.payouts[payment.id] = payment
        var nano = main
        nano.health.failed = true
        var mini = Feed()
        mini.health.failed = true

        let empty = WalletOverview(feeds: [.mini: mini])
        XCTAssertEqual(empty.coverage(at: now), .unavailable)
        XCTAssertNil(empty.total())

        let partial = WalletOverview(feeds: [.main: main, .mini: mini, .nano: nano])
        XCTAssertEqual(partial.coverage(at: now), .partial)
        XCTAssertEqual(partial.total(), 829_891_245)

        nano.health.failed = false
        mini.health = main.health
        let recovered = WalletOverview(feeds: [.main: main, .mini: mini, .nano: nano])
        XCTAssertEqual(recovered.coverage(at: now), .current)
        XCTAssertEqual(recovered.total(), 829_891_245)
        XCTAssertEqual(recovered.coverage(at: now.addingTimeInterval(1801)), .partial)
    }

    #if !SWIFT_PACKAGE && DEBUG
    func testFirstSyncDoesNotEmitHistoricalNotifications() async throws {
        let sync = ObserverSync(client: UITestScenario())
        let result = try await sync.update(Feed(), base: Chain.main.endpoint, chain: .main,
                                           wallet: "4" + String(repeating: "A", count: 94), now: .now)
        XCTAssertEqual(result.feed.payouts.count, 1)
        XCTAssertTrue(result.events.isEmpty)
    }
    #endif

    func testRaffleJSONAndNewlineLogBecomeRecords() throws {
        let history = try RaffleRecords.parse("""
        {"wins":[{"date":"2026-12-16","round_type":"donor","bonus_hr":12.5}],"count":1}
        """)
        XCTAssertEqual(history.items.count, 2)
        let winner = try XCTUnwrap(history.items.first { $0.group == "wins" })
        XCTAssertTrue(winner.fields.contains(.init(label: "round type", value: "donor")))
        XCTAssertTrue(winner.fields.contains(.init(label: "bonus hr", value: "12.5")))
        let lines = try RaffleRecords.parse("""
        [2026-12-16 12:00:00] Round started
        [2026-12-16 13:00:00] Round finished
        """)
        XCTAssertEqual(lines.items.map(\.group), ["2026-12-16 12:00:00", "2026-12-16 13:00:00"])
        XCTAssertEqual(lines.items.last?.fields.first?.value, "Round finished")
    }

    func testRaffleTabularHistoryDoesNotExposeMalformedJSON() throws {
        let result = try RaffleRecords.parse("date,result\n2026-12-16,\"eligible, selected\"")
        XCTAssertEqual(result.items.first?.fields.last, .init(label: "result", value: "eligible, selected"))
        XCTAssertThrowsError(try RaffleRecords.parse("{invalid json"))
        XCTAssertThrowsError(try RaffleRecords.parse("<html>error</html>"))
        let cached = RaffleHistory(registered: nil, body: "[{\"round\":4}]")
        XCTAssertEqual(cached.records?.items.first?.fields.first?.value, "4")
    }

    func testObserverAliasIsOptionalAndSanitized() throws {
        let miner = try JSONDecoder().decode(ObserverMiner.self, from: Data(#"{"id":1,"alias":"  miner\n  "}"#.utf8))
        XCTAssertEqual(miner.nickname, "miner")
        let unnamed = try JSONDecoder().decode(ObserverMiner.self, from: Data(#"{"id":2}"#.utf8))
        XCTAssertNil(unnamed.nickname)
    }

    func testStaleness() {
        let epoch = Date(timeIntervalSince1970: 100)
        let health = ProviderHealth(lastSuccess: epoch, lastAttempt: epoch, failed: false)
        XCTAssertFalse(health.stale(at: epoch.addingTimeInterval(1799)))
        XCTAssertTrue(health.stale(at: epoch.addingTimeInterval(1801)))
    }
}
