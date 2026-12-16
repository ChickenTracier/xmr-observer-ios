import Charts
import SwiftUI

struct AnalyticsView: View {
    let profile: MinerProfile?
    let feeds: [Chain: Feed]
    @State private var chain: Chain = .nano
    @State private var range = 7
    @State private var start = Date.now.addingTimeInterval(-7 * 86400)
    @State private var end = Date.now
    @State private var horizon = 1

    var body: some View {
        let period = PeriodPicker.interval(range, start, end)
        let feed = feeds[chain]
        List {
            Section("Analysis period") {
                Picker("Sidechain", selection: $chain) {
                    ForEach(profile?.chain.concrete ?? Chain.auto.concrete) { Text($0.label).tag($0) }
                }
                PeriodPicker(range: $range, start: $start, end: $end)
                Stepper("Share probability horizon · \(horizon) h", value: $horizon, in: 1...168)
            }
            if let feed, let result = Statistics.compute(feed, period: period,
                inputs: .init(configuredHashrate: profile?.hashrate, donationPercent: profile?.donation, nextSeconds: Double(horizon) * 3600)) {
                Section("Share production") {
                    Metric("Discoveries", value: result.discoveries.formatted())
                    Metric("Shares per day", value: number(result.sharesPerDay))
                    Metric("Estimated hashrate", value: number(result.hashrate).map { $0 + " H/s" })
                    Metric("Poisson 95% interval", value: "\(number(result.lower95) ?? "—")–\(number(result.upper95) ?? "—") H/s")
                    Metric("Expected share count", value: number(result.expected))
                    Metric("Personal luck · observed / expected", value: percent(result.observedToExpected))
                    Metric("Probability of a share", value: percent(result.shareProbability))
                    Metric("Mean share effort", value: percent(result.meanEffort))
                    Metric("Median share effort", value: percent(result.medianEffort))
                    Metric("Median interarrival", value: result.medianGap.map {
                        Duration.seconds($0).formatted(.units(allowed: [.hours, .minutes, .seconds], width: .abbreviated, maximumUnitCount: 2))
                    })
                    NavigationLink("Interarrival distribution") { gaps(feed, period) }
                }
                Section("PPLNS and pool") {
                    Metric("Orphan rate", value: percent(result.orphanRate))
                    Metric("Uncle rate", value: percent(result.uncleRate))
                    Metric("Estimated effective weight loss", value: percent(result.weightLoss))
                    Metric("Coverage during sampled time", value: percent(result.coverage))
                    Metric("Modeled payout probability over sampled time", value: percent(result.payoutProbability))
                    Metric("Pool luck · observed / expected", value: percent(result.poolObservedExpected))
                }
                Section("Revenue and cost") {
                    let observed = try? Money.payoutTotal(observedPayouts([feed]).filter { period.contains($0.date) })
                    Metric("Observed revenue", value: xmr(observed))
                    Metric("Expected gross revenue", value: xmr(result.expectedAtomic))
                    Metric("Variance per payout (XMR²)", value: result.revenueVariance.map {
                        ($0 / Money.scale / Money.scale).formatted(.number.precision(.fractionLength(0...18)))
                    })
                    let cost = electricity(profile, period: period)
                    Metric("Estimated electricity cost", value: cost?.formatted())
                    let price = profile?.xmrPriceText.flatMap { Decimal(string: $0, locale: Locale(identifier: "en_US_POSIX")) }
                    if let price, let observed, let cost {
                        Metric("Observed revenue less electricity", value: (Money.xmr(observed) * price - cost).formatted())
                    }
                }
                Section("Report notes") {
                    if result.approximated {
                        Text("Latest difficulty and reward fill gaps between snapshots. Estimates may change as history accumulates.")
                    }
                    if result.discoveries < 20 { Text("The sample is small. Short-term variance is normal.") }
                    if result.coverage == nil { Text("More PPLNS samples are needed to estimate coverage.") }
                    if period.start < (feed.firstHistory ?? .now) { Text("The selected period extends before cached history.") }
                    Metric("Configured XMRig donation time", value: profile?.donation.map { ($0 / 100).formatted(.percent) })
                    Text("Bonus hashrate is unmeasured. Raffle output is shown separately.")
                }
                .font(.footnote)
            } else {
                ContentUnavailableView("Analysis unavailable", systemImage: "chart.bar.xaxis", description: Text("Synchronize an indexed miner and choose a period."))
            }
        }
        .onChange(of: profile?.id, initial: true) { _, _ in
            if let profile, !profile.chain.concrete.contains(chain) { chain = profile.chain.concrete.first ?? .nano }
        }
    }

    private func number(_ value: Double?) -> String? { value?.formatted(.number.precision(.fractionLength(0...2))) }
    private func percent(_ value: Double?) -> String? { value?.formatted(.percent.precision(.fractionLength(1))) }

    private func electricity(_ profile: MinerProfile?, period: DateInterval) -> Decimal? {
        guard let cost = profile?.costText.flatMap({ Decimal(string: $0, locale: Locale(identifier: "en_US_POSIX")) }),
              let watts = profile?.watts else { return nil }
        return cost * Decimal(watts) / 1000 * Decimal(period.duration / 3600)
    }

    private func gaps(_ feed: Feed, _ period: DateInterval) -> some View {
        let times = feed.shares.values.map(\.timestamp).filter {
            period.contains(Date(timeIntervalSince1970: Double($0)))
        }.sorted()
        let gaps = Array(zip(times, times.dropFirst()).enumerated()).map {
            Gap(id: $0.offset, minutes: Double($0.element.1 - $0.element.0) / 60)
        }
        return List {
            Chart(gaps) { gap in
                BarMark(x: .value("Interval index", gap.id), y: .value("Minutes between shares", gap.minutes))
            }
            .frame(minHeight: 220)
            .accessibilityLabel("Minutes between shares")
        }.navigationTitle("Interarrival distribution")
    }

    private struct Gap: Identifiable { let id: Int; let minutes: Double }
}
