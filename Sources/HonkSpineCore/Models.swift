import Foundation

public struct PostureMetrics {
    public let eyeCenterY: Double?, ipd: Double?
    public let faceMidY: Double, faceHeight: Double, rollDeg: Double, yawDeg: Double
    public let confidence: Double, lumaMean: Double

    public init(eyeCenterY: Double?, ipd: Double?, faceMidY: Double, faceHeight: Double,
                rollDeg: Double, yawDeg: Double, confidence: Double = 1, lumaMean: Double = 128) {
        self.eyeCenterY = eyeCenterY
        self.ipd = ipd
        self.faceMidY = faceMidY
        self.faceHeight = faceHeight
        self.rollDeg = rollDeg
        self.yawDeg = yawDeg
        self.confidence = confidence
        self.lumaMean = lumaMean
    }

    public var reliableFace: Bool { confidence >= 0.5 && faceHeight > 0 }
    public var calibratable: Bool { reliableFace && (ipd ?? 0) > 0 && eyeCenterY != nil }
}

public struct CalibrationBaseline: Codable, Equatable {
    public let eyeCenterY, ipd, faceMidY, faceHeight, rollDeg, yawDeg: Double
}

public enum Sensitivity: String, CaseIterable, Codable {
    case relaxed, balanced, strict
    public var limits: (slouch: Double, zoom: Double, roll: Double) {
        switch self {
        case .relaxed: return (0.85, 1.24, 20)
        case .balanced: return (0.70, 1.18, 16)
        case .strict: return (0.55, 1.13, 12)
        }
    }
    public var label: String {
        switch self { case .relaxed: return "宽松"; case .balanced: return "均衡"; case .strict: return "严格" }
    }
}

public enum AudioPolicy: String, CaseIterable {
    case headphonesOnly, always, muted
    public var label: String {
        switch self { case .headphonesOnly: return "仅耳机"; case .always: return "允许外放"; case .muted: return "静音" }
    }
}

public enum PostureState: String {
    case uncalibrated = "待校准", good = "挺直", grace = "宽限中", warning = "大鹅警觉", critical = "大鹅暴击"
    case searching = "寻找人脸", away = "离座", lowLight = "光线不足", lookingAway = "正在侧头", offAxisPaused = "请将摄像头正对主屏"
    case idlePaused = "键鼠休眠", idleGrace = "键鼠暂歇", meetingPaused = "通话休眠", batteryPaused = "电池休眠"
    case locked = "屏幕已锁定", truce = "休战中", eyesClosed = "已闭眼", cameraUnavailable = "摄像头不可用"
    public var sampleRate: Double {
        switch self {
        case .warning, .critical: return 2
        case .good, .grace, .searching, .uncalibrated, .lookingAway: return 1
        default: return 0.2
        }
    }
    public var sleeping: Bool { sampleRate == 0.2 || self == .idleGrace }
}

public enum CritiqueReason: String { case slouch = "塌腰驼背", forward = "乌龟颈前伸", tilt = "歪头斜靠" }
public enum PostureEvent: Equatable { case critique(CritiqueReason), recovered }
public struct PostureUpdate {
    public let state: PostureState
    public let event: PostureEvent?
    public init(_ state: PostureState, _ event: PostureEvent? = nil) { self.state = state; self.event = event }
}

public struct GameSnapshot {
    public let totalXP, level, todayXP, longestStreak, critiques: Int
    public let streak: Double
    public let deltaVsYesterdayAtSameTime: Int?
}
