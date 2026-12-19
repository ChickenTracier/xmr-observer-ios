import Foundation

struct AnalysisBucket {
    let index: Int
    let statistics: Statistics?
    let payoutAtomic: Decimal?

    static func compute(_ feed: Feed, buckets: ChartBuckets, inputs: Statistics.Inputs) -> [Self] {
        var payouts: [Int: [Payout]] = [:]
        for payout in feed.payouts.values where !feed.reorged.contains(payout.id) {
            if let index = buckets.index(at: Date(timeIntervalSince1970: Double(payout.timestamp))) {
                payouts[index, default: []].append(payout)
            }
        }
        return buckets.buckets.map { bucket in
            let statistics: Statistics?
            if let earliest = feed.firstHistory, let latest = feed.health.lastSuccess {
                let start = max(earliest, bucket.interval.start)
                let end = min(latest, bucket.interval.end)
                statistics = start < end
                    ? Statistics.compute(feed, period: DateInterval(start: start, end: end), inputs: inputs)
                    : nil
            } else {
                statistics = nil
            }
            let observed = payouts[bucket.id].flatMap { try? Money.payoutTotal($0) }
            return Self(index: bucket.id, statistics: statistics, payoutAtomic: observed)
        }
    }
}
