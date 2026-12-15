import Foundation
import Testing
@testable import HonkSpineCore

struct HonkSpineCoreTests {
    private func frame(eye: Double = 0.65, ipd: Double = 0.10, mid: Double = 0.55, roll: Double = 0,
                       yaw: Double = 0, confidence: Double = 1, light: Double = 100) -> PostureMetrics {
        PostureMetrics(eyeCenterY: eye, ipd: ipd, faceMidY: mid, faceHeight: 0.35,
                       rollDeg: roll, yawDeg: yaw, confidence: confidence, lumaMean: light)
    }
    private var baseline: CalibrationBaseline { CalibrationMath.baseline([frame()])! }

    @Test func testActionableRemindersKeepTheSavedMode() {
        let reasons: [CritiqueReason] = [.slouch, .tilt, .forward, .unevenShoulders, .hunchedNeck]
        #expect(Set(reasons.map { $0.guidance.title }).count == 5)
        #expect(Set(reasons.map { $0.strongCue }).count == 5)
        #expect(reasons.allSatisfy { $0.strongCue.count <= 5 })
        #expect(reasons.allSatisfy { $0.guidance.title.count <= 6 && $0.guidance.detail.count <= 18 })
        #expect(AlertIntensity(rawValue: "fullscreen")?.label == "全屏提醒")
        #expect(AlertIntensity(rawValue: "corner")?.label == "角落提醒")
    }

    @Test func testFirstUprightFrameSignalsRecoveryWithoutCompletingEarly() {
        var machine = PostureStateMachine()
        func step(_ t: Double, _ roll: Double) -> PostureUpdate {
            machine.step(at: t, metrics: frame(roll: roll), baseline: baseline, idleSeconds: 0)
        }
        _ = step(0, 20)
        #expect(step(25, 20).event == .critique(.tilt))
        #expect(!machine.isRecovering)
        #expect(step(26, 0).state == .critical)
        #expect(machine.isRecovering && machine.recoveryProgress == 0)
        #expect(step(27, 20).event == nil)
        #expect(!machine.isRecovering && machine.recoveryProgress == 0)
        _ = step(28, 0)
        #expect(step(29.99, 0).state == .critical)
        #expect(machine.isRecovering && machine.recoveryProgress < 1)
        #expect(step(30, 0).event == .recovered)
        #expect(!machine.isRecovering)
    }

