import AVFoundation
import SwiftUI
import HonkSpineCore

private struct CameraPreviewView: NSViewRepresentable {
    let session: AVCaptureSession

    final class PreviewHostView: NSView {
        let previewLayer = AVCaptureVideoPreviewLayer()
        override init(frame frameRect: NSRect) {
            super.init(frame: frameRect)
            wantsLayer = true
            previewLayer.videoGravity = .resizeAspect
            layer?.addSublayer(previewLayer)
        }
        @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }
        override func layout() {
            super.layout()
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            previewLayer.frame = bounds
            if let conn = previewLayer.connection, conn.isVideoMirroringSupported {
                conn.automaticallyAdjustsVideoMirroring = false
                conn.isVideoMirrored = true
            }
            CATransaction.commit()
        }
    }

    func makeNSView(context: Context) -> PreviewHostView {
        let view = PreviewHostView()
        view.previewLayer.session = session
        return view
    }

    func updateNSView(_ nsView: PreviewHostView, context: Context) {
        if nsView.previewLayer.session !== session {
            nsView.previewLayer.session = session
        }
        if let conn = nsView.previewLayer.connection, conn.isVideoMirroringSupported {
            conn.automaticallyAdjustsVideoMirroring = false
            conn.isVideoMirrored = true
        }
    }
}

private struct PostureHUDOverlay: View {
    let overlay: VisionOverlay?
    let baseline: CalibrationBaseline?
    let geometry: Geometry?
    let sensitivity: Sensitivity
    let layout: DeskLayout
    let state: PostureState
    let calibrating: Bool
    let countdown: Int

    private var accentColor: Color {
        switch state {
        case .critical: return Color(red: 0.96, green: 0.28, blue: 0.30)
        case .warning: return Color(red: 0.98, green: 0.72, blue: 0.18)
        case .good: return Color(red: 0.19, green: 0.85, blue: 0.52)
        default: return Color(red: 0.38, green: 0.78, blue: 0.98)
        }
    }

    var body: some View {
        Canvas { ctx, size in
            let w = size.width
            let h = size.height

            // 1. Calibration safe band + baseline reference line + slouch red line
            if let b = baseline {
                let sideMode = (layout == .sideDisplay) || (b.faceOnly == true) || abs(b.yawDeg) >= 15 || (geometry?.ipdUnstable == true)
                let refVisionY = sideMode ? b.faceMidY : b.eyeCenterY
                let baseY = CGFloat(1.0 - refVisionY) * h
                let redVisionY = sideMode
                    ? (b.faceMidY - sensitivity.limits.slouch * b.faceHeight)
                    : (b.eyeCenterY - sensitivity.limits.slouch * b.ipd)
                let redY = min(h - 6, max(baseY + 8, CGFloat(1.0 - redVisionY) * h))

                // Safe zone band between baseline line and red line
                let bandRect = CGRect(x: 0, y: max(0, baseY - 12), width: w, height: max(8, redY - max(0, baseY - 12)))
                ctx.fill(Path(bandRect), with: .color(Color(red: 0.18, green: 0.85, blue: 0.52).opacity(0.11)))

                // Green dashed baseline line
                var greenLine = Path()
                greenLine.move(to: CGPoint(x: 8, y: baseY))
                greenLine.addLine(to: CGPoint(x: w - 8, y: baseY))
                ctx.stroke(greenLine, with: .color(Color(red: 0.22, green: 0.92, blue: 0.56).opacity(0.9)),
                           style: StrokeStyle(lineWidth: 1.5, dash: [6, 4]))

                // Red dashed slouch limit line
                var redLine = Path()
                redLine.move(to: CGPoint(x: 8, y: redY))
                redLine.addLine(to: CGPoint(x: w - 8, y: redY))
                ctx.stroke(redLine, with: .color(Color(red: 0.98, green: 0.32, blue: 0.34).opacity(0.85)),
                           style: StrokeStyle(lineWidth: 1.4, dash: [4, 4]))

                ctx.draw(Text(sideMode ? "标准基准线" : "标准眼线").font(.system(size: 10, weight: .semibold)).foregroundStyle(Color(red: 0.35, green: 0.96, blue: 0.64)),
                         at: CGPoint(x: 38, y: max(12, baseY - 9)))
                ctx.draw(Text("塌腰警戒线").font(.system(size: 10, weight: .semibold)).foregroundStyle(Color(red: 1.0, green: 0.45, blue: 0.45)),
                         at: CGPoint(x: 39, y: min(h - 10, redY + 9)))

                if let baseShoulderY = b.shoulderMidY {
                    let sy = CGFloat(1.0 - baseShoulderY) * h
                    var sLine = Path()
                    sLine.move(to: CGPoint(x: 8, y: sy))
                    sLine.addLine(to: CGPoint(x: w - 8, y: sy))
                    ctx.stroke(sLine, with: .color(Color(red: 0.30, green: 0.84, blue: 1.0).opacity(0.65)),
                               style: StrokeStyle(lineWidth: 1.2, dash: [5, 4]))
                    ctx.draw(Text("标准肩线").font(.system(size: 9.5, weight: .semibold)).foregroundStyle(Color(red: 0.40, green: 0.88, blue: 1.0)),
                             at: CGPoint(x: w - 34, y: max(12, sy - 9)))
                }
            } else {
                // Uncalibrated center target guide
                let guide = CGRect(x: w * 0.28, y: h * 0.16, width: w * 0.44, height: h * 0.58)
                ctx.stroke(Path(roundedRect: guide, cornerRadius: 14),
                           with: .color(Color(red: 0.36, green: 0.82, blue: 1.0).opacity(0.65)),
                           style: StrokeStyle(lineWidth: 1.5, dash: [7, 5]))
            }

            // 2. Live mirrored face tactical brackets & eye markers
            if let box = overlay?.faceBox {
                let rect = CGRect(
                    x: (1.0 - box.maxX) * w,
                    y: (1.0 - box.maxY) * h,
                    width: box.width * w,
                    height: box.height * h
                )
                let corner = min(18, rect.width * 0.22)
                var corners = Path()
                // Top-left
                corners.move(to: CGPoint(x: rect.minX, y: rect.minY + corner))
                corners.addLine(to: CGPoint(x: rect.minX, y: rect.minY))
                corners.addLine(to: CGPoint(x: rect.minX + corner, y: rect.minY))
                // Top-right
                corners.move(to: CGPoint(x: rect.maxX - corner, y: rect.minY))
                corners.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
                corners.addLine(to: CGPoint(x: rect.maxX, y: rect.minY + corner))
                // Bottom-left
                corners.move(to: CGPoint(x: rect.minX, y: rect.maxY - corner))
                corners.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
                corners.addLine(to: CGPoint(x: rect.minX + corner, y: rect.maxY))
                // Bottom-right
                corners.move(to: CGPoint(x: rect.maxX - corner, y: rect.maxY))
                corners.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
                corners.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - corner))
                ctx.stroke(corners, with: .color(accentColor), style: StrokeStyle(lineWidth: 2.5, lineCap: .round))

                if let left = overlay?.leftEye, let right = overlay?.rightEye {
                    let p1 = CGPoint(x: (1.0 - left.x) * w, y: (1.0 - left.y) * h)
                    let p2 = CGPoint(x: (1.0 - right.x) * w, y: (1.0 - right.y) * h)
                    var eyeLine = Path()
                    eyeLine.move(to: p1); eyeLine.addLine(to: p2)
                    ctx.stroke(eyeLine, with: .color(accentColor.opacity(0.95)), lineWidth: 2)
                    for pt in [p1, p2] {
                        let dot = CGRect(x: pt.x - 4, y: pt.y - 4, width: 8, height: 8)
                        ctx.fill(Path(ellipseIn: dot), with: .color(accentColor))
                        ctx.stroke(Path(ellipseIn: dot.insetBy(dx: -2, dy: -2)), with: .color(.white.opacity(0.8)), lineWidth: 1)
                    }
                    // Current eye center horizontal tick
                    if let curY = overlay?.eyeCenterY {
                        let y = CGFloat(1.0 - curY) * h
                        var tick = Path()
                        tick.move(to: CGPoint(x: rect.minX - 10, y: y))
                        tick.addLine(to: CGPoint(x: rect.minX - 2, y: y))
                        tick.move(to: CGPoint(x: rect.maxX + 2, y: y))
                        tick.addLine(to: CGPoint(x: rect.maxX + 10, y: y))
                        ctx.stroke(tick, with: .color(accentColor), lineWidth: 2.2)
                    }
                }
            }

