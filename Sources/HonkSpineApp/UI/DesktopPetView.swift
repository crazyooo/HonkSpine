import AppKit
import SwiftUI
import HonkSpineCore

/// The website, the two desktop pets and the posters share a single drawing.
/// The transparent layers are cached once. Only the expression changes per frame.
struct LiveEyedGooseCanvas: View {
    var pupilOffset: CGSize = .zero
    var blinking = false
    var smiling = false
    var angry = false
    var warning = false
    var sleeping = false
    var sunglasses = false
    var crown = false
    var halo = false
    var tiltDegrees: Double = 0
    var phase: Double = 0

    private static let layers = ["body", "face", "bill", "cap"].compactMap { name -> NSImage? in
        guard let url = Bundle.main.url(forResource: "pet-" + name, withExtension: "png") else { return nil }
        return NSImage(contentsOf: url)
    }
    static var ready: Bool { layers.count == 4 }
    private let ink = GooseInk.ink
    private let danger = Color(red: 0.87, green: 0.12, blue: 0.1)
    private let rect = CGRect(x: 0, y: 0, width: 640, height: 640)

    var body: some View {
        Canvas { ctx, size in
            let scale = min(size.width, size.height) / 676
            ctx.translateBy(x: size.width / 2, y: size.height / 2)
            ctx.scaleBy(x: scale, y: scale)
            ctx.translateBy(x: -320, y: -314)
            guard Self.ready else {
                if let fallback = GooseInk.mascot {
                    ctx.draw(Image(nsImage: fallback), in: rect)
                } else {
                    ctx.draw(Text("🪿").font(.system(size: 420)), at: CGPoint(x: 320, y: 320))
                }
                return
            }
            if halo {
                let glow = Path(ellipseIn: CGRect(x: 0, y: 0, width: 640, height: 640))
                ctx.fill(glow, with: .radialGradient(
                    Gradient(colors: [GooseInk.gold.opacity(0.75), .clear]),
                    center: CGPoint(x: 320, y: 320), startRadius: 100, endRadius: 320))
                let ring = Path(ellipseIn: CGRect(x: 43, y: 40, width: 554, height: 554))
                ctx.stroke(ring, with: .color(GooseInk.gold),
                           style: StrokeStyle(lineWidth: 14, dash: [40, 20], dashPhase: CGFloat(phase * 65)))
            }
            ctx.fill(Path(ellipseIn: CGRect(x: 90, y: 595, width: 440, height: 36)), with: .color(.black.opacity(0.22)))
            ctx.draw(Image(nsImage: Self.layers[0]), in: rect)
            ctx.translateBy(x: 336, y: 323)
            ctx.rotate(by: .degrees(tiltDegrees))
            ctx.translateBy(x: -336, y: -323)
            ctx.draw(Image(nsImage: Self.layers[1]), in: rect)
            for (i, center) in [CGPoint(x: 244, y: 179), CGPoint(x: 340, y: 183)].enumerated() {
                drawEye(&ctx, center: center, left: i == 0)
            }
            var bill = rect
            if angry {
                // A wider honk, anchored at the bridge of the beak.
                let factor = 1.21 + 0.09 * sin(phase * 21)
                bill.origin.y = (1 - factor) * 194
                bill.size.height *= factor
            }
            ctx.draw(Image(nsImage: Self.layers[2]), in: bill)
            if sunglasses && !sleeping { drawShades(&ctx) }
            ctx.draw(Image(nsImage: Self.layers[3]), in: rect)
            if crown { drawCrown(&ctx) }
            if angry || warning {
                var marks = Path()
                marks.move(to: CGPoint(x: 501, y: 74))
                marks.addLine(to: CGPoint(x: 536, y: 28))
                marks.move(to: CGPoint(x: 531, y: 112))
                marks.addLine(to: CGPoint(x: 587, y: 101))
                ctx.stroke(marks, with: .color(angry ? danger : GooseInk.gold),
                           style: StrokeStyle(lineWidth: 23, lineCap: .round))
            }
        }
    }