    @Test func testMedianAndSingleFrameCalibration() {
        #expect(CalibrationMath.baseline([frame(confidence: 0.1)]) == nil)
        #expect(baseline.eyeCenterY == 0.65)
        let b = CalibrationMath.baseline([frame(eye: 0.1, ipd: 0.4), frame(), frame(eye: 0.7, ipd: 0.09), frame(confidence: 0)])
        #expect(b == baseline)
    }
    @Test func testGeometryAndSensitivity() {
        for (sample, reason) in [
            (frame(eye: 0.57), CritiqueReason.slouch),
            (PostureMetrics(eyeCenterY: 0.65, ipd: 0.12, faceMidY: 0.55, faceHeight: 0.42, rollDeg: 0, yawDeg: 0, confidence: 1, lumaMean: 100), .forward),
            (frame(roll: -18), .tilt)
        ] {
            let g = CalibrationMath.evaluate(sample, baseline: baseline, recentIPD: [], sensitivity: .balanced)
            #expect(g.reason == reason)
            #expect(g.deviation > 1)
            #expect(CalibrationMath.evaluate(sample, baseline: baseline, recentIPD: [], sensitivity: .relaxed).deviation < 1)
            #expect(CalibrationMath.evaluate(sample, baseline: baseline, recentIPD: [], sensitivity: .strict).deviation > 1)
        }
    }
    @Test func testYawChangeDoesNotInflateScreenDistanceZoom() {
        // Real-world regression: baseline captured at yaw=47.4 deg had foreshortened ipd=0.0666, faceHeight=0.179.
        let angledBase = CalibrationMath.baseline([
            PostureMetrics(eyeCenterY: 0.638, ipd: 0.0666, faceMidY: 0.609, faceHeight: 0.179,
                           rollDeg: -4.4, yawDeg: 47.4, confidence: 1, lumaMean: 100)
        ])!
        // User sits straight facing camera at the exact same distance: ipd jumps to 0.098, faceHeight stays 0.179.
        let facingNow = PostureMetrics(eyeCenterY: 0.638, ipd: 0.098, faceMidY: 0.609, faceHeight: 0.179,
                                       rollDeg: 0, yawDeg: 0, confidence: 1, lumaMean: 100)
        let g = CalibrationMath.evaluate(facingNow, baseline: angledBase, recentIPD: [], sensitivity: .balanced)
        #expect(abs(g.zoom - 1.0) < 0.02)
        #expect(g.deviation < 1.0)

        // Actually leaning 22% closer increases faceHeight to 0.219 -> properly triggers forward-head alert.
        let leanedIn = PostureMetrics(eyeCenterY: 0.638, ipd: 0.120, faceMidY: 0.609, faceHeight: 0.219,
                                      rollDeg: 0, yawDeg: 0, confidence: 1, lumaMean: 100)
        let gLean = CalibrationMath.evaluate(leanedIn, baseline: angledBase, recentIPD: [], sensitivity: .balanced)
        #expect(gLean.reason == .forward)
        #expect(gLean.deviation > 1.0)
    }
    @Test func testBodyPoseDetectsHunchedNeckAndUnevenShoulders() {
        let baseFrame = PostureMetrics(
            eyeCenterY: 0.68, ipd: 0.10, faceMidY: 0.60, faceHeight: 0.30,
            rollDeg: 0, yawDeg: 0, confidence: 1, lumaMean: 120,
            shoulderMidY: 0.32, shoulderWidth: 0.42, shoulderTiltDeg: 0, neckLength: 0.36
        )
        let base = CalibrationMath.baseline([baseFrame])!
        #expect(base.shoulderMidY == 0.32)
        #expect(base.neckLength == 0.36)

        // Hunched neck: eye-to-shoulder distance collapses by 30% while face stayed roughly same
        let hunched = PostureMetrics(
            eyeCenterY: 0.66, ipd: 0.10, faceMidY: 0.58, faceHeight: 0.30,
            rollDeg: 0, yawDeg: 0, confidence: 1, lumaMean: 120,
            shoulderMidY: 0.41, shoulderWidth: 0.42, shoulderTiltDeg: 1, neckLength: 0.25
        )
        let gHunched = CalibrationMath.evaluate(hunched, baseline: base, recentIPD: [], sensitivity: .balanced)
        #expect(gHunched.bodyPoseActive)
        #expect(gHunched.reason == .hunchedNeck)
        #expect(gHunched.deviation > 1)

        // Uneven shoulders: 12 deg shoulder tilt triggers unevenShoulders
        let uneven = PostureMetrics(
            eyeCenterY: 0.68, ipd: 0.10, faceMidY: 0.60, faceHeight: 0.30,
            rollDeg: 2, yawDeg: 0, confidence: 1, lumaMean: 120,
            shoulderMidY: 0.32, shoulderWidth: 0.42, shoulderTiltDeg: 12, neckLength: 0.36
        )
        let gUneven = CalibrationMath.evaluate(uneven, baseline: base, recentIPD: [], sensitivity: .balanced)
        #expect(gUneven.bodyPoseActive)
        #expect(gUneven.reason == .unevenShoulders)
        #expect(gUneven.deviation > 1)

        // Shoulders out of frame: gracefully falls back to face-only detection without error
        let faceOnly = PostureMetrics(
            eyeCenterY: 0.68, ipd: 0.10, faceMidY: 0.60, faceHeight: 0.30,
            rollDeg: 0, yawDeg: 0, confidence: 1, lumaMean: 120
        )
        let gFallback = CalibrationMath.evaluate(faceOnly, baseline: base, recentIPD: [], sensitivity: .balanced)
        #expect(!gFallback.bodyPoseActive)
        #expect(gFallback.deviation < 1)
    }
    @Test func testSideDisplayCalibrationAndWideYawTolerance() {
        // Side-facing user looking at external display: far eye occluded (eyeCenterY/ipd nil), yaw = -32 deg
        let sideBaseFrame = PostureMetrics(
            eyeCenterY: nil, ipd: nil, faceMidY: 0.62, faceHeight: 0.28,
            rollDeg: 1, yawDeg: -32, confidence: 0.9, lumaMean: 110
        )
        #expect(CalibrationMath.baseline([sideBaseFrame], layout: .facingCamera) == nil)
        let sideBase = CalibrationMath.baseline([sideBaseFrame], layout: .sideDisplay)!
        #expect(sideBase.faceOnly == true)

        var machine = PostureStateMachine()
        // Scanning across wide external display (yaw delta 32 deg <= 36 deg tolerance) stays GOOD
        let scanFrame = PostureMetrics(
            eyeCenterY: nil, ipd: nil, faceMidY: 0.62, faceHeight: 0.28,
            rollDeg: 1, yawDeg: 0, confidence: 0.9, lumaMean: 110
        )
        #expect(machine.step(at: 0, metrics: scanFrame, baseline: sideBase, idleSeconds: 0, layout: .sideDisplay).state == .good)

        // Slouching downward while looking at external display still triggers grace/warning
        let slouchedSide = PostureMetrics(
            eyeCenterY: nil, ipd: nil, faceMidY: 0.36, faceHeight: 0.28,
            rollDeg: 1, yawDeg: -30, confidence: 0.9, lumaMean: 110
        )
        #expect(machine.step(at: 1, metrics: slouchedSide, baseline: sideBase, idleSeconds: 0, layout: .sideDisplay).state == .grace)
        #expect(machine.geometry!.reason == .slouch)
    }
    @Test func testDualBaselineSwitchesBetweenFrontAndWorkDisplay() {
        let frontBase = CalibrationMath.baseline([frame(eye: 0.66, ipd: 0.10, mid: 0.58, yaw: 0)], layout: .facingCamera)!
        let workBase = CalibrationMath.baseline([
            PostureMetrics(eyeCenterY: nil, ipd: nil, faceMidY: 0.62, faceHeight: 0.28, rollDeg: 0, yawDeg: -34, confidence: 0.9, lumaMean: 110)
        ], layout: .sideDisplay)!
        var machine = PostureStateMachine()

        // Looking at external work display (-34 deg) -> GOOD
        let atWork = PostureMetrics(eyeCenterY: nil, ipd: nil, faceMidY: 0.62, faceHeight: 0.28, rollDeg: 0, yawDeg: -34, confidence: 0.9, lumaMean: 110)
        #expect(machine.step(at: 0, metrics: atWork, baseline: workBase, secondaryBaseline: frontBase, idleSeconds: 0, layout: .sideDisplay).state == .good)

        // Turning briefly to MacBook screen (0 deg, matching frontBase) -> still GOOD, not lookingAway
        let atFront = frame(eye: 0.66, ipd: 0.10, mid: 0.58, yaw: 0)
        #expect(machine.step(at: 2, metrics: atFront, baseline: workBase, secondaryBaseline: frontBase, idleSeconds: 0, layout: .sideDisplay).state == .good)

        // Slouching while looking at MacBook screen -> detected against frontBase
        let slouchedFront = frame(eye: 0.55, ipd: 0.10, mid: 0.47, yaw: 0)
        #expect(machine.step(at: 4, metrics: slouchedFront, baseline: workBase, secondaryBaseline: frontBase, idleSeconds: 0, layout: .sideDisplay).state == .grace)
        #expect(machine.geometry!.reason == .slouch)
    }
    @Test func testReflectionUsesFaceRectangleAndDisablesForward() {
        var machine = PostureStateMachine()
        for (index, ipd) in [0.10, 0.13, 0.10, 0.13, 0.14].enumerated() {
            _ = machine.step(at: Double(index), metrics: frame(ipd: ipd), baseline: baseline, idleSeconds: 0)
        }
        #expect(machine.geometry!.ipdUnstable)
        #expect(machine.geometry!.deviation == 0)
        let sunk = machine.step(at: 5, metrics: frame(ipd: 0.14, mid: 0.28), baseline: baseline, idleSeconds: 0)
        #expect(sunk.state == .grace)
        #expect(machine.geometry!.reason == .slouch)
        #expect(abs(machine.geometry!.slouch - 0.27 / 0.35) < 0.00001)
    }
    @Test func testReflectionDropDoesNotFalseAway() {
        var machine = PostureStateMachine()
        for (index, ipd) in [0.10, 0.10, 0.10, 0.10].enumerated() {
            let update = machine.step(at: Double(index) * 3, metrics: frame(ipd: ipd, roll: 20), baseline: baseline, idleSeconds: 0)
            #expect(update.state == .grace)
        }
        // Frame 5 drops IPD to 0.05 due to reflection while faceHeight stays normal (0.35).
        let dropped = machine.step(at: 12, metrics: frame(ipd: 0.05, roll: 20), baseline: baseline, idleSeconds: 0)
        #expect(machine.geometry!.ipdUnstable)
        #expect(dropped.state == .warning)
    }
    @Test func testTimelineAndBackoff() {
        var machine = PostureStateMachine()
        func step(_ t: Double) -> PostureUpdate {
            machine.step(at: t, metrics: frame(roll: 20), baseline: baseline, idleSeconds: 0)
        }
        #expect(step(0).state == .grace)
        #expect(step(9.99).event == nil)
        let warning = step(10)
        #expect(warning.state == .warning); #expect(warning.event == nil)
        #expect(step(24.99).state == .warning)
        #expect(step(25).event == .critique(.tilt))
        #expect(step(84.99).event == nil)
        #expect(step(85).event == .critique(.tilt))
        #expect(step(264.99).event == nil)
        #expect(step(265).event == .critique(.tilt))
        #expect(step(444.99).event == nil)
        #expect(step(445).event == .critique(.tilt))
    }
    @Test func testHysteresisRequiresTwoUninterruptedSeconds() {
        var machine = PostureStateMachine()
        func step(_ t: Double, _ roll: Double) -> PostureUpdate {
            machine.step(at: t, metrics: frame(roll: roll), baseline: baseline, idleSeconds: 0)
        }
        _ = step(0, 17); _ = step(25, 17)
        #expect(step(26, 11).state == .critical)
        #expect(step(27, 12).event == nil)
        #expect(step(28, 11).event == nil)
        #expect(step(29.99, 11).event == nil)
        let recovered = step(30, 11)
        #expect(recovered.state == .good); #expect(recovered.event == .recovered)
        #expect(step(31, 0).event == nil)
    }
    @Test func testIdleAndExemptions() {
        var machine = PostureStateMachine()
        func step(_ t: Double, _ f: PostureMetrics, _ idle: Double = 0) -> PostureUpdate {
            machine.step(at: t, metrics: f, baseline: baseline, idleSeconds: idle)
        }
        // Relaxed sleep policy: 30s-599s idle does NOT sleep or suppress alerts
        #expect(step(0, frame(roll: 20)).state == .grace)
        #expect(step(30, frame(roll: 20), 120).state == .critical)
        #expect(step(31, frame(), 599).state == .critical)
        #expect(step(32, frame(), 600).state == .idlePaused)
        #expect(step(33, frame(roll: 20)).state == .grace)
        #expect(step(34, frame(confidence: 0, light: 10)).state == .searching)
        #expect(step(38, frame(confidence: 0, light: 10)).state == .lowLight)
        #expect(step(49, frame(confidence: 0)).state == .away)
        #expect(step(50, frame(yaw: 30)).state == .lookingAway)
        #expect(step(650, frame(yaw: 30)).state == .offAxisPaused)
        #expect(step(651, frame(ipd: 0.05)).state == .searching)
        #expect(step(666, frame(ipd: 0.05)).state == .away)
    }
    @Test func testPerfectParryAndRecoveryProgressAndXPActions() throws {
        var machine = PostureStateMachine()
        _ = machine.step(at: 0, metrics: frame(roll: 20), baseline: baseline, idleSeconds: 0)
        let warn = machine.step(at: 12, metrics: frame(roll: 20), baseline: baseline, idleSeconds: 0)
        #expect(warn.state == .warning)
        #expect(abs((machine.warningCountdown ?? 0) - 13.0) < 0.01)

        // Straightening during warning charges recoveryProgress 0 -> 0.5 -> 1.0 and yields perfectParry!
        _ = machine.step(at: 13, metrics: frame(roll: 0), baseline: baseline, idleSeconds: 0)
        _ = machine.step(at: 14, metrics: frame(roll: 0), baseline: baseline, idleSeconds: 0)
        #expect(abs(machine.recoveryProgress - 0.5) < 0.01)
        let parry = machine.step(at: 15, metrics: frame(roll: 0), baseline: baseline, idleSeconds: 0)
        #expect(parry.state == .good)
        #expect(parry.event == .perfectParry)

        let url = file()
        let store = try GameStatsStore(file: url, calendar: utc)
        let now = Date(timeIntervalSince1970: 9 * 3600)
        store.record(parry, at: now)
        #expect(store.snapshot(at: now).perfectParries == 1)
        #expect(try !store.spendXP(10, at: now))
        store.awardBonusXP(100, at: now)
        try store.save()
        #expect(store.snapshot(at: now).totalXP == 100)
        #expect(try store.spendXP(10, at: now))
        #expect(store.snapshot(at: now).totalXP == 90)
        let reloaded = try GameStatsStore(file: url, calendar: utc)
        #expect(reloaded.snapshot(at: now).totalXP == 90)
        #expect(reloaded.snapshot(at: now).perfectParries == 1)
    }
    @Test func testDoubleSpendAndStretchCooldownPersistAcrossInstances() throws {
        let url = file()
        let now = Date(timeIntervalSince1970: 9 * 3600)
        let seed = try GameStatsStore(file: url, calendar: utc)
        seed.awardBonusXP(10, at: now)
        try seed.save()

        let a = try GameStatsStore(file: url, calendar: utc)
        let b = try GameStatsStore(file: url, calendar: utc)
        #expect(try a.spendXP(10, at: now))
        #expect(try !b.spendXP(10, at: now))
        #expect(try GameStatsStore(file: url, calendar: utc).snapshot(at: now).totalXP == 0)

        // Stretch cooldown persists across restart
        let firstRun = try GameStatsStore(file: url, calendar: utc)
        #expect(try firstRun.claimStretchReward(100, cooldown: 1800, at: now))
        let secondRun = try GameStatsStore(file: url, calendar: utc)
        #expect(try !secondRun.claimStretchReward(100, cooldown: 1800, at: now.addingTimeInterval(60)))
        #expect(try secondRun.claimStretchReward(100, cooldown: 1800, at: now.addingTimeInterval(1801)))
        #expect(try GameStatsStore(file: url, calendar: utc).snapshot(at: now).totalXP == 200)
    }
    @Test func testLegacySlotsLedgerMigratesWithoutLosingMorningXP() throws {
        let url = file()
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        // Legacy ledger: 50 XP earned in slot 54 (09:00..09:09), NO minuteXP field.
        var slots = Array(repeating: 0, count: 144)
        for i in 54..<144 { slots[i] = 50 }
        let legacy: [String: Any] = [
            "userUUID": UUID().uuidString,
            "ruleVersion": "v0.1",
            "totalXP": 50,
            "streak": 0,
            "remainder": 0,
            "days": [
                "1970-01-01": ["xp": 50, "longestStreak": 300, "critiques": 0, "slots": slots]
            ]
        ]
        try JSONSerialization.data(withJSONObject: legacy).write(to: url)

        // Upgrade and earn +1 XP in the afternoon (14:00) on the same day.
        let store = try GameStatsStore(file: url, calendar: utc)
        let afternoon = Date(timeIntervalSince1970: 14 * 3600)
        for t in 0...6 { store.record(PostureUpdate(.good), at: afternoon.addingTimeInterval(Double(t))) }
        try store.save()

        // Next day at 14:05 with 0 XP today: yesterday's cumulative must be 51 (50 morning + 1 afternoon), not 1!
        let nextAfternoon = Date(timeIntervalSince1970: 86400 + 14 * 3600 + 5 * 60)
        let reloaded = try GameStatsStore(file: url, calendar: utc)
        #expect(reloaded.snapshot(at: nextAfternoon).deltaVsYesterdayAtSameTime == -51)
    }

