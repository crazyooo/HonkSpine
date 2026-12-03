import Foundation

public struct PostureStateMachine {
    private var badSince: Double?, straightSince: Double?, missingSince: Double?, sideSince: Double?
    private var nextAlert: Double?, alertCount = 0
    private var phase = PostureState.good
    private var ipds: [Double] = []
    public private(set) var geometry: Geometry?

    public init() {}
    public mutating func reset() { self = Self() }

    private mutating func endEpisode() {
        badSince = nil
        straightSince = nil
        nextAlert = nil
        alertCount = 0
        phase = .good
    }

    public mutating func step(at now: Double, metrics: PostureMetrics, baseline: CalibrationBaseline?,
                              secondaryBaseline: CalibrationBaseline? = nil,
                              sensitivity: Sensitivity = .balanced, idleSeconds: Double,
                              layout: DeskLayout = .facingCamera) -> PostureUpdate {
        if idleSeconds >= 120 { reset(); return PostureUpdate(.idlePaused) }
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
            if metrics.lumaMean < 25 && !metrics.reliableFace { return PostureUpdate(.lowLight) }
            return PostureUpdate(now - (missingSince ?? now) >= 5 ? .away : .searching)
        }
        missingSince = nil
        guard let g = geometry else { endEpisode(); return PostureUpdate(.uncalibrated) }
        if g.yaw > activeLayout.yawToleranceDeg {
            endEpisode()
            sideSince = sideSince ?? now
            return PostureUpdate(now - (sideSince ?? now) >= 120 ? .offAxisPaused : .lookingAway)
        }
        sideSince = nil
        if idleSeconds >= 30 {
            let good = g.deviation <= (badSince == nil ? 1 : 0.70)
            endEpisode()
            return PostureUpdate(good ? .good : .idleGrace)
        }
        if badSince == nil && g.deviation < 1 { return PostureUpdate(.good) }
        if g.deviation <= 0.70 {
            straightSince = straightSince ?? now
            if now - (straightSince ?? now) >= 2 {
                endEpisode()
                return PostureUpdate(.good, .recovered)
            }
            return PostureUpdate(phase)
        }
        straightSince = nil
        badSince = badSince ?? now
        let elapsed = now - (badSince ?? now)
        phase = elapsed < 10 ? .grace : elapsed < 25 ? .warning : .critical
        if phase == .critical && now >= (nextAlert ?? now) {
            alertCount += 1
            nextAlert = now + (alertCount == 1 ? 60 : 180)
            return PostureUpdate(phase, .critique(g.reason))
        }
        return PostureUpdate(phase)
    }
}
