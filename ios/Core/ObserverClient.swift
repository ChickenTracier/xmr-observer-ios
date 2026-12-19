import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

enum ProviderError: Error {
    case status(Int), invalidPayload, oversized, staleTip, conflictingPayout, redirect
}

final class NoRedirect: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

struct ObserverMiner: Decodable, Sendable {
    let id: UInt64
    let alias: String?

    var nickname: String? {
        guard let alias else { return nil }
        let clean = alias.unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) }
        let value = String(String.UnicodeScalarView(clean)).trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? nil : String(value.prefix(64))
    }
}

protocol ObserverSource: Sendable {
    func pool(_ base: URL) async throws -> Pool
    func miner(_ base: URL, _ wallet: String) async throws -> ObserverMiner?
    func found(_ base: URL) async throws -> [FoundBlock]
    func shares(_ base: URL, _ wallet: String, orphan: Bool) async throws -> [Share]
    func window(_ base: URL, _ wallet: String, top: Int64, depth: Int64, includeUncles: Bool) async throws -> [Share]
    func payouts(_ base: URL, _ wallet: String, since: Int64) async throws -> [Payout]
    func mainAt(_ base: URL, height: Int64) async throws -> MainBlock
}

actor ObserverClient: ObserverSource {
    static let shared = ObserverClient()
    private let session: URLSession
    private var next: [String: Date] = [:]
    private let maxResponseBytes = 16 * 1024 * 1024

    init() {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 20
        configuration.timeoutIntervalForResource = 30
        configuration.httpMaximumConnectionsPerHost = 2
        self.session = URLSession(configuration: configuration, delegate: NoRedirect(), delegateQueue: nil)
    }

    private func reserve(_ host: String) async throws {
        let now = Date.now
        let first = max(next[host] ?? now, now)
        next[host] = first.addingTimeInterval(0.5)
        try await Task.sleep(for: .seconds(max(0, first.timeIntervalSince(now))))
    }

    func data(_ url: URL, accepted: Set<Int> = [200]) async throws -> (Data, Int) {
        guard url.scheme == "https", let host = url.host else { throw ProviderError.invalidPayload }
        for attempt in 0..<3 {
            try await reserve(host)
            var delay = Double(1 << attempt) + Double.random(in: 0...0.35)
            do {
                var request = URLRequest(url: url)
                request.setValue("XMR-Observer/1.0", forHTTPHeaderField: "User-Agent")
                #if canImport(FoundationNetworking)
                let (downloaded, response) = try await session.data(for: request)
                #else
                let (bytes, response) = try await session.bytes(for: request)
                #endif
                guard let http = response as? HTTPURLResponse else { throw ProviderError.invalidPayload }
                if accepted.contains(http.statusCode) {
                    guard response.expectedContentLength <= Int64(maxResponseBytes) else { throw ProviderError.oversized }
                    #if canImport(FoundationNetworking)
                    guard downloaded.count <= maxResponseBytes else { throw ProviderError.oversized }
                    return (downloaded, http.statusCode)
                    #else
                    var data = Data()
                    for try await byte in bytes {
                        guard data.count < maxResponseBytes else { throw ProviderError.oversized }
                        data.append(byte)
                    }
                    return (data, http.statusCode)
                    #endif
                }
                if let value = http.value(forHTTPHeaderField: "Retry-After") {
                    let formatter = DateFormatter()
                    formatter.locale = Locale(identifier: "en_US_POSIX")
                    formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss z"
                    delay = max(delay, Double(value) ?? formatter.date(from: value)?.timeIntervalSinceNow ?? 0)
                }
                if http.statusCode == 429 {
                    next[host] = max(next[host] ?? .now, Date.now.addingTimeInterval(delay))
                }
                throw ProviderError.status(http.statusCode)
            } catch let error as ProviderError {
                guard case let .status(status) = error, status == 429 || status >= 500,
                      attempt < 2, delay <= 30 else { throw error }
            } catch {
                try Task.checkCancellation()
                if attempt == 2 { throw error }
            }
            try await Task.sleep(for: .seconds(delay))
        }
        throw ProviderError.invalidPayload
    }

    private func decode<T: Decodable>(_ type: T.Type, _ url: URL) async throws -> T {
        let (data, _) = try await data(url)
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return try decoder.decode(type, from: data)
    }

    func pool(_ base: URL) async throws -> Pool {
        let result = try await decode(Pool.self, base.appending(path: "api/pool_info"))
        guard result.valid else { throw ProviderError.invalidPayload }
        guard Date.now.timeIntervalSince1970 - Double(result.sidechain.timestamp) < 1800 else {
            throw ProviderError.staleTip
        }
        return result
    }

    func miner(_ base: URL, _ wallet: String) async throws -> ObserverMiner? {
        do {
            let miner = try await decode(ObserverMiner.self, base.appending(path: "api/miner_info/\(wallet)"))
            guard miner.id > 0 else { throw ProviderError.invalidPayload }
            return miner
        } catch ProviderError.status(404) { return nil }
    }

    func found(_ base: URL) async throws -> [FoundBlock] {
        try await decode([FoundBlock].self, url(base, "api/found_blocks", ["limit": "100"]))
    }

    func shares(_ base: URL, _ wallet: String, orphan: Bool) async throws -> [Share] {
        var args = ["miner": wallet, "limit": orphan ? "100" : "200", "noMiner": "", "noUncles": ""]
        if orphan { args["inclusion"] = "0" }
        let rows = try await decode([Share].self, url(base, orphan ? "api/side_blocks" : "api/shares", args))
        guard rows.allSatisfy(\.valid) else { throw ProviderError.invalidPayload }
        return rows
    }

    func window(_ base: URL, _ wallet: String, top: Int64, depth: Int64, includeUncles: Bool = false) async throws -> [Share] {
        var args = ["from": String(top), "window": String(depth), "noMiner": "", "noMainStatus": ""]
        if !includeUncles { args["noUncles"] = "" }
        let rows = try await decode([Share].self, url(base, "api/side_blocks_in_window/\(wallet)", args))
        guard rows.allSatisfy(\.valid) else { throw ProviderError.invalidPayload }
        return rows
    }

    func payouts(_ base: URL, _ wallet: String, since: Int64) async throws -> [Payout] {
        let rows = try await decode([Payout].self, url(base, "api/payouts/\(wallet)", ["from_timestamp": String(since)]))
        guard rows.allSatisfy(\.valid) else { throw ProviderError.invalidPayload }
        return rows
    }

    func mainAt(_ base: URL, height: Int64) async throws -> MainBlock {
        let block = try await decode(MainBlock.self, base.appending(path: "api/main_block_by_height/\(height)"))
        guard block.height == height, !block.id.isEmpty else { throw ProviderError.invalidPayload }
        return block
    }

    private func url(_ base: URL, _ path: String, _ args: [String: String]) -> URL {
        base.appending(path: path).appending(queryItems: args.sorted { $0.key < $1.key }.map {
            URLQueryItem(name: $0.key, value: $0.value)
        })
    }
}

