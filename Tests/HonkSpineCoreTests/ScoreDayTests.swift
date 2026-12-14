import Foundation
import Testing
@testable import HonkSpineCore

struct ScoreDayTests {
    private func file() -> URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent(".build/test-data/" + UUID().uuidString + "/stats.json")
    }

    private var newYork: Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "America/New_York")!
        return cal
    }

    private func time(_ iso: String) -> Date { ISO8601DateFormatter().date(from: iso)! }

    @Test func testOfflineQualificationAndEventsSurviveRestartInAnotherScoreDay() throws {
        let url = file()
        let ny = newYork
        let start = time("2026-12-14T17:00:00Z")
        let day = ScoreDay(at: start.addingTimeInterval(700), offsetHours: 8)!
        let first = try GameStatsStore(file: url, calendar: ny)
        first.record(PostureUpdate(.critical, .critique(.tilt)), at: start.addingTimeInterval(-3))
        first.record(PostureUpdate(.good, .perfectParry), at: start.addingTimeInterval(-2))
        for i in 0...51 {
            first.record(PostureUpdate(.good), at: start.addingTimeInterval(Double(i * 6)))
            if i.isMultiple(of: 10) { try first.save() }
        }
        try first.save()
        let before = first.onlineSnapshot(for: day)
        #expect(before.longestStreak >= 300)
        let after = try GameStatsStore(file: url, calendar: ny)
        let restored = after.onlineSnapshot(for: day)
        #expect(restored.todayXP == before.todayXP)
        #expect(restored.longestStreak == before.longestStreak)
        #expect(restored.perfectParries == 1)
        #expect(restored.critiques == 1)
        after.record(PostureUpdate(.good), at: start.addingTimeInterval(400))
        after.record(PostureUpdate(.good), at: start.addingTimeInterval(406))
        after.record(PostureUpdate(.good, .perfectParry), at: start.addingTimeInterval(407))
        try after.save()
        let final = try GameStatsStore(file: url, calendar: ny)
        #expect(final.onlineSnapshot(for: day).perfectParries == 2)
        #expect(final.onlineSnapshot(for: day).longestStreak == before.longestStreak + 6)
        let tomorrow = ScoreDay(at: start.addingTimeInterval(86400), offsetHours: 8)!
        #expect(final.onlineSnapshot(for: tomorrow).longestStreak == 0)
        #expect(final.onlineSnapshot(for: tomorrow).perfectParries == 0)
    }

    @Test func testRejectedPurchaseOrStretchDoesNotEraseUnflushedActivity() throws {
        let url = file()
        let now = time("2026-12-14T17:00:00Z")
        let ledger = try GameStatsStore(file: url, calendar: newYork)
        try ledger.save()
        ledger.awardBonusXP(5, at: now)
        #expect(try !ledger.spendXP(10, at: now))
        try ledger.save()
        #expect(try GameStatsStore(file: url, calendar: newYork).snapshot(at: now).todayXP == 5)
        #expect(try ledger.claimStretchReward(100, at: now))
        ledger.record(PostureUpdate(.good, .perfectParry), at: now)
        #expect(try !ledger.claimStretchReward(100, at: now))
        try ledger.save()
        let loaded = try GameStatsStore(file: url, calendar: newYork)
        #expect(loaded.snapshot(at: now).todayXP == 105)
        #expect(loaded.onlineSnapshot(for: ScoreDay(at: now, offsetHours: 8)!).perfectParries == 1)
    }

    @Test func testNewYorkAndBeijingDayBoundariesPreserveLocalAndOnlineXP() throws {
        let url = file()
        let ledger = try GameStatsStore(file: url, calendar: newYork)
        // In December server midnight is 11:00 in New York.
        let before = time("2026-12-14T15:59:00Z")
        let start = time("2026-12-14T16:00:00Z")
        let localNight = time("2026-12-15T04:59:00Z")
        let localMidnight = time("2026-12-15T05:00:00Z")
        let next = time("2026-12-15T16:00:00Z")
        func score(_ date: Date) -> Int { ledger.onlineSnapshot(for: ScoreDay(at: date, offsetHours: 8)!).todayXP }
        ledger.awardBonusXP(250, at: before)
        #expect(score(before) == 250)
        #expect(score(start) == 0)
        ledger.awardBonusXP(15, at: start)
        ledger.awardBonusXP(100, at: localNight)
        #expect(try ledger.spendXP(10, at: localNight))
        #expect(score(localNight) == 105)
        #expect(ledger.snapshot(at: localNight).todayXP == 355)
        #expect(ledger.snapshot(at: localMidnight).todayXP == 0)
        #expect(score(localMidnight) == 105)
        ledger.awardBonusXP(46, at: localMidnight)
        #expect(score(localMidnight) == 151)
        #expect(score(next) == 0)
        try ledger.save()
        let disk = try Data(contentsOf: url)
        let restored = try GameStatsStore(file: url, calendar: newYork)
        let shifted = try #require(ScoreDay(at: localMidnight, offsetHours: 8))
        #expect(shifted.key == "2026-12-15")
        #expect(shifted.start == start)
        #expect(restored.onlineSnapshot(for: shifted).todayXP == 151)
        #expect(restored.snapshot(at: localMidnight).todayXP == 46)
        #expect(restored.snapshot(at: localMidnight).totalXP == 401)
        #expect(try Data(contentsOf: url) == disk)
    }

    @Test func testFiveMinuteWinAndEventsDoNotCarryOverServerMidnight() throws {
        let ledger = try GameStatsStore(file: file(), calendar: newYork)
        let boundary = time("2026-07-09T16:00:00Z")
        let old = boundary.addingTimeInterval(-328)
        ledger.record(PostureUpdate(.critical, .critique(.tilt)), at: old)
        ledger.record(PostureUpdate(.good, .perfectParry), at: old.addingTimeInterval(1))
        for i in -325...5 {
            ledger.record(PostureUpdate(.good), at: boundary.addingTimeInterval(Double(i)))
        }
        let at = boundary.addingTimeInterval(5)
        let local = ledger.snapshot(at: at)
        let online = ledger.onlineSnapshot(for: ScoreDay(at: at, offsetHours: 8)!)
        #expect(local.longestStreak >= 300 && local.critiques == 1 && local.perfectParries == 1)
        #expect(online.longestStreak == 5 && online.critiques == 0 && online.perfectParries == 0)
        #expect(online.todayXP == 1)
        ledger.record(PostureUpdate(.critical, .critique(.slouch)), at: boundary.addingTimeInterval(6))
        for i in 7...307 { ledger.record(PostureUpdate(.good), at: boundary.addingTimeInterval(Double(i))) }
        let qualified = ledger.onlineSnapshot(for: ScoreDay(at: boundary.addingTimeInterval(307), offsetHours: 8)!)
        #expect(qualified.longestStreak == 300)
        #expect(qualified.critiques == 1)
    }

    @Test func testServerDaySplitAtNonStandardLocalOffsetAndDST() throws {
        var local = Calendar(identifier: .gregorian)
        local.timeZone = TimeZone(identifier: "Asia/Kathmandu")!
        let clock = time("2026-12-14T07:00:00Z")
        let day = try #require(ScoreDay(at: clock, offsetHours: -7))
        let ledger = try GameStatsStore(file: file(), calendar: local)
        ledger.awardBonusXP(90, at: clock.addingTimeInterval(-60))
        ledger.awardBonusXP(7, at: clock)
        #expect(ledger.onlineSnapshot(for: day).todayXP == 7)
        #expect(day.key == "2026-12-14")
        #expect(ScoreDay(at: clock, offsetHours: Int.max) == nil)
        #expect(ScoreDay(at: clock, offsetHours: -24) == nil)

        let ny = try GameStatsStore(file: file(), calendar: newYork)
        // Across the spring jump a local day contains only 23 hours.
        ny.awardBonusXP(20, at: time("2026-03-08T04:59:00Z"))
        ny.awardBonusXP(30, at: time("2026-03-08T06:59:00Z"))
        ny.awardBonusXP(40, at: time("2026-03-08T07:00:00Z"))
        let after = time("2026-03-08T07:01:00Z")
        #expect(ny.onlineSnapshot(for: ScoreDay(at: after, offsetHours: 8)!).todayXP == 90)

        // Both 01:xx hours of the fall rollback count exactly once.
        ny.awardBonusXP(10, at: time("2026-11-01T05:57:00Z"))
        ny.awardBonusXP(15, at: time("2026-11-01T06:02:00Z"))
        let repeated = time("2026-11-01T06:03:00Z")
        #expect(ny.onlineSnapshot(for: ScoreDay(at: repeated, offsetHours: 8)!).todayXP == 25)
    }

    @Test func testLegacyCumulativeSlotsProjectWithoutRewriting() throws {
        let url = file()
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        // 70 XP before 11:00, another 18 XP after 11:00 in New York.
        let slots = (0..<144).map { $0 < 66 ? 70 : 88 }
        let data = try JSONSerialization.data(withJSONObject: [
            "userUUID": UUID().uuidString, "ruleVersion": "v0.1", "totalXP": 88,
            "streak": 0, "remainder": 0, "days": [
                "2026-12-14": ["xp": 88, "longestStreak": 0, "critiques": 0, "slots": slots]
            ]
        ])
        try data.write(to: url)
        let ledger = try GameStatsStore(file: url, calendar: newYork)
        let day = try #require(ScoreDay(at: time("2026-12-14T20:35:00Z"), offsetHours: 8))
        #expect(ledger.onlineSnapshot(for: day).todayXP == 18)
        #expect(try Data(contentsOf: url) == data)
    }
}