            // 2.5 Upper-body skeleton (shoulders + neck + spine axis)
            if let lsRaw = overlay?.leftShoulder, let rsRaw = overlay?.rightShoulder {
                let ls = CGPoint(x: (1.0 - lsRaw.x) * w, y: (1.0 - lsRaw.y) * h)
                let rs = CGPoint(x: (1.0 - rsRaw.x) * w, y: (1.0 - rsRaw.y) * h)
                let midShoulder = CGPoint(x: (ls.x + rs.x) / 2, y: (ls.y + rs.y) / 2)
                let neckPt: CGPoint = overlay?.neck.map { CGPoint(x: (1.0 - $0.x) * w, y: (1.0 - $0.y) * h) } ?? midShoulder
                let skeletonColor = (geometry?.reason == .hunchedNeck || geometry?.reason == .unevenShoulders) && (geometry?.deviation ?? 0) >= 1.0
                    ? Color(red: 1.0, green: 0.32, blue: 0.34)
                    : Color(red: 0.32, green: 0.88, blue: 1.0)

                // Shoulder bar
                var shoulderPath = Path()
                shoulderPath.move(to: ls)
                shoulderPath.addLine(to: neckPt)
                shoulderPath.addLine(to: rs)
                ctx.stroke(shoulderPath, with: .color(skeletonColor.opacity(0.92)),
                           style: StrokeStyle(lineWidth: 3.0, lineCap: .round, lineJoin: .round))

                // Spine axis from neck up to eye midpoint
                if let le = overlay?.leftEye, let re = overlay?.rightEye {
                    let eyeMid = CGPoint(x: (1.0 - (le.x + re.x) / 2) * w, y: (1.0 - (le.y + re.y) / 2) * h)
                    var spine = Path()
                    spine.move(to: neckPt)
                    spine.addLine(to: eyeMid)
                    ctx.stroke(spine, with: .color(skeletonColor.opacity(0.85)),
                               style: StrokeStyle(lineWidth: 2.2, lineCap: .round, dash: [5, 3]))
                }

                // Glowing joints
                for pt in [ls, neckPt, rs] {
                    let ring = CGRect(x: pt.x - 6.5, y: pt.y - 6.5, width: 13, height: 13)
                    let core = CGRect(x: pt.x - 3.5, y: pt.y - 3.5, width: 7, height: 7)
                    ctx.fill(Path(ellipseIn: ring), with: .color(skeletonColor.opacity(0.28)))
                    ctx.fill(Path(ellipseIn: core), with: .color(.white))
                    ctx.stroke(Path(ellipseIn: ring), with: .color(skeletonColor), lineWidth: 1.6)
                }
            }

            // 3. Viewfinder outer corner accents
            let m: CGFloat = 10, len: CGFloat = 14
            var frame = Path()
            frame.move(to: CGPoint(x: m, y: m + len)); frame.addLine(to: CGPoint(x: m, y: m)); frame.addLine(to: CGPoint(x: m + len, y: m))
            frame.move(to: CGPoint(x: w - m - len, y: m)); frame.addLine(to: CGPoint(x: w - m, y: m)); frame.addLine(to: CGPoint(x: w - m, y: m + len))
            frame.move(to: CGPoint(x: m, y: h - m - len)); frame.addLine(to: CGPoint(x: m, y: h - m)); frame.addLine(to: CGPoint(x: m + len, y: h - m))
            frame.move(to: CGPoint(x: w - m - len, y: h - m)); frame.addLine(to: CGPoint(x: w - m, y: h - m)); frame.addLine(to: CGPoint(x: w - m, y: h - m - len))
            ctx.stroke(frame, with: .color(.white.opacity(calibrating || countdown > 0 ? 0.85 : 0.35)), lineWidth: 1.5)
        }
    }
}

private struct MeterBar: View {
    let title: String
    let subtitle: String
    let ratio: Double // 1.0 == alert threshold
    let disabled: Bool

    private var barColor: Color {
        if disabled { return .gray.opacity(0.4) }
        if ratio >= 1.0 { return Color(red: 0.96, green: 0.30, blue: 0.32) }
        if ratio >= 0.70 { return Color(red: 0.98, green: 0.72, blue: 0.18) }
        return Color(red: 0.20, green: 0.84, blue: 0.52)
    }

    var body: some View {
        let clamped = max(0, min(ratio / 1.35, 1.0))
        let thresholdPos = 1.0 / 1.35
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(title).font(.system(size: 11, weight: .semibold)).foregroundStyle(.white.opacity(0.9))
                Spacer()
                Text(disabled ? "已降级" : subtitle)
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                    .foregroundStyle(ratio >= 1.0 && !disabled ? Color(red: 1.0, green: 0.45, blue: 0.45) : .white.opacity(0.65))
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.09))
                    Capsule().fill(barColor)
                        .frame(width: max(4, geo.size.width * clamped))
                        .animation(.easeOut(duration: 0.18), value: clamped)
                    // Threshold警戒线 at 100%
                    Rectangle()
                        .fill(Color.white.opacity(0.75))
                        .frame(width: 2, height: 10)
                        .offset(x: geo.size.width * thresholdPos - 1)
                }
            }
            .frame(height: 8)
        }
    }
}

struct MenuBarPopoverView: View {
    @ObservedObject var model: AppCoordinator

    private static let sprites: [String: NSImage] = {
        var result: [String: NSImage] = [:]
        for key in ["good", "warn", "crit"] {
            if let url = Bundle.main.url(forResource: "goose_" + key, withExtension: "png") {
                result[key] = NSImage(contentsOf: url)
            }
        }
        return result
    }()

    private var statusColor: Color {
        if model.simulated || model.state == .critical { return Color(red: 0.96, green: 0.30, blue: 0.32) }
        if model.state == .warning { return Color(red: 0.98, green: 0.72, blue: 0.18) }
        if model.state == .good { return Color(red: 0.20, green: 0.85, blue: 0.52) }
        if model.state.sleeping { return Color(red: 0.55, green: 0.62, blue: 0.74) }
        return Color(red: 0.36, green: 0.78, blue: 0.98)
    }

    private func rankTitle(for level: Int) -> String {
        LeaderboardEngine.rankTitle(for: level)
    }

    private func levelProgress(totalXP: Int) -> (level: Int, current: Int, needed: Int) {
        var level = 1
        var rem = totalXP
        while rem >= GameStatsStore.xpNeededForNextLevel(level) {
            rem -= GameStatsStore.xpNeededForNextLevel(level)
            level += 1
        }
        return (level, rem, GameStatsStore.xpNeededForNextLevel(level))
    }

