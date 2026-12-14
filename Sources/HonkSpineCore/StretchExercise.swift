import Foundation

public enum StretchStage { case idle, tiltFirst, tiltSecond, lookUp, relax, completed }

/// Fifteen observed seconds, with time to relax after the three gestures.
/// A lost face or a stalled camera cannot finish either a hold or the exercise.
public struct StretchExercise {
    public private(set) var stage: StretchStage = .tiltFirst
    public private(set) var elapsed: TimeInterval = 0
    public private(set) var progress = 0.0
    private var previous: TimeInterval?
    private var holdStart: TimeInterval?
    private var firstSign = 1.0

    public init() {}

    @discardableResult
    public mutating func observe(at time: TimeInterval, hasFace: Bool, rollDelta: Double, lift: Double) -> Bool {
        guard stage != .completed else { return false }
        guard hasFace, time.isFinite, rollDelta.isFinite, lift.isFinite else {
            previous = nil
            holdStart = nil
            progress = 0
            return false
        }
        let gap = previous.map { time - $0 } ?? 0
        if gap > 0 && gap <= 1 { elapsed += gap }
        else { holdStart = nil }
        previous = time

        if stage == .relax {
            progress = min(1, elapsed / 15)
            if elapsed >= 15 && abs(rollDelta) < 9 {
                stage = .completed
                return true
            }
            return false
        }

        let passed: Bool
        switch stage {
        case .tiltFirst:
            passed = abs(rollDelta) >= 9
            let sign = rollDelta >= 0 ? 1.0 : -1.0
            if firstSign != sign { holdStart = nil }
            firstSign = sign
        case .tiltSecond: passed = rollDelta * -firstSign >= 9
        case .lookUp: passed = lift >= 0.032
        default: return false
        }
        guard passed else { holdStart = nil; progress = 0; return false }
        let start = holdStart ?? time
        holdStart = start
        progress = min(1, (time - start) / 1.1)
        if progress >= 1 {
            stage = stage == .tiltFirst ? .tiltSecond : (stage == .tiltSecond ? .lookUp : .relax)
            holdStart = nil
            progress = 0
        }
        return false
    }
}
