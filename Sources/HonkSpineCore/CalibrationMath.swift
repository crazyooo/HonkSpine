import Foundation

public struct Geometry {
    public let slouch, zoom, roll, yaw, ipdStd: Double
    public let ipdUnstable: Bool
    public let deviation: Double
    public let reason: CritiqueReason
}

public enum CalibrationMath {
    public static func baseline(_ samples: [PostureMetrics]) -> CalibrationBaseline? {
        let valid = samples.filter(\.calibratable)
        guard !valid.isEmpty else { return nil }
        func median(_ values: [Double]) -> Double {
            let v = values.sorted()
            return (v[(v.count - 1) / 2] + v[v.count / 2]) / 2
        }
        return CalibrationBaseline(eyeCenterY: median(valid.compactMap(\.eyeCenterY)), ipd: median(valid.compactMap(\.ipd)),
                                   faceMidY: median(valid.map(\.faceMidY)), faceHeight: median(valid.map(\.faceHeight)),
                                   rollDeg: median(valid.map(\.rollDeg)), yawDeg: median(valid.map(\.yawDeg)))
    }

    public static func evaluate(_ current: PostureMetrics, baseline b: CalibrationBaseline,
                                recentIPD: [Double], sensitivity: Sensitivity) -> Geometry {
        let values = recentIPD.suffix(5)
        let mean = values.reduce(0, +) / Double(max(1, values.count))
        let variance = values.reduce(0) { $0 + pow($1 - mean, 2) } / Double(max(1, values.count))
        let spread = mean > 0 ? sqrt(variance) / mean : 0
        let unstable = values.count == 5 && spread > 0.08
        let rectOnly = unstable || !current.calibratable
        let slouch = rectOnly ? (b.faceMidY - current.faceMidY) / max(b.faceHeight, 0.01)
                              : (b.eyeCenterY - (current.eyeCenterY ?? b.eyeCenterY)) / max(b.ipd, 0.01)
        let rectZoom = current.faceHeight / max(b.faceHeight, 0.01)
        let zoom = rectOnly ? rectZoom : (current.ipd ?? b.ipd) / max(b.ipd, 0.01)
        let roll = abs(current.rollDeg - b.rollDeg)
        let yaw = abs(current.yawDeg - b.yawDeg)
        let thresholds = sensitivity.limits
        var deviation = slouch / thresholds.slouch
        var reason = CritiqueReason.slouch
        let forward = (zoom - 1) / (thresholds.zoom - 1)
        if !rectOnly && forward > deviation { deviation = forward; reason = .forward }
        if roll / thresholds.roll > deviation { deviation = roll / thresholds.roll; reason = .tilt }
        return Geometry(slouch: slouch, zoom: zoom, roll: roll, yaw: yaw, ipdStd: spread, ipdUnstable: unstable,
                        deviation: deviation, reason: reason)
    }
}
