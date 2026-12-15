import Foundation

public struct PostureStateMachine {
    private var badSince: Double?, straightSince: Double?, missingSince: Double?, sideSince: Double?
    private var nextAlert: Double?, alertCount = 0
    private var phase = PostureState.good
    private var ipds: [Double] = []
    public private(set) var geometry: Geometry?
    /// Seconds remaining before critical alert during warning phase (15 -> 0).
    public private(set) var warningCountdown: Double?
    /// Progress (0.0 -> 1.0) of holding upright posture for 2s to recover/clear alert.
    public private(set) var recoveryProgress: Double = 0
    /// The first good sample starts the hold at 0 s. Give feedback immediately.
    public var isRecovering: Bool { straightSince != nil }

    public init() {}
    public mutating func reset() { self = Self() }

    private mutating func endEpisode() {
        badSince = nil
        straightSince = nil
        nextAlert = nil
        alertCount = 0
        phase = .good
        warningCountdown = nil
        recoveryProgress = 0
    }

    public mutating func step(at now: Double, metrics: PostureMetrics, baseline: CalibrationBaseline?,
                              secondaryBaseline: CalibrationBaseline? = nil,
                              sensitivity: Sensitivity = .balanced, idleSeconds: Double,
                              layout: DeskLayout = .facingCamera) -> PostureUpdate {
        // Relaxed sleep policy: only pause after 10 full minutes of complete HID inactivity.
        if idleSeconds >= 600 { reset(); return PostureUpdate(.idlePaused) }
        geometry = nil
        // When both a work-display baseline and a front-camera baseline exist,
        // automatically pick whichever calibrated viewing angle the user is currently facing.
        let activeBaseline: CalibrationBaseline?
        let activeLayout: DeskLayout
        if let primary = baseline, let secondary = secondaryBaseline, metrics.reliableFace {
            let dPrimary = abs(metrics.yawDeg - primary.yawDeg)
            let dSecondary = abs(metrics.yawDeg - secondary.yawDeg)
            if dSecondary + 4 < dPrimary && dSecondary <= DeskLayout.facingCamera.yawToleranceDeg {
                activeBaseline = secondary
                activeLayout = .facingCamera
            } else {
                activeBaseline = primary
                activeLayout = layout
            }
        } else {
            activeBaseline = baseline ?? secondaryBaseline
            activeLayout = (baseline != nil) ? layout : .facingCamera
        }

        if metrics.reliableFace, let ipd = metrics.ipd, ipd > 0, let activeBaseline {
            ipds.append(ipd)
            ipds = Array(ipds.suffix(5))
            geometry = CalibrationMath.evaluate(metrics, baseline: activeBaseline, recentIPD: ipds,
                                                sensitivity: sensitivity, layout: activeLayout)
        } else {
            ipds.removeAll()
            if metrics.reliableFace, let activeBaseline {
                geometry = CalibrationMath.evaluate(metrics, baseline: activeBaseline, recentIPD: [],
                                                    sensitivity: sensitivity, layout: activeLayout)
            }
        }
        if !metrics.reliableFace || (geometry?.zoom ?? 1) < 0.55 {
            endEpisode()
            sideSince = nil
            missingSince = missingSince ?? now
            if metrics.lumaMean < 18 && !metrics.reliableFace && now - (missingSince ?? now) >= 4 {
                return PostureUpdate(.lowLight)
            }
            // Relaxed away threshold: 15s grace so drinking/picking items won't sleep the pet.
            return PostureUpdate(now - (missingSince ?? now) >= 15 ? .away : .searching)
        }
        missingSince = nil
        guard let g = geometry else { endEpisode(); return PostureUpdate(.uncalibrated) }
        if g.yaw > activeLayout.yawToleranceDeg {
            endEpisode()
            sideSince = sideSince ?? now
            if activeLayout == .sideDisplay {
                return PostureUpdate(.lookingAway)
            }
            return PostureUpdate(now - (sideSince ?? now) >= 600 ? .offAxisPaused : .lookingAway)
        }
        sideSince = nil
        if badSince == nil && g.deviation < 1 {
            warningCountdown = nil
            recoveryProgress = 0
            return PostureUpdate(.good)
        }
        if g.deviation <= 0.70 {
            straightSince = straightSince ?? now
            warningCountdown = nil
            let held = now - (straightSince ?? now)
            recoveryProgress = min(1.0, max(0.0, held / 2.0))
            if held >= 2 {
                let wasWarning = (phase == .warning)
                endEpisode()
                return PostureUpdate(.good, wasWarning ? .perfectParry : .recovered)
            }
            return PostureUpdate(phase)
        }
        straightSince = nil
        recoveryProgress = 0
        badSince = badSince ?? now
        let elapsed = now - (badSince ?? now)
        phase = elapsed < 10 ? .grace : elapsed < 25 ? .warning : .critical
        warningCountdown = (phase == .warning) ? max(0, 25 - elapsed) : nil
        if phase == .critical && now >= (nextAlert ?? now) {
            alertCount += 1
            nextAlert = now + (alertCount == 1 ? 60 : 180)
            return PostureUpdate(phase, .critique(g.reason))
        }
        return PostureUpdate(phase)
    }
}
