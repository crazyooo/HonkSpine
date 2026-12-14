import Testing
@testable import HonkSpineCore

struct StretchExerciseTests {
    @Test(arguments: [1.0, -1.0])
    func testBothOrdersNeedFifteenSecondsBeforeReward(_ direction: Double) {
        var exercise = StretchExercise()
        var times: [Double] = []
        for i in 0...80 {
            let time = Double(i) / 4
            let roll = direction * (time < 1.5 ? 12 : (time < 3 ? -12 : 0))
            let lift = (3..<4.5).contains(time) ? 0.04 : 0
            if exercise.observe(at: time, hasFace: true, rollDelta: roll, lift: lift) { times.append(time) }
            if time == 5 { #expect(exercise.stage == .relax) }
        }
        #expect(times == [15])
        #expect(exercise.stage == .completed)
    }

    @Test func testFaceLossStallsAndChangingSidesCannotCompleteAHold() {
        var exercise = StretchExercise()
        exercise.observe(at: 0, hasFace: true, rollDelta: 10, lift: 0)
        exercise.observe(at: 0.9, hasFace: true, rollDelta: 10, lift: 0)
        exercise.observe(at: 1.1, hasFace: true, rollDelta: -10, lift: 0)
        #expect(exercise.stage == .tiltFirst && exercise.progress == 0)
        exercise.observe(at: 1.5, hasFace: false, rollDelta: -10, lift: 0)
        exercise.observe(at: 12, hasFace: true, rollDelta: -10, lift: 0)
        exercise.observe(at: 16, hasFace: true, rollDelta: -10, lift: 0)
        #expect(exercise.elapsed < 2)
        #expect(exercise.stage == .tiltFirst)
        for i in 1...64 {
            exercise.observe(at: 16 + Double(i) * 0.25, hasFace: true, rollDelta: -10, lift: 0)
        }
        #expect(exercise.stage == .tiltSecond)
    }
}
