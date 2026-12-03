import Darwin
import Foundation

public struct DailyRecord: Codable {
    public var xp = 0, longestStreak = 0, critiques = 0
    public var perfectParries: Int? = nil
    public var slots = Array(repeating: 0, count: 144)
    public var minuteXP: [Int: Int]? = nil
}

public final class GameStatsStore {
    private struct Ledger: Codable {
        var userUUID = UUID()
        var ruleVersion = "v0.1"
        var days: [String: DailyRecord] = [:]
        var totalXP = 0
        var streak = 0.0, remainder = 0.0
        var dailyStreak: Double?
        var streakDay: String?
        var lastSeen: Date?
        var lastStretchRewardAt: Date?
    }
    private struct PendingDayDelta {
        var xp = 0, critiques = 0, parries = 0, longestStreak = 0
        var minuteXP: [Int: Int] = [:]
    }
    private let file: URL
    private let calendar: Calendar
    private var ledger: Ledger
    private var previousDate: Date?, previousState: PostureState?
    private var frozenAt: Date?
    private var dirty = false
    private var pendingTotalXP = 0
    private var pendingDays: [String: PendingDayDelta] = [:]

    public init(file: URL, calendar: Calendar = .current) throws {
        self.file = file
        self.calendar = calendar
        if FileManager.default.fileExists(atPath: file.path) {
            ledger = try Self.decodeLedger(from: file)
            frozenAt = ledger.lastSeen
        } else { ledger = Ledger() }
    }

    private static func decodeLedger(from url: URL) throws -> Ledger {
        let decoded = try JSONDecoder().decode(Ledger.self, from: Data(contentsOf: url))
        guard decoded.ruleVersion == "v0.1", decoded.days.values.allSatisfy({ $0.slots.count == 144 }) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        return decoded
    }

    public var userUUID: UUID { ledger.userUUID }

    public static func xpNeededForNextLevel(_ level: Int) -> Int {
        Int(floor(300 * pow(Double(max(1, level)), 1.35)))
    }

