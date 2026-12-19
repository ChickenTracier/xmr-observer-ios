import Foundation

/// Calendar-aligned chart buckets. Their contents use half-open intervals so an event on
/// a dividing line belongs to the next bucket, just as it does in the analysis engine.
struct ChartBuckets {
    struct Bucket: Identifiable {
        let id: Int
        let anchor: Date
        let interval: DateInterval
    }

    let buckets: [Bucket]
    let hourly: Bool

    init(_ period: DateInterval, calendar: Calendar = .current) {
        hourly = period.duration <= 86_400
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: period.start),
                                          to: calendar.startOfDay(for: period.end)).day ?? 0
        let component: Calendar.Component = hourly ? .hour : days <= 30 ? .day : .weekOfYear
        let stride = component == .weekOfYear ? max(1, days / (7 * 28) + 1) : 1
        var anchor = calendar.dateInterval(of: component, for: period.start)?.start ?? period.start
        var results: [Bucket] = []
        while anchor < period.end,
              let next = calendar.date(byAdding: component, value: stride, to: anchor), next > anchor {
            let start = max(period.start, anchor)
            let end = min(period.end, next)
            if start < end {
                results.append(Bucket(id: results.count, anchor: anchor, interval: DateInterval(start: start, end: end)))
            }
            anchor = next
        }
        buckets = results
    }

    func index(at time: Date) -> Int? {
        buckets.first { time >= $0.interval.start && time < $0.interval.end }?.id
    }
}