    private func drawEye(_ ctx: inout GraphicsContext, center: CGPoint, left: Bool) {
        let x = center.x, y = center.y
        let stroke = StrokeStyle(lineWidth: 14, lineCap: .round)
        if sleeping || smiling || blinking {
            var lid = Path()
            lid.move(to: CGPoint(x: x - 30, y: y))
            lid.addQuadCurve(to: CGPoint(x: x + 30, y: y),
                             control: CGPoint(x: x, y: y + (sleeping ? 34 : smiling ? -44 : 0)))
            ctx.stroke(lid, with: .color(ink), style: stroke)
            return
        }
        let width: CGFloat = left ? 74 : 90
        let eye = Path(ellipseIn: CGRect(x: x - width / 2, y: y - 50, width: width, height: 100))
        ctx.fill(eye, with: .color(.white))
        ctx.stroke(eye, with: .color(ink), lineWidth: 8)
        let px = x - (left ? 3 : 7) + 2.7 * pupilOffset.width
        let py = y + 4 + 3 * pupilOffset.height
        let radius: CGFloat = left ? 18 : 22
        let pupil = Path(ellipseIn: CGRect(x: px - radius, y: py - 28, width: radius * 2, height: 56))
        ctx.fill(pupil, with: .color(angry ? danger : ink))
        ctx.fill(Path(ellipseIn: CGRect(x: px, y: py - 19, width: 14, height: 14)), with: .color(.white))
        let sign: CGFloat = left ? 1 : -1
        let end: CGFloat = angry ? 2 : warning ? -8 : -18
        var brow = Path()
        brow.move(to: CGPoint(x: x - sign * width * 0.51, y: y - 38))
        brow.addQuadCurve(to: CGPoint(x: x + sign * width * 0.38, y: y + end),
                          control: CGPoint(x: x, y: y - 37))
        ctx.stroke(brow, with: .color(ink), style: stroke)
    }

    private func drawShades(_ ctx: inout GraphicsContext) {
        for rect in [CGRect(x: 193, y: 146, width: 94, height: 83), CGRect(x: 293, y: 146, width: 112, height: 91)] {
            let lens = Path(roundedRect: rect, cornerRadius: 27)
            ctx.fill(lens, with: .color(ink.opacity(0.85)))
            ctx.stroke(lens, with: .color(ink), lineWidth: 11)
            var glint = Path()
            glint.move(to: CGPoint(x: rect.minX + 23, y: 190))
            glint.addLine(to: CGPoint(x: rect.minX + 43, y: 170))
            glint.move(to: CGPoint(x: rect.minX + 36, y: 203))
            glint.addLine(to: CGPoint(x: rect.minX + 66, y: 173))
            ctx.stroke(glint, with: .color(.white.opacity(0.88)), style: StrokeStyle(lineWidth: 8, lineCap: .round))
        }
        ctx.fill(Path(roundedRect: CGRect(x: 183, y: 141, width: 239, height: 20), cornerRadius: 6), with: .color(ink))
    }

    private func drawCrown(_ ctx: inout GraphicsContext) {
        var crownShape = Path()
        crownShape.move(to: CGPoint(x: 247, y: 78))
        for point in [CGPoint(x: 228, y: -4), CGPoint(x: 289, y: 31),
                      CGPoint(x: 335, y: -12), CGPoint(x: 371, y: 41),
                      CGPoint(x: 435, y: 13), CGPoint(x: 406, y: 98)] {
            crownShape.addLine(to: point)
        }
        crownShape.closeSubpath()
        ctx.fill(crownShape, with: .color(GooseInk.gold))
        ctx.stroke(crownShape, with: .color(ink), style: StrokeStyle(lineWidth: 12, lineJoin: .round))
        ctx.fill(Path(ellipseIn: CGRect(x: 316, y: 38, width: 27, height: 27)), with: .color(danger))
    }
}