    private func day(_ date: Date) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year!, c.month!, c.day!)
    }

    private func slot(_ date: Date) -> Int {
        calendar.component(.hour, from: date) * 6 + calendar.component(.minute, from: date) / 10
    }

    private func minuteOfDay(_ date: Date) -> Int {
        calendar.component(.hour, from: date) * 60 + calendar.component(.minute, from: date)
    }

    public func record(_ update: PostureUpdate, at date: Date) {
        let elapsed = previousDate.map { date.timeIntervalSince($0) } ?? 0
        if elapsed > 1200 || frozenAt.map({ date.timeIntervalSince($0) > 1200 }) == true {
            ledger.streak = 0; ledger.dailyStreak = 0
        }
        if update.state == .good, previousState == .good, update.event == nil,
           let previousDate, elapsed > 0, elapsed <= 8 {
            accrue(from: previousDate, until: date)
        }
        if case .critique = update.event {
            ledger.streak = 0; ledger.dailyStreak = 0
            let key = day(date)
            ledger.days[key, default: DailyRecord()].critiques += 1
            pendingDays[key, default: PendingDayDelta()].critiques += 1
            dirty = true
        }
        if case .perfectParry = update.event {
            let key = day(date)
            var rec = ledger.days[key] ?? DailyRecord()
            rec.perfectParries = (rec.perfectParries ?? 0) + 1
            ledger.days[key] = rec
            pendingDays[key, default: PendingDayDelta()].parries += 1
            dirty = true
        }
        switch update.state {
        case .good, .grace, .warning, .critical: frozenAt = nil
        default: frozenAt = frozenAt ?? date
        }
        if ledger.days[day(date)] == nil { ledger.days[day(date)] = DailyRecord() }
        ledger.lastSeen = frozenAt ?? date
        previousDate = date
        previousState = update.state
    }

    private func ensureMinuteMap(_ record: inout DailyRecord) {
        guard record.minuteXP == nil else { return }
        var map: [Int: Int] = [:]
        var prev = 0
        for idx in 0..<min(144, record.slots.count) {
            let cur = record.slots[idx]
            let diff = cur - prev
            if diff > 0 { map[idx * 10] = diff }
            prev = max(prev, cur)
        }
        record.minuteXP = map
    }

    private func accrue(from start: Date, until end: Date) {
        let seconds = end.timeIntervalSince(start)
        var tick = 6 - ledger.remainder
        while tick <= seconds {
            let time = start.addingTimeInterval(tick)
            let key = day(time)
            let minute = minuteOfDay(time)
            var record = ledger.days[key] ?? DailyRecord()
            ensureMinuteMap(&record)
            record.xp += 1
            // Carry each earned point through all later 10-minute slots for schema compatibility.
            for index in slot(time)..<144 { record.slots[index] += 1 }
            var byMinute = record.minuteXP ?? [:]
            byMinute[minute, default: 0] += 1
            record.minuteXP = byMinute
            ledger.days[key] = record
            ledger.totalXP += 1
            pendingTotalXP += 1
            pendingDays[key, default: PendingDayDelta()].xp += 1
            pendingDays[key, default: PendingDayDelta()].minuteXP[minute, default: 0] += 1
            dirty = true
            tick += 6
        }
        ledger.remainder = (ledger.remainder + seconds).truncatingRemainder(dividingBy: 6)
        let midnight = calendar.startOfDay(for: end)
        if start < midnight {
            addDailySeconds(midnight.timeIntervalSince(start), at: start)
        }
        ledger.streak += seconds
        addDailySeconds(end.timeIntervalSince(max(start, midnight)), at: end)
    }

    private func addDailySeconds(_ seconds: Double, at date: Date) {
        let key = day(date)
        let streak = (ledger.streakDay == key ? ledger.dailyStreak ?? 0 : 0) + seconds
        ledger.streakDay = key
        ledger.dailyStreak = streak
        let best = max(ledger.days[key]?.longestStreak ?? 0, Int(streak))
        ledger.days[key, default: DailyRecord()].longestStreak = best
        pendingDays[key, default: PendingDayDelta()].longestStreak = max(pendingDays[key]?.longestStreak ?? 0, best)
        if seconds > 0 { dirty = true }
    }

    private func cumulativeXP(in record: DailyRecord, at date: Date) -> Int {
        if let byMinute = record.minuteXP {
            let cutoff = minuteOfDay(date)
            return byMinute.reduce(0) { $0 + ($1.key <= cutoff ? $1.value : 0) }
        }
        let s = slot(date)
        return s > 0 ? record.slots[s - 1] : 0
    }

    private func withFileLock<T>(_ body: () throws -> T) throws -> T {
        let dir = file.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let lockPath = dir.appendingPathComponent(".stats.lock").path
        let fd = open(lockPath, O_CREAT | O_RDWR, 0o644)
        guard fd >= 0 else { throw CocoaError(.fileWriteUnknown) }
        defer { flock(fd, LOCK_UN); close(fd) }
        guard flock(fd, LOCK_EX) == 0 else { throw CocoaError(.fileWriteUnknown) }
        return try body()
    }

    private func mergePendingInto(_ disk: inout Ledger) {
        disk.totalXP = max(0, disk.totalXP + pendingTotalXP)
        for (key, delta) in pendingDays {
            var rec = disk.days[key] ?? DailyRecord()
            ensureMinuteMap(&rec)
            rec.xp = max(0, rec.xp + delta.xp)
            rec.critiques += delta.critiques
            if delta.parries > 0 { rec.perfectParries = (rec.perfectParries ?? 0) + delta.parries }
            rec.longestStreak = max(rec.longestStreak, delta.longestStreak)
            var byMinute = rec.minuteXP ?? [:]
            for (minute, pts) in delta.minuteXP {
                byMinute[minute, default: 0] += pts
                for index in (minute / 10)..<144 { rec.slots[index] = max(0, rec.slots[index] + pts) }
            }
            rec.minuteXP = byMinute
            disk.days[key] = rec
        }
        if let localSeen = ledger.lastSeen, disk.lastSeen.map({ localSeen > $0 }) ?? true {
            disk.streak = ledger.streak
            disk.remainder = ledger.remainder
            disk.dailyStreak = ledger.dailyStreak
            disk.streakDay = ledger.streakDay
            disk.lastSeen = localSeen
        }
        if let localStretch = ledger.lastStretchRewardAt, disk.lastStretchRewardAt.map({ localStretch > $0 }) ?? true {
            disk.lastStretchRewardAt = localStretch
        }
    }

    public func awardBonusXP(_ amount: Int, at date: Date) {
        guard amount > 0 else { return }
        let key = day(date)
        let minute = minuteOfDay(date)
        var rec = ledger.days[key] ?? DailyRecord()
        ensureMinuteMap(&rec)
        rec.xp += amount
        for index in slot(date)..<144 { rec.slots[index] += amount }
        var byMinute = rec.minuteXP ?? [:]
        byMinute[minute, default: 0] += amount
        rec.minuteXP = byMinute
        ledger.days[key] = rec
        ledger.totalXP += amount
        pendingTotalXP += amount
        pendingDays[key, default: PendingDayDelta()].xp += amount
        pendingDays[key, default: PendingDayDelta()].minuteXP[minute, default: 0] += amount
        dirty = true
    }

    /// Atomically checks persisted 30m stretch cooldown and awards bonus XP in one locked transaction.
    @discardableResult
    public func claimStretchReward(_ amount: Int, cooldown: TimeInterval = 1800, at date: Date) throws -> Bool {
        guard amount > 0 else { return false }
        return try withFileLock {
            var disk = FileManager.default.fileExists(atPath: file.path) ? try Self.decodeLedger(from: file) : ledger
            if FileManager.default.fileExists(atPath: file.path) && dirty { mergePendingInto(&disk) }
            if let last = disk.lastStretchRewardAt, date.timeIntervalSince(last) < cooldown {
                ledger = disk
                pendingTotalXP = 0; pendingDays.removeAll(); dirty = false
                return false
            }
            let key = day(date)
            let minute = minuteOfDay(date)
            var rec = disk.days[key] ?? DailyRecord()
            ensureMinuteMap(&rec)
            rec.xp += amount
            for index in slot(date)..<144 { rec.slots[index] += amount }
            var byMinute = rec.minuteXP ?? [:]
            byMinute[minute, default: 0] += amount
            rec.minuteXP = byMinute
            disk.days[key] = rec
            disk.totalXP += amount
            disk.lastStretchRewardAt = date
            try JSONEncoder().encode(disk).write(to: file, options: .atomic)
            ledger = disk
            pendingTotalXP = 0; pendingDays.removeAll(); dirty = false
            return true
        }
    }

    /// Atomically verifies latest persisted balance and deducts XP under file lock (prevents double-spend).
    @discardableResult
    public func spendXP(_ amount: Int, at date: Date) throws -> Bool {
        guard amount > 0 else { return false }
        return try withFileLock {
            var disk = FileManager.default.fileExists(atPath: file.path) ? try Self.decodeLedger(from: file) : ledger
            if FileManager.default.fileExists(atPath: file.path) && dirty { mergePendingInto(&disk) }
            guard disk.totalXP >= amount else {
                ledger = disk
                pendingTotalXP = 0; pendingDays.removeAll(); dirty = false
                return false
            }
            let key = day(date)
            let minute = minuteOfDay(date)
            var rec = disk.days[key] ?? DailyRecord()
            ensureMinuteMap(&rec)
            let dayDeduct = min(rec.xp, amount)
            if dayDeduct > 0 {
                rec.xp -= dayDeduct
                for index in slot(date)..<144 { rec.slots[index] = max(0, rec.slots[index] - dayDeduct) }
                var byMinute = rec.minuteXP ?? [:]
                byMinute[minute, default: 0] -= dayDeduct
                rec.minuteXP = byMinute
            }
            disk.days[key] = rec
            disk.totalXP -= amount
            try JSONEncoder().encode(disk).write(to: file, options: .atomic)
            ledger = disk
            pendingTotalXP = 0; pendingDays.removeAll(); dirty = false
            return true
        }
    }

    public func snapshot(at date: Date) -> GameSnapshot {
        let today = ledger.days[day(date)] ?? DailyRecord()
        let yesterday = calendar.date(byAdding: .day, value: -1, to: date).flatMap { ledger.days[day($0)] }
        var level = 1, remaining = ledger.totalXP
        while remaining >= Self.xpNeededForNextLevel(level) {
            remaining -= Self.xpNeededForNextLevel(level)
            level += 1
        }
        return GameSnapshot(totalXP: ledger.totalXP, level: level, todayXP: today.xp,
                            longestStreak: today.longestStreak, critiques: today.critiques,
                            perfectParries: today.perfectParries ?? 0, streak: ledger.streak,
                            deltaVsYesterdayAtSameTime: yesterday.map { today.xp - cumulativeXP(in: $0, at: date) })
    }

    public func save() throws {
        try withFileLock {
            if FileManager.default.fileExists(atPath: file.path) {
                if !dirty {
                    if let disk = try? Self.decodeLedger(from: file) { ledger = disk }
                    return
                }
                var disk = try Self.decodeLedger(from: file)
                mergePendingInto(&disk)
                ledger = disk
            } else if !dirty && ledger.days.isEmpty && ledger.totalXP == 0 {
                try JSONEncoder().encode(ledger).write(to: file, options: .atomic)
                return
            }
            try JSONEncoder().encode(ledger).write(to: file, options: .atomic)
            pendingTotalXP = 0
            pendingDays.removeAll()
            dirty = false
        }
    }
}