struct RaffleStats: Codable, Sendable {
    let timeRemain, players, playersRound, donateMiners, donateWorkers: Int?
    let bonusHr, donateHr: Decimal?
    let winner, roundType, shareEffort, blockReward: String?
}

struct RaffleHistory: Codable, Sendable {
    let registered: Bool?
    let body: String?
    var parsed: RaffleRecords? = nil

    var records: RaffleRecords? {
        parsed ?? body.flatMap { try? RaffleRecords.parse($0) }
    }
}

extension ObserverClient {
    func raffleStats() async throws -> RaffleStats {
        let stats = try await decode(RaffleStats.self, URL(string: "https://xmrvsbeast.com/p2pool/stats")!)
        guard stats.roundType != nil || stats.winner != nil else { throw ProviderError.invalidPayload }
        return stats
    }

    func raffleHistory(_ wallet: String, log: Bool) async throws -> RaffleHistory {
        let base = URL(string: "https://xmrvsbeast.com")!
        let endpoint = log ? "p2pool_bonus_history_log_api.cgi" : "p2pool_bonus_history_api.cgi"
        let (data, code) = try await data(url(base, "cgi-bin/\(endpoint)", ["address": wallet]), accepted: [200, 422])
        guard let body = String(data: data, encoding: .utf8) else { throw ProviderError.invalidPayload }
        if code == 422 {
            guard body.trimmingCharacters(in: .whitespacesAndNewlines) == "ERROR: Wallet Address Not Registered" else {
                throw ProviderError.status(code)
            }
            return RaffleHistory(registered: false, body: nil)
        }
        return RaffleHistory(registered: nil, body: nil, parsed: try RaffleRecords.parse(body))
    }
}
