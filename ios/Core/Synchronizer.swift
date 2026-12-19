import Foundation

struct SyncResult: Sendable {
    let feed: Feed
    let events: [MonitorEvent]
}

struct ObserverSync: Sendable {
    let client: any ObserverSource

    func update(_ original: Feed, base: URL, chain: Chain, wallet: String, now: Date) async throws -> SyncResult {
        var feed = original
        var events: [MonitorEvent] = []
        let previous = original.health.lastSuccess
        func emit(_ kind: EventKind, _ key: String, _ subject: String, _ when: Date) {
            guard previous != nil else { return }
            let source = kind == .payout || kind == .payoutReorg ? "" : "\(chain.rawValue):"
            events.append(MonitorEvent(id: "\(source)\(kind.rawValue):\(key)", kind: kind, chain: chain, subject: subject, date: when))
        }
        func isNew(_ timestamp: Int64) -> Bool {
            previous.map { Double(timestamp) >= $0.timeIntervalSince1970 - 600 } ?? false
        }

        do {
            async let poolRequest = client.pool(base)
            async let foundRequest = client.found(base)
            async let minerRequest = client.miner(base, wallet)
            let (pool, found, miner) = try await (poolRequest, foundRequest, minerRequest)
            let indexed = miner != nil
            let top = pool.sidechain.height
            let depth = pool.sidechain.window.blocks
            if indexed {
                let initial = now.addingTimeInterval(-90 * 86400)
                let floor = original.indexed == true ? previous?.addingTimeInterval(-86400) ?? initial : initial
                let since = max(1, Int64(floor.timeIntervalSince1970))
                async let current = client.window(base, wallet, top: top, depth: depth, includeUncles: true)
                async let recent = client.shares(base, wallet, orphan: false)
                async let orphaned = client.shares(base, wallet, orphan: true)
                async let payments = client.payouts(base, wallet, since: since)
                let (window, normal, orphans, payouts) = try await (current, recent, orphaned, payments)

                // Descend through bounded, adjacent height ranges to backfill older history.
                let maximum = pool.sidechain.maxWindowSize * 28
                let anchor = min(top, feed.earliestHeight ?? top)
                let historyFloor = max(1, top - 90 * 86400 / pool.sidechain.blockTime)
                let pageDepth = min(maximum, max(0, anchor - historyFloor))
                var past: [Share] = []
                if pageDepth > 0 {
                    past = try await client.window(base, wallet, top: anchor, depth: pageDepth, includeUncles: false)
                    feed.earliestHeight = anchor - pageDepth
                }
                // A separate catch-up page closes gaps after an extended time offline.
                if let old = original.pool?.sidechain.height, top - old > depth {
                    let gapDepth = min(top - old, maximum)
                    past += try await client.window(base, wallet, top: top, depth: gapDepth, includeUncles: false)
                }

                var incoming: [String: Share] = [:]
                for share in past + normal + orphans + window { incoming[share.id] = share }
                for share in incoming.values {
                    let old = feed.shares.updateValue(share, forKey: share.id)
                    if let old, old.inclusion != share.inclusion || old.kind != share.kind {
                        emit(.canonical, "\(share.id):\(share.inclusion):\(top)", share.id, now)
                    } else if old == nil && isNew(share.timestamp) {
                        let kind: EventKind? = switch share.kind {
                        case .normal: .share
                        case .uncle: .uncle
                        case .orphan: .orphan
                        case .unknown: nil
                        }
                        if let kind { emit(kind, share.id, share.id, Date(timeIntervalSince1970: Double(share.timestamp))) }
                    }
                }
                feed.active = Set(window.filter { $0.inclusion == 1 && $0.sideHeight > top - depth }.map(\.id))
                for id in feed.active.subtracting(original.active) { emit(.entered, "\(id):\(top)", id, now) }
                for id in original.active.subtracting(feed.active) { emit(.expired, "\(id):\(top)", id, now) }

                let ids = Set(payouts.map(\.id))
                let missing = feed.payouts.values.filter {
                    $0.timestamp > since && !ids.contains($0.id) && !feed.reorged.contains($0.id)
                }.sorted { $0.mainHeight > $1.mainHeight }
                for payout in missing.prefix(5) {
                    if let replacement = try? await client.mainAt(base, height: payout.mainHeight), replacement.id != payout.mainId {
                        feed.reorged.insert(payout.id)
                        feed.mature.remove(payout.id)
                        emit(.payoutReorg, "\(payout.id):\(payout.mainId)", payout.id, now)
                    }
                    try Task.checkCancellation()
                }
                _ = try Money.payoutTotal(payouts)
                for payout in payouts {
                    let prior = feed.payouts.updateValue(payout, forKey: payout.id)
                    let reinstated = feed.reorged.remove(payout.id) != nil
                    if (prior == nil && isNew(payout.timestamp)) || reinstated {
                        emit(.payout, "\(payout.id):\(payout.mainId)", payout.id, Date(timeIntervalSince1970: Double(payout.timestamp)))
                    }
                    if let depth = pool.mainchain.consensus?.minerRewardUnlockTime, depth > 0,
                       pool.mainchain.height - payout.mainHeight >= depth {
                        let first = feed.mature.insert(payout.id).inserted
                        if first && prior != nil { emit(.mature, "\(payout.id):\(payout.mainId)", payout.id, now) }
                    } else {
                        feed.mature.remove(payout.id)
                    }
                }
                feed.firstHistory = feed.firstHistory ?? initial
            } else {
                // Keep cached history even when a provider temporarily stops indexing a known miner.
                guard original.indexed != true else { throw ProviderError.invalidPayload }
                feed.active = []
            }
            for block in found where !original.blocks.contains(where: { $0.id == block.id }) {
                if let timestamp = block.mainBlock.timestamp, isNew(timestamp) {
                    emit(.poolBlock, block.id, block.id, Date(timeIntervalSince1970: Double(timestamp)))
                }
            }
            feed.pool = pool
            feed.blocks = found
            feed.indexed = indexed
            feed.alias = miner?.nickname
            feed.health = ProviderHealth(lastSuccess: now, lastAttempt: now, failed: false)
            if original.health.failed { emit(.recovered, String(Int64(now.timeIntervalSince1970)), base.host ?? "", now) }
            if feed.observations.last.map({ now.timeIntervalSince($0.at) >= 300 }) ?? true {
                feed.observations.append(.init(at: now, pool: pool, rewardShare: feed.rewardShare))
                feed.observations.removeAll { now.timeIntervalSince($0.at) > 92 * 86400 }
            }
            return SyncResult(feed: feed, events: events)
        } catch {
            try Task.checkCancellation()
            feed = original
            feed.health.lastAttempt = now
            feed.health.failed = true
            if !original.health.failed { emit(.unavailable, String(Int64(now.timeIntervalSince1970)), base.host ?? "", now) }
            return SyncResult(feed: feed, events: events.filter { $0.kind == .unavailable })
        }
    }
}
