import Foundation

struct WidgetSnapshot: Codable, Sendable {
    let miner: String
    let revenue: String?
    let active: Int?
    let latestPayout: Date?
    let shareFraction: Double?
    let updated: Date?

    static var store: UserDefaults? { Bundle.main.object(forInfoDictionaryKey: "XMRAppGroup").flatMap { ($0 as? String).flatMap(UserDefaults.init(suiteName:)) } }

    static func load() -> Self? {
        store?.data(forKey: "widget-v1").flatMap { try? JSONDecoder().decode(Self.self, from: $0) }
    }

    static func save(_ value: Self?) {
        store?.set(value.flatMap { try? JSONEncoder().encode($0) }, forKey: "widget-v1")
    }
}