    var body: some View {
        let s = model.snapshot
        let prog = levelProgress(totalXP: s?.totalXP ?? 0)
        let limits = model.sensitivity.limits
        let g = model.geometry
        let slouchRatio = max(0, (g?.slouch ?? 0) / limits.slouch)
        let zoomRatio = max(0, ((g?.zoom ?? 1) - 1) / (limits.zoom - 1))
        let rollRatio = max(0, (g?.roll ?? 0) / limits.roll)
        let neckRatio = max(0, (g?.neckCollapse ?? 0) / limits.neckCollapse)
        let shoulderTiltRatio = max(0, (g?.shoulderTilt ?? 0) / limits.shoulderTilt)
        let bodyRatio = max(neckRatio, shoulderTiltRatio)
        let bodyActive = g?.bodyPoseActive == true

        HStack(alignment: .top, spacing: 16) {
            // MARK: - Left Stage: Live Camera Viewfinder + Tactical HUD + Live Meters
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    HStack(spacing: 6) {
                        Circle().fill(statusColor).frame(width: 8, height: 8)
                        Text("实时坐姿取景器")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(.white)
                    }
                    Spacer()
                    Text(model.simulated ? "暴击演示中" : model.state.rawValue)
                        .font(.system(size: 11, weight: .semibold))
                        .padding(.horizontal, 10).padding(.vertical, 4)
                        .background(statusColor.opacity(0.18), in: Capsule())
                        .overlay(Capsule().stroke(statusColor.opacity(0.55), lineWidth: 1))
                        .foregroundStyle(statusColor)
                }

                // 4:3 Mirrored Hardware Preview + HUD
                ZStack {
                    RoundedRectangle(cornerRadius: 14)
                        .fill(Color(red: 0.04, green: 0.05, blue: 0.08))

                    if model.cameraRunning {
                        CameraPreviewView(session: model.previewSession)
                            .clipShape(RoundedRectangle(cornerRadius: 14))
                        PostureHUDOverlay(
                            overlay: model.overlay,
                            baseline: model.baselineSnapshot,
                            geometry: model.geometry,
                            sensitivity: model.sensitivity,
                            layout: model.deskLayout,
                            state: model.simulated ? .critical : model.state,
                            calibrating: model.calibrating,
                            countdown: model.countdownSeconds
                        )
                        .clipShape(RoundedRectangle(cornerRadius: 14))

                        if model.stretchStage != .idle {
                            VStack {
                                VStack(spacing: 6) {
                                    HStack {
                                        Text("🧘 大鹅颈椎操 QTE").font(.system(size: 11.5, weight: .black)).foregroundStyle(Color(red: 0.36, green: 0.96, blue: 0.65))
                                        Spacer()
                                        if model.stretchStage != .completed {
                                            Button("退出") { model.cancelStretchGame() }
                                                .buttonStyle(.plain)
                                                .font(.system(size: 10.5, weight: .semibold))
                                                .foregroundStyle(.white.opacity(0.7))
                                        }
                                    }
                                    Text(model.stretchStage.prompt)
                                        .font(.system(size: 12.5, weight: .bold))
                                        .foregroundStyle(.white)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                    if model.stretchStage != .completed {
                                        GeometryReader { geo in
                                            ZStack(alignment: .leading) {
                                                Capsule().fill(Color.white.opacity(0.16))
                                                Capsule().fill(Color(red: 0.28, green: 0.94, blue: 0.58))
                                                    .frame(width: max(4, geo.size.width * CGFloat(model.stretchHoldProgress)))
                                            }
                                        }
                                        .frame(height: 6)
                                    }
                                }
                                .padding(10)
                                .background(.black.opacity(0.78), in: RoundedRectangle(cornerRadius: 11))
                                .overlay(RoundedRectangle(cornerRadius: 11).stroke(Color(red: 0.32, green: 0.92, blue: 0.60).opacity(0.7), lineWidth: 1.2))
                                .padding(10)
                                Spacer()
                            }
                        } else if model.countdownSeconds > 0 {
                            VStack(spacing: 8) {
                                Text("\(model.countdownSeconds)")
                                    .font(.system(size: 64, weight: .black, design: .rounded))
                                    .foregroundStyle(Color(red: 0.32, green: 0.95, blue: 0.62))
                                    .shadow(color: .black.opacity(0.8), radius: 10)
                                Text(model.deskLayout == .sideDisplay
                                     ? "请自然看向你的外接主显示屏并坐直！"
                                     : "请挺直坐好并看向摄像头！")
                                    .font(.system(size: 12.5, weight: .bold))
                                    .padding(.horizontal, 14).padding(.vertical, 7)
                                    .background(.black.opacity(0.78), in: Capsule())
                                    .foregroundStyle(.white)
                            }
                        } else if model.calibrating {
                            VStack {
                                Spacer()
                                Text(model.deskLayout == .sideDisplay
                                     ? "🎯 保持看主显示屏的坐姿，正在锁定基准…"
                                     : "🎯 保持挺直看镜头，正在锁定标准眼线…")
                                    .font(.system(size: 12, weight: .semibold))
                                    .padding(.horizontal, 12).padding(.vertical, 6)
                                    .background(.black.opacity(0.72), in: Capsule())
                                    .foregroundStyle(Color(red: 0.36, green: 0.92, blue: 0.65))
                                    .padding(.bottom, 12)
                            }
                        } else if model.baselineSnapshot == nil {
                            VStack {
                                Spacer()
                                Text(model.deskLayout == .sideDisplay
                                     ? "侧脸/外接大屏模式：按正常看主屏姿势锁定基准即可"
                                     : "挺直坐好对准画面，点击右侧「锁定标准坐姿」")
                                    .font(.system(size: 11, weight: .medium))
                                    .padding(.horizontal, 12).padding(.vertical, 6)
                                    .background(.black.opacity(0.72), in: Capsule())
                                    .foregroundStyle(.white)
                                    .padding(.bottom, 12)
                            }
                        }
                    } else {
                        VStack(spacing: 10) {
                            Image(systemName: model.state == .batteryPaused ? "battery.50" : "video.slash.fill")
                                .font(.system(size: 30))
                                .foregroundStyle(.white.opacity(0.45))
                            Text(model.state.rawValue)
                                .font(.system(size: 14, weight: .bold))
                                .foregroundStyle(.white.opacity(0.9))
                            Text(pauseHint)
                                .font(.system(size: 11))
                                .foregroundStyle(.white.opacity(0.55))
                                .multilineTextAlignment(.center)
                                .padding(.horizontal, 24)
                            if model.state == .batteryPaused {
                                Button("本次电池供电继续使用", action: model.resumeBattery)
                                    .buttonStyle(.borderedProminent)
                                    .tint(Color(red: 0.19, green: 0.78, blue: 0.50))
                                    .controlSize(.small)
                            } else if model.state == .eyesClosed {
                                Button("睁眼开启摄像头", action: model.toggleEyes)
                                    .buttonStyle(.borderedProminent)
                                    .controlSize(.small)
                            } else if model.state == .truce {
                                Button("结束休战立即巡逻", action: model.toggleTruce)
                                    .buttonStyle(.borderedProminent)
                                    .controlSize(.small)
                            } else if model.state == .cameraUnavailable {
                                Button("重试摄像头", action: model.retry)
                                    .buttonStyle(.borderedProminent)
                                    .controlSize(.small)
                            }
                        }
                    }
                }
                .aspectRatio(4.0 / 3.0, contentMode: .fit)
                .overlay(
                    RoundedRectangle(cornerRadius: 14)
                        .stroke(statusColor.opacity(model.cameraRunning ? 0.65 : 0.2), lineWidth: 1.8)
                )

                // Live 4-axis posture meters (Face + Upper-body Skeleton)
                VStack(spacing: 8) {
                    MeterBar(
                        title: "脊柱高度（防塌腰）",
                        subtitle: g.map { String(format: "%.2f / %.2f", max(0, $0.slouch), limits.slouch) } ?? "待锁定",
                        ratio: g == nil ? 0 : slouchRatio,
                        disabled: false
                    )
                    MeterBar(
                        title: "屏幕距离（防乌龟颈）",
                        subtitle: g.map { String(format: "%.2fx / %.2fx", $0.zoom, limits.zoom) } ?? "待锁定",
                        ratio: g == nil ? 0 : zoomRatio,
                        disabled: g?.ipdUnstable == true
                    )
                    MeterBar(
                        title: "头部水平（防歪头）",
                        subtitle: g.map { String(format: "%.1f° / %.0f°", $0.roll, limits.roll) } ?? "待锁定",
                        ratio: g == nil ? 0 : rollRatio,
                        disabled: false
                    )
                    MeterBar(
                        title: "肩颈骨架（缩脖 / 高低肩）",
                        subtitle: bodyActive
                            ? String(format: "缩脖 %.0f%% · 肩斜 %.1f°", (g?.neckCollapse ?? 0) * 100, g?.shoulderTilt ?? 0)
                            : "肩膀未入画 · 仅面部",
                        ratio: bodyActive ? bodyRatio : 0,
                        disabled: !bodyActive
                    )
                }
                .padding(11)
                .background(Color.white.opacity(0.045), in: RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.white.opacity(0.08), lineWidth: 1))

