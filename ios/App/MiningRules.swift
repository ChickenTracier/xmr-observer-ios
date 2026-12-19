import SwiftUI

struct MiningRules: View {
    enum Kind { case pool, raffle }
    let kind: Kind

    private var title: LocalizedStringKey { kind == .pool ? "Pool rules" : "Raffle rules" }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if kind == .pool {
                    flow([("Find a share", "bolt.circle"), ("Hold PPLNS weight", "chart.bar.xaxis"), ("Pool finds a block", "cube")])
                    rule("PPLNS window", "clock", "Shares earn weight while they are in the active sidechain window. The protocol can adjust its length with difficulty and block timing.")
                    rule("How rewards are split", "chart.pie", "When your sidechain finds a Monero block, its block reward is split among eligible wallets according to active share difficulty. A share can receive no payout or several.")
                    rule("Main, Mini and Nano", "point.3.connected.trianglepath.dotted", "Each sidechain has its own shares, window and payouts. A Main share does not give you payout weight on Mini or Nano.")
                    Link("Official P2Pool rules", destination: URL(string: "https://github.com/SChernykh/p2pool#how-pplns-works")!)
                } else {
                    flow([("Register", "person.badge.plus"), ("Keep a live share", "bolt.circle"), ("Random selection", "dice")])
                    rule("Eligibility", "checkmark.seal", "The raffle randomly selects from registered miners. A live share on Main, Mini or Nano qualifies for VIP status.")
                    rule("Timing and skipped selections", "clock.arrow.circlepath", "Rounds last at least 60 minutes and continue until a Main share is found. If a non-VIP selection fails, its fail count increases. The third failure removes the miner from the raffle.")
                    rule("Donor round thresholds", "chart.bar", "Donor, VIP Donor, Whale and Mega rounds require 1, 10, 100 and 1000 kH/s respectively, using both 1-hour and 24-hour donation averages.")
                    rule("When you win", "gift", "The bonus hashrate is applied to your registered address on the supported sidechains. A successful win resets the fail count.")
                    Link("Official XMRvsBeast rules", destination: URL(string: "https://xmrvsbeast.com/p2pool/rules.html")!)
                }
            }
            .frame(maxWidth: 750)
            .padding(16)
            .frame(maxWidth: .infinity)
        }
        .background(Color(uiColor: .systemGroupedBackground))
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
    }

    private func rule(_ title: LocalizedStringKey, _ icon: String, _ explanation: LocalizedStringKey) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(title, systemImage: icon).font(.headline)
            Text(explanation)
                .font(.subheadline).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
        .accessibilityElement(children: .combine)
    }

    private func flow(_ steps: [(LocalizedStringKey, String)]) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) {
                ForEach(steps.indices, id: \.self) { i in
                    if i > 0 { Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary).accessibilityHidden(true) }
                    VStack(spacing: 8) {
                        Image(systemName: steps[i].1).font(.title2).foregroundStyle(Color.accentColor).accessibilityHidden(true)
                        Text(steps[i].0).font(.subheadline.weight(.semibold)).multilineTextAlignment(.center)
                    }
                    .fixedSize(horizontal: true, vertical: false)
                }
            }
            VStack(alignment: .leading, spacing: 12) {
                ForEach(steps.indices, id: \.self) { i in
                    Label(steps[i].0, systemImage: steps[i].1).font(.subheadline.weight(.semibold))
                }
            }
        }
        .frame(maxWidth: .infinity)
        .padding(16)
        .background(Color.accentColor.opacity(0.10), in: RoundedRectangle(cornerRadius: 16))
    }
}
