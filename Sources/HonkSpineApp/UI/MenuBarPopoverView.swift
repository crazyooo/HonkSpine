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
    let state: PostureState
    let calibrating: Bool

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

            // 1. Calibration safe band + baseline eye line + slouch red line
            if let b = baseline {
                let baseY = CGFloat(1.0 - b.eyeCenterY) * h
                let redVisionY: Double
                if geometry?.ipdUnstable == true {
                    redVisionY = b.faceMidY - sensitivity.limits.slouch * b.faceHeight
                } else {
                    redVisionY = b.eyeCenterY - sensitivity.limits.slouch * b.ipd
                }
                let redY = min(h - 6, max(baseY + 8, CGFloat(1.0 - redVisionY) * h))

                // Safe zone band between baseline eye line and red line
                let bandRect = CGRect(x: 0, y: max(0, baseY - 12), width: w, height: max(8, redY - max(0, baseY - 12)))
                ctx.fill(Path(bandRect), with: .color(Color(red: 0.18, green: 0.85, blue: 0.52).opacity(0.11)))

                // Green dashed baseline eye line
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

                ctx.draw(Text("标准眼线").font(.system(size: 10, weight: .semibold)).foregroundStyle(Color(red: 0.35, green: 0.96, blue: 0.64)),
                         at: CGPoint(x: 34, y: max(12, baseY - 9)))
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
            ctx.stroke(frame, with: .color(.white.opacity(calibrating ? 0.85 : 0.35)), lineWidth: 1.5)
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
        switch level {
        case 1: return "碳基大虾"
        case 2...3: return "直板萌新"
        case 4...6: return "护颈学徒"
        case 7...9: return "天鹅颈卫士"
        case 10...14: return "脊柱战神"
        default: return "赛博金刚脊"
        }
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
                            state: model.simulated ? .critical : model.state,
                            calibrating: model.calibrating
                        )
                        .clipShape(RoundedRectangle(cornerRadius: 14))

                        if model.calibrating {
                            VStack {
                                Spacer()
                                Text("🎯 保持挺直看镜头，正在锁定标准眼线…")
                                    .font(.system(size: 12, weight: .semibold))
                                    .padding(.horizontal, 12).padding(.vertical, 6)
                                    .background(.black.opacity(0.72), in: Capsule())
                                    .foregroundStyle(Color(red: 0.36, green: 0.92, blue: 0.65))
                                    .padding(.bottom, 12)
                            }
                        } else if model.baselineSnapshot == nil {
                            VStack {
                                Spacer()
                                Text("挺直坐好对准画面，点击右侧「锁定标准坐姿」")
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
                        statusPill("空闲 \(Int(model.idle))s", ok: model.idle < 30)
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

            // MARK: - Right Console: Game Hero Card + Controls + Settings
            VStack(alignment: .leading, spacing: 12) {
                // Hero Goose Card
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 12) {
                        ZStack {
                            Circle()
                                .fill(statusColor.opacity(0.16))
                                .frame(width: 70, height: 70)
                            Circle()
                                .stroke(statusColor.opacity(0.55), lineWidth: 2)
                                .frame(width: 70, height: 70)
                            let spriteKey = (model.state == .critical || model.simulated) ? "crit" : (model.state == .warning ? "warn" : "good")
                            if let img = Self.sprites[spriteKey] {
                                Image(nsImage: img).resizable().interpolation(.high).aspectRatio(contentMode: .fit).frame(width: 58, height: 58)
                            }
                        }

                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 6) {
                                Text("Lv.\(prog.level)")
                                    .font(.system(size: 24, weight: .black, design: .rounded))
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
                .padding(13)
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
                        label: "今日暴击",
                        value: "\(s?.critiques ?? 0) 次",
                        sub: (s?.critiques ?? 0) == 0 ? "完美零伤" : "注意护颈"
                    )
                }

                // Primary Game Action
                Button(action: model.calibrate) {
                    HStack {
                        Image(systemName: model.calibrating ? "scope" : "target")
                        Text(model.calibrating ? "正在扫描标准眼线…" : "锁定标准坐姿")
                        Spacer()
                        Text("⌥⌘C").font(.system(size: 11, design: .monospaced)).opacity(0.85)
                    }
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(.black.opacity(0.9))
                    .padding(.horizontal, 14).padding(.vertical, 10)
                    .background(
                        LinearGradient(colors: model.calibrating
                                       ? [Color(red: 0.98, green: 0.78, blue: 0.25), Color(red: 0.96, green: 0.62, blue: 0.18)]
                                       : [Color(red: 0.24, green: 0.90, blue: 0.56), Color(red: 0.16, green: 0.76, blue: 0.52)],
                                       startPoint: .leading, endPoint: .trailing),
                        in: RoundedRectangle(cornerRadius: 10)
                    )
                }
                .buttonStyle(.plain)
                .disabled(model.calibrating)

                // Quick action grid
                HStack(spacing: 8) {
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
                VStack(alignment: .leading, spacing: 8) {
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
                    Toggle("拔电自动休眠", isOn: $model.batterySleep)
                        .font(.system(size: 11.5))
                        .foregroundStyle(.white.opacity(0.8))
                        .toggleStyle(.switch)
                        .controlSize(.small)
                }
                .padding(11)
                .background(Color.white.opacity(0.045), in: RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.white.opacity(0.08), lineWidth: 1))

                Spacer(minLength: 0)

                HStack {
                    Button {
                        model.openPacks()
                    } label: {
                        Label("自定义语音包", systemImage: "folder.fill")
                            .font(.system(size: 11.5, weight: .medium))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)

                    Spacer()

                    Button("退出应用") { NSApp.terminate(nil) }
                        .buttonStyle(.plain)
                        .font(.system(size: 11.5))
                        .foregroundStyle(.white.opacity(0.45))
                }
            }
            .frame(maxWidth: .infinity)
        }
        .padding(18)
        .frame(width: 790, height: 604)
        .background(Color(red: 0.06, green: 0.08, blue: 0.11))
        .preferredColorScheme(.dark)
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
