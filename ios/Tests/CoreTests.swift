import XCTest
import Foundation
#if SWIFT_PACKAGE
@testable import XMRCore
#else
@testable import XMRObserver
#endif

final class CoreTests: XCTestCase {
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

    func testStaleness() {
        let epoch = Date(timeIntervalSince1970: 100)
        let health = ProviderHealth(lastSuccess: epoch, lastAttempt: epoch, failed: false)
        XCTAssertFalse(health.stale(at: epoch.addingTimeInterval(1799)))
        XCTAssertTrue(health.stale(at: epoch.addingTimeInterval(1801)))
    }
}