                // Sensor strip + expandable raw telemetry
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 9) {
                        statusPill("人脸", ok: model.overlay?.faceBox != nil)
                        statusPill("骨架", ok: model.overlay?.leftShoulder != nil && model.overlay?.rightShoulder != nil)
                        statusPill("光线 \(Int(model.luma))", ok: model.luma >= 25)
                        statusPill("耳机", ok: model.headphonesReady)
                        statusPill("空闲 \(Int(model.idle))s", ok: model.idle < 600)
                        Spacer()
                        Button(model.debugExpanded ? "收起" : "原始值") {
                            model.debugExpanded.toggle()
                        }
                        .buttonStyle(.plain)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Color(red: 0.45, green: 0.80, blue: 1.0))
                    }
                    if model.debugExpanded {
                        Text("slouch \(fmt(g?.slouch))  zoom \(fmt(g?.zoom))  roll \(fmt(g?.roll))°  neck \(fmt(g?.neckCollapse))  shTilt \(fmt(g?.shoulderTilt))°")
                            .font(.system(size: 10.5, design: .monospaced))
                            .foregroundStyle(.white.opacity(0.65))
                    }
                }
            }
            .frame(width: 430)

            // MARK: - Right Console: Onboarding Wizard OR Game Hero Console
            if !model.onboardingCompleted {
                onboardingConsole
                    .frame(maxWidth: .infinity)
            } else {
                mainGameConsole(s: s, prog: prog)
                    .frame(maxWidth: .infinity)
            }
        }
        .padding(18)
        .frame(width: 810, height: 664)
        .background(Color(red: 0.06, green: 0.08, blue: 0.11))
        .preferredColorScheme(.dark)
    }

    @ViewBuilder
    private var onboardingConsole: some View {
        VStack(alignment: .leading, spacing: 14) {
            // Header & Step progress bar
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("🦢 新手入职设置")
                        .font(.system(size: 19, weight: .black, design: .rounded))
                        .foregroundStyle(.white)
                    Spacer()
                    Text("第 \(model.onboardingStep) / 3 步")
                        .font(.system(size: 11, weight: .bold, design: .monospaced))
                        .padding(.horizontal, 9).padding(.vertical, 4)
                        .background(Color(red: 0.22, green: 0.85, blue: 0.54).opacity(0.18), in: Capsule())
                        .foregroundStyle(Color(red: 0.35, green: 0.95, blue: 0.64))
                }
                HStack(spacing: 6) {
                    ForEach(1...3, id: \.self) { step in
                        Capsule()
                            .fill(step <= model.onboardingStep ? Color(red: 0.24, green: 0.88, blue: 0.56) : Color.white.opacity(0.12))
                            .frame(height: 5)
                    }
                }
            }

            if model.onboardingStep == 1 {
                VStack(alignment: .leading, spacing: 10) {
                    Text("1. 你平时怎么看屏幕？")
                        .font(.system(size: 14, weight: .bold)).foregroundStyle(.white)
                    Text("选对工位后，大鹅会自动切换对应算法——用外接大屏也能稳稳测驼背，不用强行盯摄像头。")
                        .font(.system(size: 11.5)).foregroundStyle(.white.opacity(0.62))

                    layoutChoiceCard(
                        layout: .facingCamera,
                        icon: "laptopcomputer",
                        title: "正对摄像头办公",
                        desc: "主要看 MacBook 本机屏，或外接显示器顶部装了摄像头（双眼 + 骨架全精度）"
                    )
                    layoutChoiceCard(
                        layout: .sideDisplay,
                        icon: "display.2",
                        title: "外接大屏（侧置 / 下方镜头）",
                        desc: "主要看外接显示屏，Mac 放旁边或下方。开启侧脸容错与宽视角追踪，不要求直视镜头！"
                    )

                    if !model.cameraRunning {
                        HStack(spacing: 8) {
                            Image(systemName: "info.circle.fill").foregroundStyle(.orange)
                            Text("左侧画面未开启（\(model.state.rawValue)），可先点左侧按钮唤醒摄像头确认取景。")
                                .font(.system(size: 11)).foregroundStyle(.orange)
                        }
                        .padding(9)
                        .background(Color.orange.opacity(0.10), in: RoundedRectangle(cornerRadius: 9))
                    }
                }
            } else if model.onboardingStep == 2 {
                VStack(alignment: .leading, spacing: 11) {
                    Text("2. 设定大鹅的暴击烈度与声音")
                        .font(.system(size: 14, weight: .bold)).foregroundStyle(.white)
                    Text("先调成你最舒服的提醒方式，下面可以直接试放一发暴击感受下。")
                        .font(.system(size: 11.5)).foregroundStyle(.white.opacity(0.62))

                    VStack(alignment: .leading, spacing: 10) {
                        VStack(alignment: .leading, spacing: 5) {
                            Text("暴击烈度").font(.system(size: 11.5, weight: .semibold)).foregroundStyle(.white.opacity(0.8))
                            Picker("", selection: $model.alertIntensity) {
                                ForEach(AlertIntensity.allCases, id: \.self) { Text($0.label).tag($0) }
                            }.pickerStyle(.segmented).labelsHidden()
                        }
                        VStack(alignment: .leading, spacing: 5) {
                            Text("提醒声音（仅耳机最防社死，独处可选允许外放）").font(.system(size: 11.5, weight: .semibold)).foregroundStyle(.white.opacity(0.8))
                            Picker("", selection: $model.audioPolicy) {
                                ForEach(AudioPolicy.allCases, id: \.self) { Text($0.label).tag($0) }
                            }.pickerStyle(.segmented).labelsHidden()
                        }
                        VStack(alignment: .leading, spacing: 5) {
                            Text("检测灵敏度").font(.system(size: 11.5, weight: .semibold)).foregroundStyle(.white.opacity(0.8))
                            Picker("", selection: $model.sensitivity) {
                                ForEach(Sensitivity.allCases, id: \.self) { Text($0.label).tag($0) }
                            }.pickerStyle(.segmented).labelsHidden()
                        }
                    }
                    .padding(12)
                    .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 12))

                    Button(action: model.simulate) {
                        Label("试放一发暴击看看效果", systemImage: "megaphone.fill")
                            .font(.system(size: 12.5, weight: .bold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 9)
                            .background(Color(red: 0.98, green: 0.42, blue: 0.32).opacity(0.22), in: RoundedRectangle(cornerRadius: 10))
                            .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color(red: 0.98, green: 0.45, blue: 0.35).opacity(0.6), lineWidth: 1))
                            .foregroundStyle(Color(red: 1.0, green: 0.72, blue: 0.62))
                    }
                    .buttonStyle(.plain)
                }
            } else {
                VStack(alignment: .leading, spacing: 10) {
                    Text("3. 两步精准标定并保存场景")
                        .font(.system(size: 14, weight: .bold)).foregroundStyle(.white)
                    Text("先正对镜头锁一次「人体比例尺」，再转向平时看的主显示屏锁一次「日常工作姿态」，两块屏都能精准护颈！")
                        .font(.system(size: 11)).foregroundStyle(.white.opacity(0.65))

                    // Step A: Facing camera calibration
                    Button {
                        model.calibrateFrontStep()
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: model.draftFrontBaseline != nil ? "checkmark.circle.fill" : "1.circle.fill")
                                .font(.system(size: 18))
                                .foregroundStyle(model.draftFrontBaseline != nil ? Color(red: 0.25, green: 0.92, blue: 0.56) : Color(red: 0.42, green: 0.84, blue: 1.0))
                            VStack(alignment: .leading, spacing: 2) {
                                Text("正对摄像头定一下")
                                    .font(.system(size: 12.5, weight: .bold)).foregroundStyle(.white)
                                Text(model.calibrating && model.calibratingTarget == .front
                                     ? "正在扫描正脸比例尺…"
                                     : (model.draftFrontBaseline != nil ? "已锁定正脸基准（点此可重测）" : "先直视摄像头坐直 1.5 秒，测出真实眼距与肩宽"))
                                    .font(.system(size: 10.5)).foregroundStyle(.white.opacity(0.65))
                            }
                            Spacer()
                        }
                        .padding(10)
                        .background(model.draftFrontBaseline != nil ? Color(red: 0.18, green: 0.84, blue: 0.52).opacity(0.13) : Color.white.opacity(0.055),
                                    in: RoundedRectangle(cornerRadius: 11))
                        .overlay(RoundedRectangle(cornerRadius: 11).stroke(model.draftFrontBaseline != nil ? Color(red: 0.25, green: 0.92, blue: 0.56).opacity(0.6) : Color.white.opacity(0.12), lineWidth: 1.2))
                    }
                    .buttonStyle(.plain)
                    .disabled(model.calibrating || model.countdownSeconds > 0)

                    // Step B: Normal work display calibration (3s countdown)
                    if model.deskLayout == .sideDisplay {
                        Button {
                            model.calibrateWorkStep(delaySeconds: 3)
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: model.draftWorkBaseline != nil ? "checkmark.circle.fill" : "2.circle.fill")
                                    .font(.system(size: 18))
                                    .foregroundStyle(model.draftWorkBaseline != nil ? Color(red: 0.25, green: 0.92, blue: 0.56) : Color(red: 0.98, green: 0.76, blue: 0.26))
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("正常看外接大屏定一下（3 秒倒计时）")
                                        .font(.system(size: 12.5, weight: .bold)).foregroundStyle(.white)
                                    Text(model.countdownSeconds > 0 && model.calibratingTarget == .work
                                         ? "倒计时 \(model.countdownSeconds) 秒：请转回看你的外接主屏坐直！"
                                         : (model.calibrating && model.calibratingTarget == .work
                                            ? "保持看外接主屏，正在锁定工作基准…"
                                            : (model.draftWorkBaseline != nil ? "已锁定外接大屏基准（点此可重测）" : "点完后有 3 秒自然转向主显示屏坐直，不要看镜头")))
                                        .font(.system(size: 10.5)).foregroundStyle(.white.opacity(0.68))
                                }
                                Spacer()
                            }
                            .padding(10)
                            .background(model.draftWorkBaseline != nil ? Color(red: 0.18, green: 0.84, blue: 0.52).opacity(0.13) : Color(red: 0.98, green: 0.74, blue: 0.22).opacity(0.10),
                                        in: RoundedRectangle(cornerRadius: 11))
                            .overlay(RoundedRectangle(cornerRadius: 11).stroke(model.draftWorkBaseline != nil ? Color(red: 0.25, green: 0.92, blue: 0.56).opacity(0.6) : Color(red: 0.98, green: 0.76, blue: 0.26).opacity(0.55), lineWidth: 1.2))
                        }
                        .buttonStyle(.plain)
                        .disabled(model.calibrating || model.countdownSeconds > 0)
                    }

                    // Scene Name Input
                    VStack(alignment: .leading, spacing: 5) {
                        Text("保存为场景名称（换工位可一键切换）")
                            .font(.system(size: 11, weight: .semibold)).foregroundStyle(.white.opacity(0.75))
                        TextField("例如：办公室外接大屏 / 家里单屏", text: $model.draftSceneName)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 12.5))
                    }
                    .padding(.top, 2)

                    if !model.notice.isEmpty {
                        Text(model.notice).font(.system(size: 11)).foregroundStyle(Color(red: 0.52, green: 0.88, blue: 1.0))
                    }
                }
            }

            Spacer(minLength: 0)

            HStack {
                if model.onboardingStep > 1 {
                    Button("上一步") { model.onboardingStep -= 1 }
                        .buttonStyle(.bordered)
                } else {
                    Button("跳过引导") { model.completeOnboarding() }
                        .buttonStyle(.plain)
                        .font(.system(size: 11.5))
                        .foregroundStyle(.white.opacity(0.45))
                }
                Spacer()
                if model.onboardingStep < 3 {
                    Button("下一步 →") {
                        if model.onboardingStep == 1 {
                            if model.draftSceneName.isEmpty || model.draftSceneName == "外接大屏工位" || model.draftSceneName == "MacBook 正对工位" {
                                model.draftSceneName = model.deskLayout == .sideDisplay ? "外接大屏工位" : "MacBook 正对工位"
                            }
                        }
                        model.onboardingStep += 1
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(Color(red: 0.20, green: 0.80, blue: 0.52))
                } else {
                    Button("💾 保存场景并上岗 🦢") { model.saveDraftSceneAndComplete() }
                        .buttonStyle(.borderedProminent)
                        .tint(Color(red: 0.20, green: 0.82, blue: 0.54))
                }
            }
        }
    }

    private func layoutChoiceCard(layout: DeskLayout, icon: String, title: String, desc: String) -> some View {
        let selected = model.deskLayout == layout
        return Button {
            model.deskLayout = layout
        } label: {
            HStack(alignment: .top, spacing: 11) {
                Image(systemName: icon)
                    .font(.system(size: 20))
                    .foregroundStyle(selected ? Color(red: 0.26, green: 0.92, blue: 0.58) : .white.opacity(0.65))
                    .frame(width: 28)
                    .padding(.top, 2)
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(title).font(.system(size: 13, weight: .bold)).foregroundStyle(.white)
                        Spacer()
                        Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(selected ? Color(red: 0.26, green: 0.92, blue: 0.58) : .white.opacity(0.3))
                    }
                    Text(desc).font(.system(size: 11)).foregroundStyle(.white.opacity(0.65)).fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(selected ? Color(red: 0.20, green: 0.85, blue: 0.54).opacity(0.12) : Color.white.opacity(0.045),
                        in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(selected ? Color(red: 0.26, green: 0.92, blue: 0.58).opacity(0.75) : Color.white.opacity(0.09), lineWidth: 1.4))
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private func mainGameConsole(s: GameSnapshot?, prog: (level: Int, current: Int, needed: Int)) -> some View {
        VStack(alignment: .leading, spacing: 9) {
                // Saved Scenes Switcher Bar
                VStack(alignment: .leading, spacing: 5) {
                    HStack {
                        Text("已保存场景").font(.system(size: 10.5, weight: .semibold)).foregroundStyle(.white.opacity(0.6))
                        Spacer()
                        Button {
                            model.reopenOnboarding(newScene: true)
                        } label: {
                            Label("新建场景", systemImage: "plus.circle.fill")
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(Color(red: 0.35, green: 0.92, blue: 0.64))
                        }
                        .buttonStyle(.plain)
                    }
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            if model.scenes.isEmpty {
                                Text("暂无已存场景，点右侧「新建场景」保存工位")
                                    .font(.system(size: 10.5)).foregroundStyle(.white.opacity(0.45))
                            } else {
                                ForEach(model.scenes) { scene in
                                    let active = scene.id == model.activeSceneID
                                    HStack(spacing: 5) {
                                        Button {
                                            model.selectScene(scene)
                                        } label: {
                                            HStack(spacing: 4) {
                                                Image(systemName: scene.layout == .sideDisplay ? "display.2" : "laptopcomputer")
                                                    .font(.system(size: 10))
                                                Text(scene.name)
                                                    .font(.system(size: 11, weight: active ? .bold : .medium))
                                            }
                                            .foregroundStyle(active ? .black.opacity(0.9) : .white.opacity(0.85))
                                        }
                                        .buttonStyle(.plain)

                                        if model.scenes.count > 1 {
                                            Button {
                                                model.deleteScene(scene.id)
                                            } label: {
                                                Image(systemName: "xmark")
                                                    .font(.system(size: 8.5, weight: .bold))
                                                    .foregroundStyle(active ? .black.opacity(0.55) : .white.opacity(0.4))
                                            }
                                            .buttonStyle(.plain)
                                        }
                                    }
                                    .padding(.horizontal, 9).padding(.vertical, 5)
                                    .background(active ? Color(red: 0.24, green: 0.90, blue: 0.56) : Color.white.opacity(0.08),
                                                in: Capsule())
                                }
                            }
                        }
                    }
                }
                .padding(.horizontal, 10).padding(.vertical, 8)
                .background(Color.white.opacity(0.045), in: RoundedRectangle(cornerRadius: 11))
                .overlay(RoundedRectangle(cornerRadius: 11).stroke(Color.white.opacity(0.08), lineWidth: 1))

                // Hero Goose Card
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 12) {
                        ZStack {
                            Circle()
                                .fill(statusColor.opacity(0.16))
                                .frame(width: 66, height: 66)
                            Circle()
                                .stroke(statusColor.opacity(0.55), lineWidth: 2)
                                .frame(width: 66, height: 66)
                            let spriteKey = (model.state == .critical || model.simulated) ? "crit" : (model.state == .warning ? "warn" : "good")
                            if let img = Self.sprites[spriteKey] {
                                Image(nsImage: img).resizable().interpolation(.high).aspectRatio(contentMode: .fit).frame(width: 54, height: 54)
                            }
                        }

                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 6) {
                                Text("Lv.\(prog.level)")
                                    .font(.system(size: 23, weight: .black, design: .rounded))
                                    .foregroundStyle(.white)
                                Text(rankTitle(for: prog.level))
                                    .font(.system(size: 10.5, weight: .bold))
                                    .padding(.horizontal, 7).padding(.vertical, 3)
                                    .background(Color(red: 0.98, green: 0.75, blue: 0.22).opacity(0.22), in: Capsule())
                                    .foregroundStyle(Color(red: 1.0, green: 0.82, blue: 0.35))
                            }
                            Text("累计 \(s?.totalXP ?? 0) XP · 每挺直 6 秒 +1 XP")
                                .font(.system(size: 11))
                                .foregroundStyle(.white.opacity(0.6))
                        }
                    }

                    // XP Bar
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text("升级进度").font(.system(size: 10.5, weight: .medium)).foregroundStyle(.white.opacity(0.65))
                            Spacer()
                            Text("\(prog.current) / \(prog.needed) XP")
                                .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                                .foregroundStyle(Color(red: 0.35, green: 0.92, blue: 0.64))
                        }
                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                Capsule().fill(Color.white.opacity(0.10))
                                Capsule()
                                    .fill(LinearGradient(colors: [Color(red: 0.16, green: 0.78, blue: 0.54), Color(red: 0.35, green: 0.95, blue: 0.62)],
                                                         startPoint: .leading, endPoint: .trailing))
                                    .frame(width: max(6, geo.size.width * CGFloat(Double(prog.current) / Double(max(1, prog.needed)))))
                            }
                        }
                        .frame(height: 8)
                    }
                }
                .padding(12)
                .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 14))
                .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color.white.opacity(0.09), lineWidth: 1))

                // 3 Stat Tiles
                HStack(spacing: 8) {
                    statTile(
                        label: "今日经验",
                        value: "\(s?.todayXP ?? 0)",
                        sub: s?.deltaVsYesterdayAtSameTime.map { String(format: "较昨日 %+d", $0) } ?? "首日建档"
                    )
                    statTile(
                        label: "当前连击",
                        value: String(format: "%d:%02d", Int(s?.streak ?? 0) / 60, Int(s?.streak ?? 0) % 60),
                        sub: "最长 \((s?.longestStreak ?? 0) / 60)m"
                    )
                    statTile(
                        label: "暴击 / 招架",
                        value: "\(s?.critiques ?? 0) / \(s?.perfectParries ?? 0)",
                        sub: (s?.perfectParries ?? 0) > 0 ? "极限拆弹高手" : ((s?.critiques ?? 0) == 0 ? "完美零伤" : "注意护颈")
                    )
                }

                // Primary Game Action (3s delayed calibration for side-display, instant for facing)
                Button {
                    if model.deskLayout == .sideDisplay {
                        model.startGuidedCalibration(delaySeconds: 3)
                    } else {
                        model.calibrate()
                    }
                } label: {
                    HStack {
                        Image(systemName: model.countdownSeconds > 0 ? "timer" : (model.calibrating ? "scope" : "target"))
                        Text(model.countdownSeconds > 0
                             ? "请看主显示屏：\(model.countdownSeconds)s 后锁定…"
                             : (model.calibrating ? "正在扫描标准坐姿…" : (model.deskLayout == .sideDisplay ? "3秒倒计时锁定大屏坐姿" : "锁定标准坐姿")))
                        Spacer()
                        Text("⌥⌘C").font(.system(size: 11, design: .monospaced)).opacity(0.85)
                    }
                    .font(.system(size: 12.5, weight: .bold))
                    .foregroundStyle(.black.opacity(0.9))
                    .padding(.horizontal, 13).padding(.vertical, 10)
                    .background(
                        LinearGradient(colors: (model.calibrating || model.countdownSeconds > 0)
                                       ? [Color(red: 0.98, green: 0.78, blue: 0.25), Color(red: 0.96, green: 0.62, blue: 0.18)]
                                       : [Color(red: 0.24, green: 0.90, blue: 0.56), Color(red: 0.16, green: 0.76, blue: 0.52)],
                                       startPoint: .leading, endPoint: .trailing),
                        in: RoundedRectangle(cornerRadius: 10)
                    )
                }
                .buttonStyle(.plain)
                .disabled(model.calibrating || model.countdownSeconds > 0)

                // Quick action grid
                HStack(spacing: 6) {
                    quickButton(icon: "figure.mind.and.body",
                                title: "颈椎操",
                                active: model.stretchStage != .idle,
                                action: {
                                    if model.stretchStage == .idle { model.startStretchGame() } else { model.cancelStretchGame() }
                                })
                    quickButton(icon: model.truceUntil == nil ? "cup.and.saucer.fill" : "play.fill",
                                title: model.truceUntil == nil ? "休战30m" : "恢复巡逻",
                                active: model.truceUntil != nil,
                                action: model.toggleTruce)
                    quickButton(icon: model.closed ? "eye.fill" : "eye.slash.fill",
                                title: model.closed ? "睁眼" : "闭眼灭灯",
                                active: model.closed,
                                action: model.toggleEyes)
                    quickButton(icon: "megaphone.fill",
                                title: "试听暴击",
                                active: model.simulated,
                                action: model.simulate)
                }

                if !model.notice.isEmpty {
                    Text(model.notice)
                        .font(.system(size: 11))
                        .foregroundStyle(Color(red: 0.52, green: 0.88, blue: 1.0))
                        .lineLimit(2)
                }
                if !model.storageNotice.isEmpty {
                    Text(model.storageNotice).font(.system(size: 11)).foregroundStyle(.orange)
                }

                // Compact Settings Card
                VStack(alignment: .leading, spacing: 7) {
                    HStack {
                        Text("工位模式").font(.system(size: 11.5, weight: .medium)).foregroundStyle(.white.opacity(0.75))
                        Spacer()
                        Picker("", selection: $model.deskLayout) {
                            ForEach(DeskLayout.allCases, id: \.self) { Text($0.label).tag($0) }
                        }.pickerStyle(.segmented).labelsHidden().frame(width: 190)
                    }
                    HStack {
                        Text("暴击烈度").font(.system(size: 11.5, weight: .medium)).foregroundStyle(.white.opacity(0.75))
                        Spacer()
                        Picker("", selection: $model.alertIntensity) {
                            ForEach(AlertIntensity.allCases, id: \.self) { Text($0.label).tag($0) }
                        }.pickerStyle(.segmented).labelsHidden().frame(width: 190)
                    }
                    HStack {
                        Text("灵敏度").font(.system(size: 11.5, weight: .medium)).foregroundStyle(.white.opacity(0.75))
                        Spacer()
                        Picker("", selection: $model.sensitivity) {
                            ForEach(Sensitivity.allCases, id: \.self) { Text($0.label).tag($0) }
                        }.pickerStyle(.segmented).labelsHidden().frame(width: 190)
                    }
                    HStack {
                        Text("提醒声音").font(.system(size: 11.5, weight: .medium)).foregroundStyle(.white.opacity(0.75))
                        Spacer()
                        Picker("", selection: $model.audioPolicy) {
                            ForEach(AudioPolicy.allCases, id: \.self) { Text($0.label).tag($0) }
                        }.pickerStyle(.segmented).labelsHidden().frame(width: 190)
                    }
                    HStack(spacing: 14) {
                        Toggle("拔电自动休眠", isOn: $model.batterySleep)
                            .font(.system(size: 11.5))
                            .foregroundStyle(.white.opacity(0.8))
                            .toggleStyle(.switch)
                            .controlSize(.small)
                        Toggle(model.launchAtLoginNeedsApproval ? "开机自启(待批准)" : "开机自启",
                               isOn: Binding(get: { model.launchAtLogin }, set: { model.setLaunchAtLogin($0) }))
                            .font(.system(size: 11.5))
                            .foregroundStyle(model.launchAtLoginNeedsApproval ? .orange : .white.opacity(0.8))
                            .toggleStyle(.switch)
                            .controlSize(.small)
                    }
                }
                .padding(10)
                .background(Color.white.opacity(0.045), in: RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.white.opacity(0.08), lineWidth: 1))

                // Local NPC Shadow Leaderboard + Copy Daily Report
                leaderboardCard

                Spacer(minLength: 0)

                HStack(spacing: 6) {
                    Button {
                        model.reopenOnboarding(newScene: false)
                    } label: {
                        Label("向导", systemImage: "sparkles")
                            .font(.system(size: 11, weight: .medium))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)

                    Button {
                        model.openPacks()
                    } label: {
                        Label("语音包", systemImage: "folder.fill")
                            .font(.system(size: 11, weight: .medium))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)

                    Button {
                        model.summonPetToCurrentScreen()
                    } label: {
                        Label("召鹅", systemImage: "location.fill")
                            .font(.system(size: 11, weight: .medium))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)

                    Button {
                        model.copyDailyReport()
                    } label: {
                        Label("战报", systemImage: "doc.on.clipboard")
                            .font(.system(size: 11, weight: .medium))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)

                    Spacer()

                    Button("退出") { NSApp.terminate(nil) }
                        .buttonStyle(.plain)
                        .font(.system(size: 11))
                        .foregroundStyle(.white.opacity(0.45))
                }
            }
    }

    @ViewBuilder
    private var leaderboardCard: some View {
        let localBoard = model.todayLeaderboard()
        let localMe = localBoard.first(where: \.isPlayer)
        let localAbove = localMe.flatMap { m in localBoard.first(where: { $0.rank == m.rank - 1 }) }
        let onlineMe = model.onlineEntries.first(where: { $0.user_uuid.lowercased() == model.myUserUUIDString.lowercased() })

        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 6) {
                Button {
                    model.leaderboardExpanded.toggle()
                    if model.leaderboardExpanded && model.leaderboardOnlineTab && model.onlineEnabled {
                        model.refreshOnlineBoard()
                    }
                } label: {
                    HStack(spacing: 5) {
                        Text(model.leaderboardOnlineTab ? "🌐 联机脊柱榜" : "🏆 今日天梯")
                            .font(.system(size: 11.5, weight: .bold))
                            .foregroundStyle(Color(red: 1.0, green: 0.84, blue: 0.36))
                        if model.leaderboardOnlineTab {
                            if let onlineMe {
                                Text("第 \(onlineMe.rank) / \(model.onlineEntries.count)")
                                    .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                                    .padding(.horizontal, 6).padding(.vertical, 2)
                                    .background(Color(red: 0.22, green: 0.85, blue: 0.54).opacity(0.18), in: Capsule())
                                    .foregroundStyle(Color(red: 0.35, green: 0.95, blue: 0.64))
                            } else {
                                Text(model.onlineEnabled ? "已连接" : "未联机")
                                    .font(.system(size: 10, weight: .semibold))
                                    .padding(.horizontal, 6).padding(.vertical, 2)
                                    .background(Color.white.opacity(0.08), in: Capsule())
                                    .foregroundStyle(.white.opacity(0.65))
                            }
                        } else {
                            Text("第 \(localMe?.rank ?? localBoard.count) / \(localBoard.count)")
                                .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                                .padding(.horizontal, 6).padding(.vertical, 2)
                                .background(Color(red: 0.22, green: 0.85, blue: 0.54).opacity(0.18), in: Capsule())
                                .foregroundStyle(Color(red: 0.35, green: 0.95, blue: 0.64))
                        }
                    }
                }
                .buttonStyle(.plain)

                Spacer()

                // Quick mode toggle: Local NPC vs Online Friends
                HStack(spacing: 2) {
                    Button("单机") {
                        model.leaderboardOnlineTab = false
                        model.leaderboardExpanded = true
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 10, weight: !model.leaderboardOnlineTab ? .bold : .medium))
                    .padding(.horizontal, 6).padding(.vertical, 3)
                    .background(!model.leaderboardOnlineTab ? Color.white.opacity(0.16) : .clear, in: Capsule())
                    .foregroundStyle(!model.leaderboardOnlineTab ? .white : .white.opacity(0.55))

                    Button("联机") {
                        model.leaderboardOnlineTab = true
                        model.leaderboardExpanded = true
                        if model.onlineEnabled { model.refreshOnlineBoard() }
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 10, weight: model.leaderboardOnlineTab ? .bold : .medium))
                    .padding(.horizontal, 6).padding(.vertical, 3)
                    .background(model.leaderboardOnlineTab ? Color(red: 0.22, green: 0.85, blue: 0.54).opacity(0.26) : .clear, in: Capsule())
                    .foregroundStyle(model.leaderboardOnlineTab ? Color(red: 0.35, green: 0.95, blue: 0.64) : .white.opacity(0.55))
                }
                .padding(2)
                .background(Color.white.opacity(0.06), in: Capsule())

                Button {
                    model.leaderboardExpanded.toggle()
                } label: {
                    Image(systemName: model.leaderboardExpanded ? "chevron.up" : "chevron.down")
                        .font(.system(size: 10))
                        .foregroundStyle(.white.opacity(0.55))
                }
                .buttonStyle(.plain)
            }

            if model.leaderboardExpanded {
                if !model.leaderboardOnlineTab {
                    // Local NPC Shadow Leaderboard
                    if let localAbove, let localMe {
                        Text("距上一名「\(localAbove.name)」还差 +\(max(1, localAbove.xp - localMe.xp)) XP")
                            .font(.system(size: 10)).foregroundStyle(.white.opacity(0.55))
                    }
                    ScrollView {
                        VStack(spacing: 4) {
                            ForEach(localBoard) { row in
                                HStack(spacing: 6) {
                                    Text("#\(row.rank)")
                                        .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                                        .frame(width: 24, alignment: .leading)
                                        .foregroundStyle(row.rank <= 3 ? Color(red: 1.0, green: 0.82, blue: 0.34) : .white.opacity(0.55))
                                    Text(row.name)
                                        .font(.system(size: 11, weight: row.isPlayer ? .bold : .regular))
                                        .foregroundStyle(row.isPlayer ? Color(red: 0.36, green: 0.96, blue: 0.64) : .white.opacity(0.85))
                                        .lineLimit(1)
                                    Spacer()
                                    Text("\(row.xp) XP")
                                        .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                                        .foregroundStyle(row.isPlayer ? Color(red: 0.36, green: 0.96, blue: 0.64) : .white.opacity(0.6))
                                }
                                .padding(.horizontal, 6).padding(.vertical, 3)
                                .background(row.isPlayer ? Color(red: 0.22, green: 0.85, blue: 0.54).opacity(0.14) : .clear,
                                            in: RoundedRectangle(cornerRadius: 6))
                            }
                        }
                    }
                    .frame(maxHeight: 92)
                } else {
                    // Online Multiplayer Leaderboard + Friend Room + Poke
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 6) {
                            Toggle("开启联机", isOn: $model.onlineEnabled)
                                .font(.system(size: 10.5, weight: .semibold))
                                .toggleStyle(.switch).controlSize(.mini)
                            Spacer()
                            Button(model.onlineConfigExpanded ? "收起配置" : "服务器设置") {
                                model.onlineConfigExpanded.toggle()
                            }
                            .buttonStyle(.plain)
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(Color(red: 0.45, green: 0.82, blue: 1.0))

                            if !model.onlineServerURL.isEmpty {
                                Button("网页榜") { model.openWebLeaderboard() }
                                    .buttonStyle(.plain)
                                    .font(.system(size: 10, weight: .medium))
                                    .foregroundStyle(Color(red: 0.35, green: 0.92, blue: 0.64))
                            }
                            Button(model.onlineSyncing ? "…" : "刷新") { model.syncOnlineNow() }
                                .buttonStyle(.plain)
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(.white.opacity(0.75))
                        }

                        if model.onlineConfigExpanded {
                            VStack(alignment: .leading, spacing: 5) {
                                TextField("服务器地址（默认 https://goose.crazymaxcode.com）", text: $model.onlineServerURL)
                                    .textFieldStyle(.roundedBorder).font(.system(size: 11))
                                HStack(spacing: 6) {
                                    TextField("你的昵称", text: $model.onlineNickname)
                                        .textFieldStyle(.roundedBorder).font(.system(size: 11))
                                    Toggle("参与全服", isOn: $model.onlineShareGlobal)
                                        .font(.system(size: 10.5)).toggleStyle(.checkbox)
                                }
                            }
                            .padding(6)
                            .background(Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 8))
                        }

                        // Scope / Period controls
                        HStack(spacing: 5) {
                            onlineFilterPill("全服日榜", active: model.onlineScope == "global" && model.onlinePeriod == "today") {
                                model.onlineScope = "global"; model.onlinePeriod = "today"; model.refreshOnlineBoard()
                            }
                            onlineFilterPill("全服周榜", active: model.onlineScope == "global" && model.onlinePeriod == "week") {
                                model.onlineScope = "global"; model.onlinePeriod = "week"; model.refreshOnlineBoard()
                            }
                            onlineFilterPill("好友房", active: model.onlineScope == "room") {
                                model.onlineScope = "room"; model.refreshOnlineBoard()
                            }
                            Spacer()
                            if model.onlineScope == "room" {
                                Button(model.onlinePeriod == "today" ? "日榜" : "周榜") {
                                    model.onlinePeriod = (model.onlinePeriod == "today" ? "week" : "today")
                                    model.refreshOnlineBoard()
                                }
                                .buttonStyle(.plain)
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(Color(red: 1.0, green: 0.82, blue: 0.36))
                            }
                        }

                        // Friend Room controls when in Room tab
                        if model.onlineScope == "room" {
                            if model.onlineRoomCode.isEmpty {
                                HStack(spacing: 5) {
                                    Button("创建好友房") { model.createOnlineRoom() }
                                        .buttonStyle(.borderedProminent)
                                        .tint(Color(red: 0.18, green: 0.78, blue: 0.52))
                                        .controlSize(.mini)
                                    TextField("输入房间码", text: $model.roomCodeInput)
                                        .textFieldStyle(.roundedBorder).font(.system(size: 10.5))
                                    Button("加入") { model.joinOnlineRoom() }
                                        .buttonStyle(.bordered).controlSize(.mini)
                                }
                            } else {
                                HStack(spacing: 6) {
                                    Text("房间 \(model.onlineRoomCode)")
                                        .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                                        .foregroundStyle(Color(red: 0.36, green: 0.94, blue: 0.64))
                                    Button("复制口令") { model.copyRoomCode() }
                                        .buttonStyle(.bordered).controlSize(.mini)
                                    Spacer()
                                    Button("退房") { model.leaveOnlineRoom() }
                                        .buttonStyle(.plain)
                                        .font(.system(size: 10)).foregroundStyle(.white.opacity(0.5))
                                }
                            }
                        }

                        if !model.onlineStatusText.isEmpty {
                            Text(model.onlineStatusText).font(.system(size: 9.5)).foregroundStyle(.white.opacity(0.5))
                        }

                        ScrollView {
                            VStack(spacing: 4) {
                                if model.onlineEntries.isEmpty {
                                    Text("暂无联机数据，填好服务器地址并开启联机即可上榜")
                                        .font(.system(size: 10.5)).foregroundStyle(.white.opacity(0.45))
                                        .frame(maxWidth: .infinity, alignment: .center).padding(.vertical, 8)
                                } else {
                                    ForEach(model.onlineEntries) { row in
                                        let isMe = row.user_uuid.lowercased() == model.myUserUUIDString.lowercased()
                                        HStack(spacing: 5) {
                                            Text("#\(row.rank)")
                                                .font(.system(size: 10, weight: .bold, design: .monospaced))
                                                .frame(width: 22, alignment: .leading)
                                                .foregroundStyle(row.rank <= 3 ? Color(red: 1.0, green: 0.82, blue: 0.34) : .white.opacity(0.55))
                                            Circle()
                                                .fill(onlineDotColor(row.status))
                                                .frame(width: 6, height: 6)
                                            Text(row.nickname)
                                                .font(.system(size: 11, weight: isMe ? .bold : .regular))
                                                .foregroundStyle(isMe ? Color(red: 0.36, green: 0.96, blue: 0.64) : .white.opacity(0.88))
                                                .lineLimit(1)
                                            Spacer()
                                            Text("\(row.xp) XP")
                                                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                                                .foregroundStyle(isMe ? Color(red: 0.36, green: 0.96, blue: 0.64) : .white.opacity(0.65))
                                            if !isMe {
                                                Button("📣") { model.pokeOnlinePlayer(row.user_uuid) }
                                                    .buttonStyle(.plain)
                                                    .help("隔空嘎 TA 一下，提醒挺直腰板")
                                            }
                                        }
                                        .padding(.horizontal, 6).padding(.vertical, 3)
                                        .background(isMe ? Color(red: 0.22, green: 0.85, blue: 0.54).opacity(0.14) : .clear,
                                                    in: RoundedRectangle(cornerRadius: 6))
                                    }
                                }
                            }
                        }
                        .frame(maxHeight: 92)
                    }
                }
            }
        }
        .padding(.horizontal, 10).padding(.vertical, 8)
        .background(Color.white.opacity(0.045), in: RoundedRectangle(cornerRadius: 11))
        .overlay(RoundedRectangle(cornerRadius: 11).stroke(Color.white.opacity(0.08), lineWidth: 1))
    }

    private func onlineFilterPill(_ title: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(title, action: action)
            .buttonStyle(.plain)
            .font(.system(size: 10, weight: active ? .bold : .medium))
            .padding(.horizontal, 7).padding(.vertical, 3)
            .background(active ? Color(red: 0.22, green: 0.85, blue: 0.54).opacity(0.22) : Color.white.opacity(0.06), in: Capsule())
            .foregroundStyle(active ? Color(red: 0.36, green: 0.96, blue: 0.64) : .white.opacity(0.7))
    }

    private func onlineDotColor(_ status: String) -> Color {
        switch status {
        case "good": return Color(red: 0.20, green: 0.88, blue: 0.52)
        case "warning": return Color(red: 0.98, green: 0.72, blue: 0.18)
        case "critical": return Color(red: 0.98, green: 0.30, blue: 0.32)
        default: return Color.white.opacity(0.3)
        }
    }

    private var pauseHint: String {
        switch model.state {
        case .batteryPaused: return "检测到正在使用电池，已自动休眠保护续航。可点击下方按钮本次继续运行。"
        case .eyesClosed: return "大鹅已闭眼并释放摄像头硬件（绿灯已灭）。"
        case .truce: return "休战期间暂停检测，连击安全保留。"
        case .meetingPaused: return "检测到麦克风被会议/录音占用，已自动让位灭灯。"
        default: return "摄像头未启动，请检查系统隐私摄像头权限或点击重试。"
        }
    }

    private func statTile(label: String, value: String, sub: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label).font(.system(size: 10, weight: .medium)).foregroundStyle(.white.opacity(0.55))
            Text(value).font(.system(size: 16, weight: .bold, design: .rounded)).monospacedDigit().foregroundStyle(.white)
            Text(sub).font(.system(size: 10)).foregroundStyle(.white.opacity(0.5)).lineLimit(1)
        }
        .padding(.horizontal, 9).padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.white.opacity(0.045), in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.white.opacity(0.08), lineWidth: 1))
    }

    private func quickButton(icon: String, title: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: icon).font(.system(size: 13))
                Text(title).font(.system(size: 10.5, weight: .semibold))
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
            .background(active ? Color(red: 0.98, green: 0.68, blue: 0.18).opacity(0.22) : Color.white.opacity(0.06),
                        in: RoundedRectangle(cornerRadius: 9))
            .overlay(RoundedRectangle(cornerRadius: 9).stroke(active ? Color(red: 0.98, green: 0.72, blue: 0.22).opacity(0.6) : Color.white.opacity(0.09), lineWidth: 1))
            .foregroundStyle(active ? Color(red: 1.0, green: 0.82, blue: 0.36) : .white.opacity(0.88))
        }
        .buttonStyle(.plain)
    }

    private func statusPill(_ title: String, ok: Bool) -> some View {
        HStack(spacing: 4) {
            Circle().fill(ok ? Color(red: 0.20, green: 0.85, blue: 0.52) : Color.white.opacity(0.28)).frame(width: 6, height: 6)
            Text(title).font(.system(size: 10.5)).foregroundStyle(.white.opacity(ok ? 0.85 : 0.45))
        }
    }

    private func fmt(_ value: Double?) -> String { value.map { String(format: "%.2f", $0) } ?? "—" }
}
