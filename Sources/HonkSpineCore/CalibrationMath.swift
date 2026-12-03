import Foundation

public struct Geometry {
    public let slouch, zoom, roll, yaw, ipdStd: Double
    public let ipdUnstable: Bool
    public let bodyPoseActive: Bool
    public let neckCollapse: Double
    public let shoulderTilt: Double
    public let deviation: Double
    public let reason: CritiqueReason
}

public enum CalibrationMath {
    public static func baseline(_ samples: [PostureMetrics], layout: DeskLayout = .facingCamera) -> CalibrationBaseline? {
        let valid = samples.filter { $0.isCalibratable(for: layout) }
        guard !valid.isEmpty else { return nil }
        func median(_ values: [Double]) -> Double {
            let v = values.sorted()
            return (v[(v.count - 1) / 2] + v[v.count / 2]) / 2
        }
        func optionalMedian(_ values: [Double]) -> Double? {
            values.isEmpty ? nil : median(values)
        }
        let eyeYs = valid.compactMap(\.eyeCenterY)
        let ipds = valid.compactMap(\.ipd).filter { $0 > 0 }
        let faceMidY = median(valid.map(\.faceMidY))
        let faceHeight = median(valid.map(\.faceHeight))
        let hasFullEyes = !eyeYs.isEmpty && !ipds.isEmpty
        let useFaceOnly = (layout == .sideDisplay) || !hasFullEyes
        let bodySamples = valid.filter(\.hasBodyPose)
        return CalibrationBaseline(
            eyeCenterY: hasFullEyes ? median(eyeYs) : (faceMidY + faceHeight * 0.14),
            ipd: hasFullEyes ? median(ipds) : max(faceHeight * 0.30, 0.04),
            faceMidY: faceMidY,
            faceHeight: faceHeight,
            rollDeg: median(valid.map(\.rollDeg)),
            yawDeg: median(valid.map(\.yawDeg)),
            shoulderMidY: optionalMedian(bodySamples.compactMap(\.shoulderMidY)),
            shoulderWidth: optionalMedian(bodySamples.compactMap(\.shoulderWidth)),
            shoulderTiltDeg: optionalMedian(bodySamples.compactMap(\.shoulderTiltDeg)),
            neckLength: optionalMedian(bodySamples.compactMap(\.neckLength)),
            faceOnly: useFaceOnly ? true : nil
        )
    }

    public static func evaluate(_ current: PostureMetrics, baseline b: CalibrationBaseline,
                                recentIPD: [Double], sensitivity: Sensitivity,
                                layout: DeskLayout = .facingCamera) -> Geometry {
        let values = recentIPD.suffix(5)
        let mean = values.reduce(0, +) / Double(max(1, values.count))
        let variance = values.reduce(0) { $0 + pow($1 - mean, 2) } / Double(max(1, values.count))
        let spread = mean > 0 ? sqrt(variance) / mean : 0
        let unstable = values.count == 5 && spread > 0.08
        let sideMode = (layout == .sideDisplay) || (b.faceOnly == true)
        let angledFace = abs(current.yawDeg) >= 15 || abs(b.yawDeg) >= 15
        let rectOnly = sideMode || angledFace || unstable || !current.calibratable
        let slouch = rectOnly ? (b.faceMidY - current.faceMidY) / max(b.faceHeight, 0.01)
                              : (b.eyeCenterY - (current.eyeCenterY ?? b.eyeCenterY)) / max(b.ipd, 0.01)
        let rectZoom = current.faceHeight / max(b.faceHeight, 0.01)
        let zoom: Double
        if rectOnly {
            zoom = rectZoom
        } else {
            let ipdZoom = (current.ipd ?? b.ipd) / max(b.ipd, 0.01)
            // Use the more conservative scale when facing straight to prevent slight head turns from spiking distance.
            zoom = min(ipdZoom, rectZoom * 1.06)
        }
        let roll = abs(current.rollDeg - b.rollDeg)
        let yaw = abs(current.yawDeg - b.yawDeg)
        let thresholds = sensitivity.limits
        var deviation = slouch / thresholds.slouch
        var reason = CritiqueReason.slouch
        let forward = (zoom - 1) / (thresholds.zoom - 1)
        // Disable forward-head only when IPD is unstable from reflection while facing camera straight on.
        let allowForward = sideMode || angledFace || !unstable
        if allowForward && forward > deviation { deviation = forward; reason = .forward }
        if roll / thresholds.roll > deviation { deviation = roll / thresholds.roll; reason = .tilt }

        // Body pose fusion (activated automatically when both shoulders are visible)
        var bodyPoseActive = false
        var neckCollapse = 0.0
        var shoulderTilt = 0.0
        if current.hasBodyPose {
            bodyPoseActive = true
            if let curNeck = current.neckLength, let baseNeck = b.neckLength, baseNeck > 0.02 {
                neckCollapse = max(0, 1.0 - curNeck / baseNeck)
                let neckRatio = neckCollapse / thresholds.neckCollapse
                if neckRatio > deviation { deviation = neckRatio; reason = .hunchedNeck }
            }
            if let curTilt = current.shoulderTiltDeg {
                let baseTilt = b.shoulderTiltDeg ?? 0
                shoulderTilt = abs(curTilt - baseTilt)
                let tiltRatio = shoulderTilt / thresholds.shoulderTilt
                if tiltRatio > deviation { deviation = tiltRatio; reason = .unevenShoulders }
            }
        }
        return Geometry(slouch: slouch, zoom: zoom, roll: roll, yaw: yaw, ipdStd: spread, ipdUnstable: unstable,
                        bodyPoseActive: bodyPoseActive, neckCollapse: neckCollapse, shoulderTilt: shoulderTilt,
                        deviation: deviation, reason: reason)
    }
}
