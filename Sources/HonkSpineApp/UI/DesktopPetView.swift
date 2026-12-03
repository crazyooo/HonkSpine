import AppKit
import SwiftUI
import HonkSpineCore

private struct LiveEyedGooseCanvas: View {
    let pupilOffset: CGSize
    let blinking: Bool
    let smiling: Bool
    let angry: Bool
    let warning: Bool
    let sleeping: Bool
    let sunglasses: Bool
    let crown: Bool
    let halo: Bool
    let tiltDegrees: Double
    let phase: Double

    var body: some View {
        Canvas { ctx, size in
            let w = size.width
            let h = size.height
            let s = min(w, h) / 140.0
            ctx.translateBy(x: (w - 140 * s) / 2, y: (h - 140 * s) / 2)
            ctx.scaleBy(x: s, y: s)

            let outline = Color(red: 0.16, green: 0.18, blue: 0.22)
            let cream = angry
                ? Color(red: 1.0, green: 0.90, blue: 0.88)
                : (warning ? Color(red: 1.0, green: 0.96, blue: 0.88) : Color(red: 0.99, green: 0.98, blue: 0.94))
            let orange = Color(red: 0.98, green: 0.56, blue: 0.16)
            let bowGreen = Color(red: 0.12, green: 0.45, blue: 0.38)

            // 30m+ Sacred golden halo behind goose
            if halo {
                let glow = CGRect(x: 16, y: 12, width: 108, height: 108)
                ctx.fill(Path(ellipseIn: glow),
                         with: .radialGradient(
                            Gradient(colors: [Color(red: 1.0, green: 0.84, blue: 0.25).opacity(0.32), .clear]),
                            center: CGPoint(x: 70, y: 66), startRadius: 12, endRadius: 56
                         ))
                ctx.stroke(Path(ellipseIn: CGRect(x: 24, y: 18, width: 92, height: 92)),
                           with: .color(Color(red: 1.0, green: 0.84, blue: 0.28).opacity(0.65)),
                           style: StrokeStyle(lineWidth: 2, dash: [8, 5], dashPhase: CGFloat(phase * 14)))
            }

            // Ground shadow
            ctx.fill(Path(ellipseIn: CGRect(x: 34, y: 120, width: 72, height: 12)),
                     with: .color(.black.opacity(0.22)))

            // Feet
            for fx in [48.0, 74.0] {
                var foot = Path()
                foot.move(to: CGPoint(x: fx + 6, y: 110))
                foot.addLine(to: CGPoint(x: fx + 6, y: 121))
                foot.addLine(to: CGPoint(x: fx - 2, y: 124))
                foot.addLine(to: CGPoint(x: fx + 18, y: 124))
                foot.addLine(to: CGPoint(x: fx + 12, y: 118))
                foot.addLine(to: CGPoint(x: fx + 12, y: 110))
                foot.closeSubpath()
                ctx.fill(foot, with: .color(orange))
                ctx.stroke(foot, with: .color(outline), style: StrokeStyle(lineWidth: 2.6, lineJoin: .round))
            }

            // Chubby front-facing goose body
            let bodyRect = CGRect(x: 32, y: 68, width: 76, height: 50)
            let bodyPath = Path(ellipseIn: bodyRect)
            ctx.fill(bodyPath, with: .color(cream))
            ctx.stroke(bodyPath, with: .color(outline), lineWidth: 3.4)

            // Cute side wings
            var leftWing = Path()
            leftWing.move(to: CGPoint(x: 35, y: 82))
            leftWing.addQuadCurve(to: CGPoint(x: 42, y: 108), control: CGPoint(x: 22, y: 96))
            leftWing.addQuadCurve(to: CGPoint(x: 46, y: 86), control: CGPoint(x: 50, y: 100))
            ctx.fill(leftWing, with: .color(Color(red: 0.90, green: 0.90, blue: 0.84)))
            ctx.stroke(leftWing, with: .color(outline), style: StrokeStyle(lineWidth: 2.4, lineCap: .round, lineJoin: .round))

            var rightWing = Path()
            rightWing.move(to: CGPoint(x: 105, y: 82))
            rightWing.addQuadCurve(to: CGPoint(x: 98, y: 108), control: CGPoint(x: 118, y: 96))
            rightWing.addQuadCurve(to: CGPoint(x: 94, y: 86), control: CGPoint(x: 90, y: 100))
            ctx.fill(rightWing, with: .color(Color(red: 0.90, green: 0.90, blue: 0.84)))
            ctx.stroke(rightWing, with: .color(outline), style: StrokeStyle(lineWidth: 2.4, lineCap: .round, lineJoin: .round))

            // Neck + Head group (with slight expressive tilt)
            ctx.drawLayer { headCtx in
                headCtx.translateBy(x: 70, y: 76)
                headCtx.rotate(by: .degrees(tiltDegrees))
                headCtx.translateBy(x: -70, y: -76)

                // Neck column
                let neckRect = CGRect(x: 52, y: 48, width: 36, height: 34)
                headCtx.fill(Path(roundedRect: neckRect, cornerRadius: 14), with: .color(cream))
                var neckEdges = Path()
                neckEdges.move(to: CGPoint(x: 53, y: 54)); neckEdges.addLine(to: CGPoint(x: 52, y: 77))
                neckEdges.move(to: CGPoint(x: 87, y: 54)); neckEdges.addLine(to: CGPoint(x: 88, y: 77))
                headCtx.stroke(neckEdges, with: .color(outline), style: StrokeStyle(lineWidth: 3.4, lineCap: .round))

                // Bow tie on neck
                var bow = Path()
                bow.move(to: CGPoint(x: 70, y: 76))
                bow.addLine(to: CGPoint(x: 55, y: 69)); bow.addLine(to: CGPoint(x: 55, y: 83)); bow.closeSubpath()
                bow.move(to: CGPoint(x: 70, y: 76))
                bow.addLine(to: CGPoint(x: 85, y: 69)); bow.addLine(to: CGPoint(x: 85, y: 83)); bow.closeSubpath()
                headCtx.fill(bow, with: .color(bowGreen))
                headCtx.stroke(bow, with: .color(outline), style: StrokeStyle(lineWidth: 2.0, lineJoin: .round))
                headCtx.fill(Path(ellipseIn: CGRect(x: 66.5, y: 72.5, width: 7, height: 7)), with: .color(Color(red: 0.99, green: 0.74, blue: 0.22)))

                // Round expressive front-facing head
                let headRect = CGRect(x: 38, y: 18, width: 64, height: 54)
                headCtx.fill(Path(ellipseIn: headRect), with: .color(cream))
                headCtx.stroke(Path(ellipseIn: headRect), with: .color(outline), lineWidth: 3.4)

                // Cheeks (blush)
                let blushColor = angry ? Color(red: 0.98, green: 0.34, blue: 0.34).opacity(0.65)
                                       : (smiling ? Color(red: 1.0, green: 0.48, blue: 0.62).opacity(0.60)
                                                  : Color(red: 0.98, green: 0.68, blue: 0.56).opacity(0.45))
                headCtx.fill(Path(ellipseIn: CGRect(x: 42, y: 47, width: 12, height: 7)), with: .color(blushColor))
                headCtx.fill(Path(ellipseIn: CGRect(x: 86, y: 47, width: 12, height: 7)), with: .color(blushColor))

                // MARK: - Live Tracking Eyes (Dual Big Expressive Eyes!)
                let leftEyeCenter = CGPoint(x: 56, y: 40)
                let rightEyeCenter = CGPoint(x: 84, y: 40)
                let eyeRadius: CGFloat = 10.5

                for (idx, center) in [leftEyeCenter, rightEyeCenter].enumerated() {
                    if sleeping {
                        // Sleeping closed U_U eyes
                        var lid = Path()
                        lid.move(to: CGPoint(x: center.x - 8, y: center.y + 1))
                        lid.addQuadCurve(to: CGPoint(x: center.x + 8, y: center.y + 1), control: CGPoint(x: center.x, y: center.y + 9))
                        headCtx.stroke(lid, with: .color(outline), style: StrokeStyle(lineWidth: 2.8, lineCap: .round))
                    } else if smiling {
                        // Happy curved ^ ^ eyes
                        var arc = Path()
                        arc.move(to: CGPoint(x: center.x - 8, y: center.y + 2))
                        arc.addQuadCurve(to: CGPoint(x: center.x + 8, y: center.y + 2), control: CGPoint(x: center.x, y: center.y - 8))
                        headCtx.stroke(arc, with: .color(outline), style: StrokeStyle(lineWidth: 3.0, lineCap: .round))
                    } else if blinking {
                        var line = Path()
                        line.move(to: CGPoint(x: center.x - 9, y: center.y))
                        line.addLine(to: CGPoint(x: center.x + 9, y: center.y))
                        headCtx.stroke(line, with: .color(outline), style: StrokeStyle(lineWidth: 2.8, lineCap: .round))
                    } else {
                        // Big crisp white sclera
                        let scleraRect = CGRect(x: center.x - eyeRadius, y: center.y - eyeRadius, width: eyeRadius * 2, height: eyeRadius * 2)
                        headCtx.fill(Path(ellipseIn: scleraRect), with: .color(.white))
                        headCtx.stroke(Path(ellipseIn: scleraRect), with: .color(outline), lineWidth: 2.4)

                        // Pupil tracks cursor in real time!
                        let pRadius: CGFloat = angry ? 4.3 : 5.4
                        let px = center.x + pupilOffset.width
                        let py = center.y + pupilOffset.height
                        let pupilRect = CGRect(x: px - pRadius, y: py - pRadius, width: pRadius * 2, height: pRadius * 2)
                        headCtx.fill(Path(ellipseIn: pupilRect), with: .color(angry ? Color(red: 0.72, green: 0.08, blue: 0.12) : outline))

                        // Crisp catchlight dot inside pupil so eyes look truly alive
                        headCtx.fill(Path(ellipseIn: CGRect(x: px - pRadius * 0.45, y: py - pRadius * 0.55, width: 3.0, height: 3.0)),
                                     with: .color(.white))

                        // Fierce eyebrows when warning or angry
                        if angry || warning {
                            var brow = Path()
                            if idx == 0 {
                                brow.move(to: CGPoint(x: center.x - 10, y: center.y - 11))
                                brow.addLine(to: CGPoint(x: center.x + 8, y: center.y - (angry ? 5 : 7)))
                            } else {
                                brow.move(to: CGPoint(x: center.x + 10, y: center.y - 11))
                                brow.addLine(to: CGPoint(x: center.x - 8, y: center.y - (angry ? 5 : 7)))
                            }
                            headCtx.stroke(brow, with: .color(outline), style: StrokeStyle(lineWidth: 3.4, lineCap: .round))
                        }
                    }
                }

                // 5m+ Combo Equipment: Cool Sunglasses (semi-translucent so you still feel the eyes watching!)
                if sunglasses && !sleeping {
                    let leftLens = CGRect(x: 44, y: 31, width: 23, height: 17)
                    let rightLens = CGRect(x: 73, y: 31, width: 23, height: 17)
                    headCtx.fill(Path(roundedRect: leftLens, cornerRadius: 5), with: .color(Color.black.opacity(0.68)))
                    headCtx.fill(Path(roundedRect: rightLens, cornerRadius: 5), with: .color(Color.black.opacity(0.68)))
                    headCtx.stroke(Path(roundedRect: leftLens, cornerRadius: 5), with: .color(outline), lineWidth: 2.2)
                    headCtx.stroke(Path(roundedRect: rightLens, cornerRadius: 5), with: .color(outline), lineWidth: 2.2)
                    var bridge = Path()
                    bridge.move(to: CGPoint(x: 67, y: 38)); bridge.addLine(to: CGPoint(x: 73, y: 38))
                    headCtx.stroke(bridge, with: .color(outline), lineWidth: 2.4)
                    // Lens glint
                    var glint = Path()
                    glint.move(to: CGPoint(x: 49, y: 34)); glint.addLine(to: CGPoint(x: 54, y: 44))
                    glint.move(to: CGPoint(x: 78, y: 34)); glint.addLine(to: CGPoint(x: 83, y: 44))
                    headCtx.stroke(glint, with: .color(.white.opacity(0.45)), style: StrokeStyle(lineWidth: 2, lineCap: .round))
                }

                // Cute orange goose beak (opens wide for HONK when angry!)
                if angry {
                    let openBeak = Path(ellipseIn: CGRect(x: 58, y: 49, width: 24, height: 17))
                    headCtx.fill(openBeak, with: .color(Color(red: 0.78, green: 0.16, blue: 0.18)))
                    headCtx.stroke(openBeak, with: .color(outline), lineWidth: 2.6)
                    let upperBeak = Path(roundedRect: CGRect(x: 56, y: 46, width: 28, height: 9), cornerRadius: 4.5)
                    headCtx.fill(upperBeak, with: .color(orange))
                    headCtx.stroke(upperBeak, with: .color(outline), lineWidth: 2.4)
                } else {
                    let beak = Path(roundedRect: CGRect(x: 57, y: 50, width: 26, height: 11), cornerRadius: 5.5)
                    headCtx.fill(beak, with: .color(orange))
                    headCtx.stroke(beak, with: .color(outline), lineWidth: 2.6)
                    // Little nostrils
                    headCtx.fill(Path(ellipseIn: CGRect(x: 65, y: 53.5, width: 2.2, height: 2.2)), with: .color(outline))
                    headCtx.fill(Path(ellipseIn: CGRect(x: 72.5, y: 53.5, width: 2.2, height: 2.2)), with: .color(outline))
                }

                // 15m+ Combo Equipment: Golden Crown
                if crown {
                    var c = Path()
                    c.move(to: CGPoint(x: 54, y: 20))
                    c.addLine(to: CGPoint(x: 52, y: 5))
                    c.addLine(to: CGPoint(x: 63, y: 12))
                    c.addLine(to: CGPoint(x: 70, y: 3))
                    c.addLine(to: CGPoint(x: 77, y: 12))
                    c.addLine(to: CGPoint(x: 88, y: 5))
                    c.addLine(to: CGPoint(x: 86, y: 20))
                    c.closeSubpath()
                    headCtx.fill(c, with: .color(Color(red: 1.0, green: 0.80, blue: 0.18)))
                    headCtx.stroke(c, with: .color(outline), style: StrokeStyle(lineWidth: 2.2, lineJoin: .round))
                }

                // Anger sparks when critical/annoyed
                if angry {
                    var spark = Path()
                    spark.move(to: CGPoint(x: 99, y: 14)); spark.addLine(to: CGPoint(x: 108, y: 8))
                    spark.move(to: CGPoint(x: 105, y: 24)); spark.addLine(to: CGPoint(x: 115, y: 21))
                    headCtx.stroke(spark, with: .color(Color(red: 1.0, green: 0.28, blue: 0.28)), style: StrokeStyle(lineWidth: 3.2, lineCap: .round))
                }
            }
        }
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
