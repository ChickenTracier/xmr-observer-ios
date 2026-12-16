import Foundation

struct Statistics: Sendable {
    let discoveries: Int
    let sharesPerDay, hashrate, lower95, upper95: Double
    let expected, observedToExpected, shareProbability, payoutProbability: Double?
    let orphanRate, uncleRate, weightLoss, coverage, meanEffort, medianEffort: Double?
    let medianGap: Double?
    let expectedAtomic, revenueVariance: Decimal?
    let poolObservedExpected: Double?
    let approximated: Bool

    struct Inputs: Sendable {
        let configuredHashrate: Double?
        let donationPercent: Double?
        let nextSeconds: Double
    }

    static func compute(_ feed: Feed, period: DateInterval, inputs: Inputs) -> Self? {
        guard let pool = feed.pool, feed.indexed == true, period.duration > 0,
              period.duration.isFinite, inputs.nextSeconds.isFinite, inputs.nextSeconds >= 0 else { return nil }
        let rows = feed.shares.values.filter {
            let at = Date(timeIntervalSince1970: Double($0.timestamp))
            return at >= period.start && at < period.end && $0.kind != .unknown
        }.sorted { $0.timestamp < $1.timestamp }
        let n = Double(rows.count)
        let snapshots = feed.observations.sorted { $0.at < $1.at }
        let offsets = [period.start] + snapshots.map(\.at).filter { $0 > period.start && $0 < period.end } + [period.end]
        var exposure = 0.0
        var poolExpected = 0.0
        var coverageSeconds = 0.0
        var observedSeconds = 0.0
        var payLambda = 0.0
        var expectedRevenue = Decimal.zero
        var hasRewardInputs = false
        var approximated = false

        let configured = inputs.configuredHashrate.flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
        let donation = inputs.donationPercent.flatMap { $0.isFinite && (0...100).contains($0) ? $0 : nil }
        let productive = configured.map { $0 * (1 - (donation ?? 0) / 100) }
        var index = -1
        for (start,end) in zip(offsets,offsets.dropFirst()) {
            while index + 1 < snapshots.count && snapshots[index + 1].at <= start { index += 1 }
            let sample = index >= 0 ? snapshots[index] : nil
            let actual = sample.map { end.timeIntervalSince($0.at) <= 1800 } ?? false
            let samplePool = actual ? (sample?.pool ?? pool) : pool
            let seconds = end.timeIntervalSince(start)
            approximated = approximated || !actual
            exposure += seconds / Double(samplePool.sidechain.difficulty)
            let blocks = seconds * samplePool.sidechain.estimatedHashrate / Double(samplePool.mainchain.difficulty)
            poolExpected += blocks
            if actual, let fraction = sample?.rewardShare {
                observedSeconds += seconds
                if fraction > 0 { coverageSeconds += seconds; payLambda += blocks }
            }
            if let productive, let reward = samplePool.mainchain.baseReward, reward > 0 {
                expectedRevenue += Decimal(seconds * productive / Double(samplePool.mainchain.difficulty)) * Decimal(reward)
                hasRewardInputs = true
            }
        }
        guard exposure > 0 else { return nil }
        let bounds = poisson95(rows.count)
        let expected = productive.map { $0 * exposure }
        let rate = productive.map { $0 / Double(pool.sidechain.difficulty) }
        let gaps = zip(rows, rows.dropFirst()).map { Double($1.timestamp - $0.timestamp) }
        let efforts = rate.map { rate in gaps.map { $0 * rate } } ?? []
        let gross = rows.reduce(Decimal.zero) { $0 + Decimal($1.difficulty) }
        let weights = rows.compactMap { $0.weight(penalty: pool.sidechain.unclePenalty) }
        let loss = gross > 0 && weights.count == rows.count
            ? NSDecimalNumber(decimal: (gross - weights.reduce(0, +)) / gross).doubleValue : nil
        let blocks = feed.blocks.filter {
            guard let t = $0.mainBlock.timestamp else { return false }
            let at = Date(timeIntervalSince1970: Double(t))
            return at >= period.start && at < period.end
        }
        let discovered = blocks.count
        let wholeBlockHistory = feed.blocks.count < 100 || feed.blocks.last?.mainBlock.timestamp.map {
            Double($0) <= period.start.timeIntervalSince1970
        } == true
        let rewards = feed.payouts.values.filter {
            !feed.reorged.contains($0.id) && Double($0.timestamp) >= period.start.timeIntervalSince1970 &&
            Double($0.timestamp) < period.end.timeIntervalSince1970
        }.map { Decimal($0.coinbaseReward) }
        var variance: Decimal?
        if rewards.count > 1 {
            let mean = rewards.reduce(0,+) / Decimal(rewards.count)
            variance = rewards.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / Decimal(rewards.count - 1)
        }
        return Self(
            discoveries: rows.count, sharesPerDay: n * 86400 / period.duration,
            hashrate: n / exposure, lower95: bounds.0 / exposure, upper95: bounds.1 / exposure,
            expected: expected, observedToExpected: expected.flatMap { $0 > 0 ? n / $0 : nil },
            shareProbability: rate.map { -expm1(-$0 * inputs.nextSeconds) },
            payoutProbability: observedSeconds > 0 ? -expm1(-payLambda) : nil,
            orphanRate: n > 0 ? Double(rows.filter { $0.kind == .orphan }.count) / n : nil,
            uncleRate: n > 0 ? Double(rows.filter { $0.kind == .uncle }.count) / n : nil,
            weightLoss: loss, coverage: observedSeconds > 0 ? coverageSeconds / observedSeconds : nil,
            meanEffort: efforts.isEmpty ? nil : efforts.reduce(0,+) / Double(efforts.count),
            medianEffort: median(efforts), medianGap: median(gaps),
            expectedAtomic: hasRewardInputs ? Money.floor(expectedRevenue) : nil, revenueVariance: variance,
            poolObservedExpected: poolExpected > 0 && wholeBlockHistory ? Double(discovered) / poolExpected : nil,
            approximated: approximated
        )
    }

    private static func median(_ values: [Double]) -> Double? {
        guard !values.isEmpty else { return nil }
        let sorted = values.sorted()
        return (sorted[(sorted.count - 1) / 2] + sorted[sorted.count / 2]) / 2
    }

    static func poisson95(_ count: Int) -> (Double, Double) {
        func root(_ k: Int, _ p: Double) -> Double {
            var lo = 0.0
            var hi = max(20, 2 * Double(k) + 20)
            for _ in 0..<55 {
                let x = (lo + hi) / 2
                var cdf = 0.0
                for i in 0...k { cdf += exp(Double(i) * log(x) - x - lgamma(Double(i + 1))) }
                if cdf > p { lo = x } else { hi = x }
            }
            return (lo + hi) / 2
        }
        return (count == 0 ? 0 : root(count - 1, 0.975), root(count, 0.025))
    }
}
