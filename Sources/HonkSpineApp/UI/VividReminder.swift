import SwiftUI
import HonkSpineCore

/// Only a preview uses elapsed time. A real alert always waits for camera samples.
struct ReminderFeedback: Equatable {
    let holding: Bool
    let seconds: Double

    init(holding: Bool, seconds: Double) {
        self.holding = holding
        self.seconds = holding ? min(2, max(0, seconds)) : 0
    }

    static func preview(elapsed: Double) -> Self {
        Self(holding: elapsed >= 4.5, seconds: elapsed - 4.5)
    }

    var accent: Color { holding ? GooseInk.mint : Color(red: 1, green: 0.27, blue: 0.18) }
    var panel: Color { holding ? GooseInk.green : Color(red: 0.77, green: 0.12, blue: 0.105) }
    var complete: Bool { seconds >= 2 }
    var title: String { complete ? "稳住了！" : "保持住！" }
    var hint: String {
        if complete { return "坐直了，继续保持！" }
        return holding ? "很好，保持现在的姿势" : "坐直保持 2 秒，自动解除"
    }
}

/// Wide on an external monitor, short enough for landscape laptop displays.
struct ReminderLayout {
    let compact: Bool
    let width: CGFloat
    var scale: CGFloat { width / 760 }

    init(screen: CGSize, vivid: Bool) {
        compact = screen.width < 610 || screen.height < 490
        if compact { width = min(392, max(1, screen.width - 16)) }
        else if vivid {
            let ideal = min(screen.width * 0.60, screen.height * 1.05)
            width = min(1280, screen.width - 40, max(570, ideal))
        } else { width = 570 }
    }

    static let corner = Self(screen: CGSize(width: 408, height: 248), vivid: false)
}

/// A still peripheral signal is visible even when the card is on a second display.
struct ReminderBackdrop: View, Equatable {
    let tint: Color

    var body: some View {
        ZStack {
            Color(red: 0.075, green: 0.063, blue: 0.087).opacity(0.86)
            Canvas { context, size in
                let frame = CGRect(origin: .zero, size: size)
                let center = CGPoint(x: frame.midX, y: frame.midY)
                let short = min(size.width, size.height)
                // Tapered comic speed lines point at the card, never over the text.
                var lines = Path()
                for edge in 0..<4 {
                    let length = edge.isMultiple(of: 2) ? size.width : size.height
                    let count = max(8, Int(length / max(18, short * 0.035)))
                    func point(_ t: CGFloat) -> CGPoint {
                        switch edge {
                        case 0: return CGPoint(x: t * length, y: 0)
                        case 1: return CGPoint(x: size.width, y: t * length)
                        case 2: return CGPoint(x: t * length, y: size.height)
                        default: return CGPoint(x: 0, y: t * length)
                        }
                    }
                    let edgeCenter = point(0.5)
                    context.fill(Path(frame), with: .linearGradient(
                        Gradient(colors: [tint.opacity(0.48), tint.opacity(0.12), .clear]),
                        startPoint: edgeCenter,
                        endPoint: CGPoint(x: edgeCenter.x + (center.x - edgeCenter.x) * 0.40,
                                          y: edgeCenter.y + (center.y - edgeCenter.y) * 0.40)))
                    for index in 0..<count {
                        let f = CGFloat((index * 7 + edge * 3) % 11) / 10
                        let t = (CGFloat(index) + 0.25) / CGFloat(count)
                        let head = point(t)
                        let reach = 0.08 + f * 0.31
                        lines.move(to: head)
                        lines.addLine(to: point(t + (0.09 + f * 0.33) / CGFloat(count)))
                        lines.addLine(to: CGPoint(x: head.x + (center.x - head.x) * reach,
                                                  y: head.y + (center.y - head.y) * reach))
                        lines.closeSubpath()
                    }
                }
                context.fill(lines, with: .color(tint.opacity(0.24)))
                context.stroke(Path(frame), with: .color(tint), lineWidth: max(10, short * 0.016))
            }
        }
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }
}

