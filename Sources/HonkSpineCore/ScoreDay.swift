import Foundation

/// Exactly one server calendar day, with the timestamp used to sample it.
/// The server accepts a fixed, whole-hour UTC offset rather than a region.
public struct ScoreDay: Equatable {
    public let key: String
    public let date: Date
    public let start: Date
    public let offsetHours: Int

    public init?(at date: Date, offsetHours: Int) {
        guard (-23...23).contains(offsetHours) else { return nil }
        self.date = date
        self.offsetHours = offsetHours
        let shift = TimeInterval(offsetHours * 3600)
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(secondsFromGMT: 0)!
        let shifted = date.addingTimeInterval(shift)
        start = utc.startOfDay(for: shifted).addingTimeInterval(-shift)
        let c = utc.dateComponents([.year, .month, .day], from: shifted)
        key = String(format: "%04d-%02d-%02d", c.year!, c.month!, c.day!)
    }
}

/// Store only the last 24 UTC hour buckets and a random key per streak.
/// A server's day can start at any whole hour. A single local daily total
/// would merge yesterday's streak into today's after an offline restart.
/// No frames, coordinates, raw events or per-observation timestamps.
struct RecentActivity: Codable {
    private struct Hour: Codable {
        var parries = 0, critiques = 0
        var seconds: [String: TimeInterval] = [:]
    }
    private var hours: [Int: Hour] = [:]
    private var round = UUID().uuidString
    private var lastHour: Int?

    init() {}

    /// Use the same round when more seconds arrive after a disk flush.
    func newDelta() -> RecentActivity {
        var delta = RecentActivity()
        delta.round = round
        return delta
    }

    mutating func breakStreak() { round = UUID().uuidString }

    /// A locked save always starts with the latest disk ledger. Apply only
    /// the unsaved increments, never add an entire loaded hour a second time.
    func adding(_ delta: RecentActivity, useRound: Bool = true) -> RecentActivity {
        var result = self
        if useRound { result.round = delta.round }
        for (hour, values) in delta.hours {
            result.hours[hour, default: Hour()].parries += values.parries
            result.hours[hour, default: Hour()].critiques += values.critiques
            for (key, elapsed) in values.seconds {
                result.hours[hour, default: Hour()].seconds[key, default: 0] += elapsed
            }
        }
        if let latest = result.hours.keys.max() {
            result.lastHour = latest
            result.hours = result.hours.filter { $0.key >= latest - 23 }
        }
        return result
    }

    private mutating func bucket(_ date: Date) -> Int {
        let hour = Int(floor(date.timeIntervalSince1970 / 3600))
        if lastHour != hour {
            hours = hours.filter { hour - 23 ... hour ~= $0.key }
            lastHour = hour
        }
        return hour
    }

    mutating func addEvent(_ event: PostureEvent, at date: Date) {
        let hour = bucket(date)
        switch event {
        case .critique:
            hours[hour, default: Hour()].critiques += 1
            breakStreak()
        case .perfectParry:
            hours[hour, default: Hour()].parries += 1
        case .recovered: break
        }
    }

    mutating func addGoodTime(from start: Date, until end: Date) {
        var cursor = start
        while cursor < end {
            let hour = bucket(cursor)
            let next = min(end, Date(timeIntervalSince1970: Double(hour + 1) * 3600))
            hours[hour, default: Hour()].seconds[round, default: 0] += next.timeIntervalSince(cursor)
            cursor = next
        }
    }

    func counts(for day: ScoreDay) -> (best: Int, parries: Int, critiques: Int) {
        let first = Int(day.start.timeIntervalSince1970 / 3600)
        let last = Int(floor(day.date.timeIntervalSince1970 / 3600))
        var totals: [String: TimeInterval] = [:]
        var parries = 0, critiques = 0
        for (index, hour) in hours where first...last ~= index {
            parries += hour.parries
            critiques += hour.critiques
            for (round, seconds) in hour.seconds { totals[round, default: 0] += seconds }
        }
        return (Int(totals.values.max() ?? 0), parries, critiques)
    }
}