    private var utc: Calendar {
        var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(secondsFromGMT: 0)!; return cal
    }
    private func file() -> URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent(".build/test-data/").appendingPathComponent(UUID().uuidString).appendingPathComponent("stats.json")
    }
    @Test func testXPAndRecoveryCannotFarmPoints() throws {
        let store = try GameStatsStore(file: file(), calendar: utc)
        let start = Date(timeIntervalSince1970: 60 * 600)
        func update(_ t: Int, _ value: PostureUpdate) { store.record(value, at: start.addingTimeInterval(Double(t))) }
        for t in 0...60 { update(t, PostureUpdate(.good)) }
        #expect(store.snapshot(at: start).totalXP == 10)
        update(61, PostureUpdate(.critical, .critique(.tilt)))
        #expect(store.snapshot(at: start).streak == 0)
        for t in 62...80 { update(t, PostureUpdate(.good, .recovered)) }
        #expect(store.snapshot(at: start).totalXP == 10)
        for t in 81...95 { update(t, PostureUpdate(.idlePaused)) }
        #expect(store.snapshot(at: start).totalXP == 10)
        #expect(store.snapshot(at: start).critiques == 1)
    }
    @Test func testShortAndLongPauses() throws {
        let store = try GameStatsStore(file: file(), calendar: utc)
        let start = Date()
        for t in 0...10 { store.record(PostureUpdate(.good), at: start.addingTimeInterval(Double(t))) }
        store.record(PostureUpdate(.truce), at: start.addingTimeInterval(11))
        store.record(PostureUpdate(.good), at: start.addingTimeInterval(1211))
        #expect(store.snapshot(at: start).streak == 10)
        store.record(PostureUpdate(.meetingPaused), at: start.addingTimeInterval(1212))
        store.record(PostureUpdate(.good), at: start.addingTimeInterval(2413))
        #expect(store.snapshot(at: start).streak == 0)
    }
    @Test func testMidnightAndFrozenTimeDoNotInflateDailyStreak() throws {
        let store = try GameStatsStore(file: file(), calendar: utc)
        let midnight = Date(timeIntervalSince1970: 86400)
        for t in -10...4 { store.record(PostureUpdate(.good), at: midnight.addingTimeInterval(Double(t))) }
        store.record(PostureUpdate(.away), at: midnight.addingTimeInterval(5))
        for t in 100...102 { store.record(PostureUpdate(.good), at: midnight.addingTimeInterval(Double(t))) }
        let today = store.snapshot(at: midnight.addingTimeInterval(102))
        #expect(today.longestStreak == 6)
        #expect(today.streak == 16)
        #expect(today.todayXP == 1)
        #expect(store.snapshot(at: midnight.addingTimeInterval(-1)).longestStreak == 10)
    }
    @Test func testYesterdaySlotsAndJSONRoundTrip() throws {
        let url = file()
        let store = try GameStatsStore(file: url, calendar: utc)
        let yesterday = Date(timeIntervalSince1970: 9 * 3600)
        for t in 0...60 { store.record(PostureUpdate(.good), at: yesterday.addingTimeInterval(Double(t))) }
        #expect(store.snapshot(at: yesterday).deltaVsYesterdayAtSameTime == nil)
        for t in 0...60 { store.record(PostureUpdate(.good), at: yesterday.addingTimeInterval(Double(7200 + t))) }
        let today = yesterday.addingTimeInterval(86400)
        for t in 0...30 { store.record(PostureUpdate(.good), at: today.addingTimeInterval(Double(t))) }
        #expect(store.snapshot(at: today.addingTimeInterval(60)).deltaVsYesterdayAtSameTime == -5)
        #expect(store.snapshot(at: today.addingTimeInterval(7260)).deltaVsYesterdayAtSameTime == -15)
        try store.save()
        let loaded = try GameStatsStore(file: url, calendar: utc)
        #expect(loaded.snapshot(at: today).totalXP == 25)
        #expect(loaded.snapshot(at: today).todayXP == 5)
        #expect(loaded.snapshot(at: today.addingTimeInterval(60)).deltaVsYesterdayAtSameTime == -5)
        let json = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        #expect(json["ruleVersion"] as? String == "v0.1")
        #expect(UUID(uuidString: json["userUUID"] as? String ?? "") != nil)
        let days = try #require(json["days"] as? [String: [String: Any]])
        #expect((days["1970-01-01"]?["slots"] as? [Int])?.count == 144)
        #expect(GameStatsStore.xpNeededForNextLevel(1) == 300)
        #expect(GameStatsStore.xpNeededForNextLevel(2) == 764)
    }
    @Test func testYesterdayDeltaRespectsExactMinuteBoundary() throws {
        let store = try GameStatsStore(file: file(), calendar: utc)
        let y0908 = Date(timeIntervalSince1970: 9 * 3600 + 8 * 60)
        for t in 0...6 { store.record(PostureUpdate(.good), at: y0908.addingTimeInterval(Double(t))) }
        let t0901 = Date(timeIntervalSince1970: 86400 + 9 * 3600 + 60)
        let t0908 = Date(timeIntervalSince1970: 86400 + 9 * 3600 + 8 * 60)
        #expect(store.snapshot(at: t0901).deltaVsYesterdayAtSameTime == 0)
        #expect(store.snapshot(at: t0908).deltaVsYesterdayAtSameTime == -1)
    }
    @Test func testConcurrentStoreInstancesDoNotOverwriteSavedXP() throws {
        let url = file()
        let seed = try GameStatsStore(file: url, calendar: utc)
        try seed.save()
        let active = try GameStatsStore(file: url, calendar: utc)
        let idleInstance = try GameStatsStore(file: url, calendar: utc)
        let start = Date(timeIntervalSince1970: 9 * 3600)
        idleInstance.record(PostureUpdate(.truce), at: start)
        for t in 0...12 { active.record(PostureUpdate(.good), at: start.addingTimeInterval(Double(t))) }
        try active.save()
        try idleInstance.save()
        let reloaded = try GameStatsStore(file: url, calendar: utc)
        #expect(reloaded.snapshot(at: start).totalXP == 2)
        #expect(reloaded.snapshot(at: start).todayXP == 2)
    }
    @Test func testLeaderboardRankingAndDailyReport() {
        let noon = Date(timeIntervalSince1970: 14 * 3600)
        let lowBoard = LeaderboardEngine.todayBoard(playerXP: 0, playerLevel: 1, at: noon, calendar: utc)
        #expect(lowBoard.count == 9)
        #expect(lowBoard.first(where: \.isPlayer)?.rank == 9)

        let highBoard = LeaderboardEngine.todayBoard(playerXP: 5000, playerLevel: 12, at: noon, calendar: utc)
        #expect(highBoard.first(where: \.isPlayer)?.rank == 1)

        let snap = GameSnapshot(totalXP: 5000, level: 12, todayXP: 5000, longestStreak: 2700,
                                critiques: 0, perfectParries: 3, streak: 1800, deltaVsYesterdayAtSameTime: 120)
        let report = LeaderboardEngine.dailyReportText(snapshot: snap, board: highBoard, date: noon, calendar: utc)
        #expect(report.contains("脊柱战神"))
        #expect(report.contains("第 1 / 9 名"))
        #expect(report.contains("极限招架：3 次"))
    }
}
