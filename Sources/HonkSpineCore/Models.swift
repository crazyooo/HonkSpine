import Foundation

public struct PostureMetrics {
    public let eyeCenterY: Double?, ipd: Double?
    public let faceMidY: Double, faceHeight: Double, rollDeg: Double, yawDeg: Double
    public let confidence: Double, lumaMean: Double
    public let shoulderMidY: Double?, shoulderWidth: Double?, shoulderTiltDeg: Double?, neckLength: Double?

    public init(eyeCenterY: Double?, ipd: Double?, faceMidY: Double, faceHeight: Double,
                rollDeg: Double, yawDeg: Double, confidence: Double = 1, lumaMean: Double = 128,
                shoulderMidY: Double? = nil, shoulderWidth: Double? = nil,
                shoulderTiltDeg: Double? = nil, neckLength: Double? = nil) {
        self.eyeCenterY = eyeCenterY
        self.ipd = ipd
        self.faceMidY = faceMidY
        self.faceHeight = faceHeight
        self.rollDeg = rollDeg
        self.yawDeg = yawDeg
        self.confidence = confidence
        self.lumaMean = lumaMean
        self.shoulderMidY = shoulderMidY
        self.shoulderWidth = shoulderWidth
        self.shoulderTiltDeg = shoulderTiltDeg
        self.neckLength = neckLength
    }

    public var reliableFace: Bool { confidence >= 0.5 && faceHeight > 0 }
    public var calibratable: Bool { reliableFace && (ipd ?? 0) > 0 && eyeCenterY != nil }
    public var hasBodyPose: Bool { shoulderMidY != nil && (shoulderWidth ?? 0) > 0.05 }
    public func isCalibratable(for layout: DeskLayout) -> Bool {
        switch layout {
        case .facingCamera: return calibratable
        case .sideDisplay: return reliableFace
        }
    }
}

public enum DeskLayout: String, CaseIterable, Codable {
    case facingCamera, sideDisplay
    public var label: String {
        switch self {
        case .facingCamera: return "正对镜头"
        case .sideDisplay: return "外接大屏"
        }
    }
    public var yawToleranceDeg: Double {
        switch self {
        case .facingCamera: return 24
        case .sideDisplay: return 42
        }
    }
}

public struct PostureScene: Codable, Identifiable, Equatable {
    public var id: UUID
    public var name: String
    public var layout: DeskLayout
    public var frontBaseline: CalibrationBaseline?
    public var workBaseline: CalibrationBaseline?
    public var createdAt: Date

    public init(id: UUID = UUID(), name: String, layout: DeskLayout,
                frontBaseline: CalibrationBaseline? = nil, workBaseline: CalibrationBaseline? = nil,
                createdAt: Date = Date()) {
        self.id = id
        self.name = name
        self.layout = layout
        self.frontBaseline = frontBaseline
        self.workBaseline = workBaseline
        self.createdAt = createdAt
    }

    public var primaryBaseline: CalibrationBaseline? { workBaseline ?? frontBaseline }
    public var secondaryBaseline: CalibrationBaseline? {
        guard workBaseline != nil, frontBaseline != nil else { return nil }
        return frontBaseline
    }
    public var isReady: Bool { primaryBaseline != nil }
}

public struct CalibrationBaseline: Codable, Equatable {
    public let eyeCenterY, ipd, faceMidY, faceHeight, rollDeg, yawDeg: Double
    public let shoulderMidY: Double?, shoulderWidth: Double?, shoulderTiltDeg: Double?, neckLength: Double?
    public let faceOnly: Bool?

    public init(eyeCenterY: Double, ipd: Double, faceMidY: Double, faceHeight: Double,
                rollDeg: Double, yawDeg: Double,
                shoulderMidY: Double? = nil, shoulderWidth: Double? = nil,
                shoulderTiltDeg: Double? = nil, neckLength: Double? = nil,
                faceOnly: Bool? = nil) {
        self.eyeCenterY = eyeCenterY
        self.ipd = ipd
        self.faceMidY = faceMidY
        self.faceHeight = faceHeight
        self.rollDeg = rollDeg
        self.yawDeg = yawDeg
        self.shoulderMidY = shoulderMidY
        self.shoulderWidth = shoulderWidth
        self.shoulderTiltDeg = shoulderTiltDeg
        self.neckLength = neckLength
        self.faceOnly = faceOnly
    }
}

public enum Sensitivity: String, CaseIterable, Codable {
    case relaxed, balanced, strict
    public var limits: (slouch: Double, zoom: Double, roll: Double, neckCollapse: Double, shoulderTilt: Double) {
        switch self {
        case .relaxed: return (0.85, 1.24, 20, 0.28, 12)
        case .balanced: return (0.70, 1.18, 16, 0.22, 9)
        case .strict: return (0.55, 1.13, 12, 0.16, 6.5)
        }
    }
    public var label: String {
        switch self { case .relaxed: return "宽松"; case .balanced: return "均衡"; case .strict: return "严格" }
    }
}

public enum AlertIntensity: String, CaseIterable, Codable {
    case fullscreen, corner
    public var label: String {
        switch self { case .fullscreen: return "全屏提醒"; case .corner: return "角落提醒" }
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

public enum CritiqueReason: String {
    case slouch = "塌腰驼背"
    case forward = "乌龟颈前伸"
    case tilt = "歪头斜靠"
    case hunchedNeck = "缩脖驼背"
    case unevenShoulders = "高低肩歪坐"

    public var strongCue: String {
        switch self {
        case .slouch: return "坐直啦！"
        case .forward: return "收下巴！"
        case .tilt: return "头摆正！"
        case .hunchedNeck: return "放松肩膀！"
        case .unevenShoulders: return "两肩放平！"
        }
    }

    public var guidance: (title: String, detail: String) {
        switch self {
        case .slouch: return ("轻轻坐直", "腰背慢慢挺起，肩膀放松。")
        case .forward: return ("下巴往回收", "让头回到肩膀上方，眼睛平视。")
        case .tilt: return ("把头摆正", "双眼看平，放松脖子。")
        case .hunchedNeck: return ("放松肩膀", "肩膀轻轻下沉，给脖子留点空间。")
        case .unevenShoulders: return ("两肩放平", "身体回到正中，放松两边肩膀。")
        }
    }
}
public enum PostureEvent: Equatable { case critique(CritiqueReason), recovered, perfectParry }
public struct PostureUpdate {
    public let state: PostureState
    public let event: PostureEvent?
    public init(_ state: PostureState, _ event: PostureEvent? = nil) { self.state = state; self.event = event }
}

public struct GameSnapshot {
    public let totalXP, level, todayXP, longestStreak, critiques, perfectParries: Int
    public let streak: Double
    public let deltaVsYesterdayAtSameTime: Int?

    public init(totalXP: Int, level: Int, todayXP: Int, longestStreak: Int, critiques: Int,
                perfectParries: Int, streak: Double, deltaVsYesterdayAtSameTime: Int?) {
        self.totalXP = totalXP
        self.level = level
        self.todayXP = todayXP
        self.longestStreak = longestStreak
        self.critiques = critiques
        self.perfectParries = perfectParries
        self.streak = streak
        self.deltaVsYesterdayAtSameTime = deltaVsYesterdayAtSameTime
    }
}