struct DesktopPetView: View {
    @ObservedObject var model: AppCoordinator

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { timeline in
            let nowDate = timeline.date
            let t = nowDate.timeIntervalSinceReferenceDate
            let sinceBubble = nowDate.timeIntervalSince(model.petBubbleAt)
            let showBubble = sinceBubble < 3.4 && !model.petBubbleText.isEmpty
            let sinceShake = nowDate.timeIntervalSince(model.shakenAt)
            let sinceParry = nowDate.timeIntervalSince(model.parryAt)
            let sinceRecover = nowDate.timeIntervalSince(model.recoveredAt)

            let critical = model.state == .critical || model.simulated || (showBubble && model.petBubbleKind == .annoyed)
            let warning = model.state == .warning && !critical
            let smiling = showBubble && (model.petBubbleKind == .love || model.petBubbleKind == .parry || model.petBubbleKind == .stretch || model.petBubbleKind == .bribed)
            let sleeping = model.state.sleeping && !critical && !smiling

            // Natural periodic blink (~140ms every 4.2s)
            let blinkPhase = t.truncatingRemainder(dividingBy: 4.2)
            let blinking = blinkPhase > 4.05

            // Real-time mouse eye tracking relative to the pet's screen coordinates!
            let mouse = NSEvent.mouseLocation
            let dx = mouse.x - model.petCenterOnScreen.x
            let dy = -(mouse.y - model.petCenterOnScreen.y) // flip Y from Cocoa bottom-left to SwiftUI top-left
            let dist = hypot(dx, dy)
            let maxOffset: CGFloat = critical ? 3.2 : 4.6
            let scale = dist > 1 ? min(1.0, dist / 260.0) : 0
            // When warning or critical, occasionally stare dead-center straight at the user!
            let pupilOffset: CGSize = (critical || warning)
                ? CGSize(width: sin(t * 10) * 0.8, height: -0.5)
                : CGSize(width: (dx / max(1, dist)) * maxOffset * scale,
                         height: (dy / max(1, dist)) * maxOffset * scale)

            let breath = sin(t * 2.4)
            let streak = model.snapshot?.streak ?? 0
            let hasSunglasses = streak >= 300
            let hasCrown = streak >= 900
            let hasHalo = streak >= 1800

            VStack(spacing: 2) {
                // Top dynamic status / interaction bubble
                ZStack {
                    if let cd = model.warningCountdown, warning {
                        HStack(spacing: 4) {
                            Text("💣")
                            Text(String(format: "%.0fs 暴击！", ceil(cd)))
                                .font(.system(size: 11, weight: .black, design: .monospaced))
                        }
                        .padding(.horizontal, 9).padding(.vertical, 4)
                        .background(Color(red: 0.96, green: 0.24, blue: 0.24).opacity(0.92), in: Capsule())
                        .foregroundStyle(.white)
                        .scaleEffect(1.0 + 0.06 * sin(t * 14))
                    } else if showBubble {
                        Text(model.petBubbleText)
                            .font(.system(size: 10.5, weight: .bold))
                            .lineLimit(1)
                            .padding(.horizontal, 9).padding(.vertical, 4)
                            .background(bubbleBackground, in: Capsule())
                            .foregroundStyle(.white)
                    } else if sleeping {
                        Text("Zzz")
                            .font(.system(size: 11, weight: .bold, design: .rounded))
                            .foregroundStyle(.white.opacity(0.65))
                            .offset(y: sin(t * 2) * 3)
                    } else {
                        Color.clear.frame(height: 22)
                    }
                }
                .frame(height: 24)

                // Floating hearts when loved/petted
                ZStack {
                    LiveEyedGooseCanvas(
                        pupilOffset: pupilOffset,
                        blinking: blinking,
                        smiling: smiling,
                        angry: critical,
                        warning: warning,
                        sleeping: sleeping,
                        sunglasses: hasSunglasses,
                        crown: hasCrown,
                        halo: hasHalo,
                        tiltDegrees: warning ? (-8 + breath * 3) : (smiling ? sin(t * 10) * 5 : (dx > 0 ? min(5, dx / 220) : max(-5, dx / 220))),
                        phase: t
                    )
                    .frame(width: 126, height: 126)
                    .scaleEffect(x: 1, y: 1 + breath * 0.024, anchor: .bottom)
                    .offset(
                        x: sinceShake < 0.7 ? sin(sinceShake * 68) * 6 : 0,
                        y: (sinceParry < 0.8 || sinceRecover < 0.7) ? -abs(sin(min(sinceParry, sinceRecover) * 9)) * 12 : 0
                    )
                    .opacity(sleeping ? 0.75 : 1.0)

                    if showBubble && model.petBubbleKind == .love && sinceBubble < 1.6 {
                        HStack(spacing: 14) {
                            Text("💖").offset(y: -sinceBubble * 26)
                            Text("✨").offset(y: -sinceBubble * 34)
                        }
                        .font(.system(size: 15))
                        .opacity(max(0, 1.0 - sinceBubble / 1.5))
                        .offset(y: -36)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .accessibilityLabel("大鹅督察，" + model.state.rawValue)
    }

    private var bubbleBackground: Color {
        switch model.petBubbleKind {
        case .parry: return Color(red: 0.92, green: 0.65, blue: 0.12).opacity(0.95)
        case .annoyed: return Color(red: 0.92, green: 0.24, blue: 0.26).opacity(0.95)
        case .love: return Color(red: 0.92, green: 0.36, blue: 0.58).opacity(0.92)
        case .bribed: return Color(red: 0.85, green: 0.62, blue: 0.15).opacity(0.92)
        case .stretch: return Color(red: 0.16, green: 0.76, blue: 0.50).opacity(0.95)
        case .none: return Color.black.opacity(0.75)
        }
    }
}