private struct ComicBurst: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        for i in 0..<26 {
            let angle = Double(i) * Double.pi / 13 - 0.35
            let radius = i.isMultiple(of: 2) ? (i.isMultiple(of: 6) ? 1.0 : 0.9) : 0.63
            let point = CGPoint(x: rect.midX + cos(angle) * radius * rect.width / 2,
                                y: rect.midY + sin(angle) * radius * rect.height / 2)
            if i == 0 { p.move(to: point) } else { p.addLine(to: point) }
        }
        p.closeSubpath()
        return p
    }
}

struct VividReminderHeader: View {
    let layout: ReminderLayout
    let feedback: ReminderFeedback
    let reason: CritiqueReason
    let preview: Bool
    let caption: String
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @LocalState private var landed = false

    var body: some View {
        let small = layout.compact
        let s = layout.scale
        let size: CGFloat = small ? 93 : 242 * s
        let holding = feedback.holding
        let show = landed || reduceMotion
        HStack(spacing: small ? 13 : 35 * s) {
            ZStack {
                ComicBurst().fill(holding ? GooseInk.mint : GooseInk.softGold)
                    .overlay(ComicBurst().stroke(GooseInk.ink, style: StrokeStyle(lineWidth: 3 * s, lineJoin: .round)))
                    .scaleEffect(1.12)
                LiveEyedGooseCanvas(smiling: holding, angry: !holding,
                                    tiltDegrees: holding ? 6 : -7, phase: 0.05)
                    .scaleEffect(x: -1, y: 1)
            }
            .frame(width: size, height: size)
            .scaleEffect(show ? 1 : 0.70)
            .rotationEffect(.degrees(show ? 0 : -14))
            .onAppear {
                guard !reduceMotion else { landed = true; return }
                withAnimation(.spring(duration: 0.38, bounce: 0.36)) { landed = true }
            }
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: small ? 3 : 10 * s) {
                HStack(spacing: 6) {
                    Label(preview ? "静音预览" : holding ? "姿势到位" : "大鹅暴击",
                          systemImage: holding ? "checkmark.circle.fill" : "bolt.fill")
                        .labelStyle(.titleAndIcon)
                        .font(.system(size: small ? 11 : 16 * s, weight: .heavy))
                        .foregroundStyle(GooseInk.ink)
                        .padding(.horizontal, small ? 7 : 13 * s)
                        .padding(.vertical, small ? 2 : 5 * s)
                        .background(holding ? GooseInk.mint : GooseInk.softGold,
                                    in: RoundedRectangle(cornerRadius: small ? 5 : 8))
                        .fixedSize()
                    if small && !preview && !holding {
                        Text(caption).font(.system(size: 11, weight: .semibold))
                            .lineLimit(1).help(caption)
                    }
                }
                Text(holding ? feedback.title : reason.strongCue)
                    .font(.system(size: small ? 31 : 81 * s, weight: .black))
                    .tracking(-1.0 * s)
                    .lineLimit(1).minimumScaleFactor(0.8)
                    .shadow(color: .black.opacity(0.42), radius: 0, x: 2 * s, y: 4 * s)
                    .accessibilityAddTraits(.isHeader)
                Text(holding ? "肩膀放松，保持自然呼吸。" : reason.guidance.detail)
                    .font(.system(size: small ? 12 : 21 * s, weight: .semibold))
                    .lineLimit(1).minimumScaleFactor(0.8)
            }
            .foregroundStyle(GooseInk.paper)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.leading, small ? 12 : 36 * s)
        .padding(.trailing, small ? 37 : 55 * s)
        .padding(.vertical, small ? 6 : 17 * s)
        .background(DeskDots().opacity(0.72))
        .background(feedback.panel.animation(.easeInOut(duration: 0.24), value: holding))
    }
}
