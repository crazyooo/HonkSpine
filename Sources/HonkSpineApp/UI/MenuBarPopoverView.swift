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

struct MenuBarPopoverView: View {
    @ObservedObject var model: AppCoordinator

    var body: some View {
        GeometryReader { geo in
            let slim = geo.size.width < 815
            let small = geo.size.height < 659
            let margin: CGFloat = small || slim ? 14 : 20
            let width = min(1040, geo.size.width)
            let half = (width - margin * 3) / 2
            let height = min(629, max(490, geo.size.height - (small ? 64 : 74) - margin * 2))
            VStack(spacing: 0) {
                header(slim: slim)
                    .frame(width: width, height: small ? 62 : 72)
                Rectangle().fill(GooseInk.ink).frame(height: 2)
                ScrollView {
                    HStack(alignment: .top, spacing: margin) {
                        MonitorPane(model: model, height: height, compact: small)
                            .frame(width: half)
                        VStack(alignment: .leading, spacing: 14) {
                            switch model.page {
                            case .today:
                                TodayPane(model: model, height: height)
                            case .desk:
                                DeskSetupPane(model: model)
                            case .ranking:
                                RankingPane(model: model)
                            case .settings:
                                PreferencesPane(model: model)
                            }
                            if !model.storageNotice.isEmpty {
                                Text(model.storageNotice).foregroundStyle(GooseInk.warning).font(.callout)
                            }
                        }
                        .frame(width: half)
                    }
                    .padding(margin)
                    .frame(maxWidth: .infinity)
                }
                .id(model.page)
            }
        }
        .background(GooseInk.paper)
        .foregroundStyle(GooseInk.ink)
        .tint(GooseInk.green)
        .environment(\.colorScheme, .light)
        .sheet(item: $model.sharing) { destination in
            switch destination {
            case .friends:
                FriendsSheet(lobby: model.lobby) { invite in
                    model.sharing = .poster(.room(invite), invite.message)
                }
                .onDisappear {
                    model.leaderboardOnlineTab = model.lobby.enabled
                    if model.lobby.enabled && model.lobby.scope == "room" && model.lobby.currentRoom != nil {
                        model.page = .ranking
                    }
                }
            case .poster(let content, let text):
                PosterSheet(content: content, message: text, showFriends: model.showFriends)
            }
        }
    }

    private func header(slim: Bool) -> some View {
        HStack(spacing: 6) {
            DeskGoose().frame(width: slim ? 37 : 45, height: slim ? 37 : 45).rotationEffect(.degrees(-6))
            VStack(alignment: .leading, spacing: 1) {
                Text("大鹅指挥台").font(.system(size: slim ? 17 : 20, weight: .black))
                Text("HONKSPINE").font(.system(size: 10, weight: .black)).tracking(2.2)
            }
            Spacer(minLength: 4)
            ForEach(ConsolePage.allCases, id: \.self) { page in
                let selected = model.page == page
                Button {
                    model.page = page
                    if page == .ranking && model.leaderboardOnlineTab && model.lobby.enabled {
                        model.lobby.refresh()
                    }
                } label: {
                    Text(page.rawValue).font(.system(size: 14, weight: .bold))
                        .frame(width: slim ? 47 : 61, height: 35)
                        .foregroundStyle(selected ? GooseInk.paper : GooseInk.ink)
                        .background(selected ? GooseInk.ink : .clear, in: RoundedRectangle(cornerRadius: 9))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
            Spacer(minLength: 4)
            Button(action: model.showDailyReport) { Label("晒战报", systemImage: "photo") }
                .buttonStyle(DeskButton(fill: GooseInk.mint, size: slim ? 12 : 14, raised: true, height: 37))
                .padding(.trailing, 5)
            Button(action: model.showFriends) { Label("邀朋友", systemImage: "person.badge.plus") }
                .buttonStyle(DeskButton(fill: GooseInk.gold, size: slim ? 12 : 14, raised: true, height: 37))
        }
        .padding(.horizontal, slim ? 16 : 24)
    }
}

private struct MonitorPane: View {
    @ObservedObject var model: AppCoordinator
    let height: CGFloat
    let compact: Bool

    private var status: String {
        if model.countdownSeconds > 0 || model.calibrating { return "校准中" }
        if model.stretchStage != .idle { return "舒展中" }
        switch model.state {
        case .eyesClosed: return "摄像头已关"
        case .critical: return "请坐直"
        case .good: return "坐姿良好"
        case .grace: return "调整坐姿"
        case .warning: return "大鹅预警"
        default: return model.state.rawValue
        }
    }

    private var currentScene: String {
        guard model.onboardingCompleted else { return "校准工位" }
        return model.scenes.first { $0.id == model.activeSceneID }?.name
            ?? (model.baselineSnapshot == nil ? "校准工位" : model.deskLayout.label)
    }

    private var liveHint: String {
        if !model.cameraRunning { return "等待画面" }
        if model.state == .lowLight { return "请调亮灯光" }
        if model.overlay?.faceBox == nil { return "请让脸部入镜" }
        if model.baselineSnapshot == nil { return "尚未校准" }
        return model.geometry?.bodyPoseActive == true ? "面部与肩颈" : "面部监测"
    }

    var body: some View {
        let warn = [.critical, .warning, .grace, .cameraUnavailable].contains(model.state)
        VStack(alignment: .leading, spacing: compact ? 9 : 13) {
            HStack {
                Text("坐姿监测").deskTitle()
                Spacer()
                Text(status)
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(warn ? GooseInk.warning : GooseInk.green)
                    .padding(.horizontal, 11).padding(.vertical, 5)
                    .background(warn ? GooseInk.softGold.opacity(0.42) : GooseInk.softMint, in: Capsule())
            }
            Spacer(minLength: 0)
            ZStack {
                if model.cameraRunning {
                    GooseInk.ink
                    CameraPreviewView(session: model.previewSession)
                    PostureHUDOverlay(overlay: model.overlay, baseline: model.baselineSnapshot,
                                      geometry: model.geometry, sensitivity: model.sensitivity,
                                      layout: model.deskLayout, state: model.state,
                                      calibrating: model.calibrating, countdown: model.countdownSeconds)
                    liveOverlay
                } else {
                    GooseInk.softMint
                    DeskDots()
                    idleCamera
                }
            }
            .aspectRatio(4 / 3, contentMode: .fit)
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .frame(maxWidth: .infinity, maxHeight: min(336, max(213, height - (compact ? 252 : 267))))
            Spacer(minLength: 0)
            HStack {
                Button { model.page = .desk } label: {
                    HStack(spacing: 6) {
                        Text(currentScene).lineLimit(1).truncationMode(.middle)
                        Image(systemName: "chevron.right").font(.caption.bold())
                    }
                }
                .buttonStyle(.plain).foregroundStyle(GooseInk.green).font(.system(size: 13, weight: .bold))
                Spacer()
                Text(liveHint).deskDetail()
            }
            if model.cameraRunning {
                meters
            } else {
                HStack(spacing: 5) {
                    milestone("10 秒", "偏离预警")
                    Image(systemName: "chevron.right")
                    milestone("25 秒", "大鹅提醒")
                    Image(systemName: "chevron.right")
                    milestone("2 秒", "坐直解除")
                }
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(GooseInk.muted).padding(.vertical, 9)
                .background(GooseInk.paper, in: RoundedRectangle(cornerRadius: 10))
            }
            Label("画面只在本机处理，战报不含画面。", systemImage: "checkmark.shield")
                .font(.system(size: 12, weight: .semibold)).foregroundStyle(GooseInk.green)
            if model.cameraRunning || (model.state != .eyesClosed && model.state != .truce) {
                HStack(spacing: 10) {
                    Button("关闭摄像头", action: model.toggleEyes)
                    Button(model.truceUntil == nil ? "休战 30 分钟" : "结束休战", action: model.toggleTruce)
                }
                .buttonStyle(DeskButton(expand: true))
            }
        }
        .padding(compact ? 14 : 19)
        .frame(maxWidth: .infinity, minHeight: height, idealHeight: height)
        .deskCard()
    }

    private func milestone(_ value: String, _ label: String) -> some View {
        VStack(spacing: 3) {
            Text(value).font(.system(size: 16, weight: .heavy, design: .rounded)).foregroundStyle(GooseInk.ink)
            Text(label)
        }
        .frame(maxWidth: .infinity)
    }

    private var idleTitle: String {
        switch model.state {
        case .eyesClosed: return "大鹅准备上岗！"
        case .truce:
            let remaining = max(1, Int(ceil((model.truceUntil?.timeIntervalSinceNow ?? 0) / 60)))
            return "休战中 · 还剩 \(remaining) 分钟"
        case .meetingPaused: return "开麦中，结束后自动恢复"
        case .batteryPaused: return "使用电池，暂时休眠"
        case .cameraUnavailable: return "请检查摄像头权限和连接"
        case .locked: return "解锁后自动恢复"
        default: return "正在准备摄像头…"
        }
    }

    private var idleCamera: some View {
        VStack(spacing: compact ? 7 : 11) {
            DeskGoose()
                .frame(width: compact ? 106 : 153, height: compact ? 106 : 153)
                .overlay(alignment: .topTrailing) {
                    Text("嘎！").font(.system(size: 14, weight: .black))
                        .padding(.leading, 7).padding(.vertical, 3)
                        .background(GooseInk.gold, in: Capsule())
                        .overlay(Capsule().strokeBorder(GooseInk.ink, lineWidth: 2))
                        .rotationEffect(.degrees(12)).offset(x: 34, y: 7)
                }
            Text(idleTitle).font(.system(size: 17, weight: .heavy))
            Group {
                switch model.state {
                case .batteryPaused: Button("本次继续使用", action: model.resumeBattery)
                case .eyesClosed: Button("开启摄像头", action: model.toggleEyes)
                case .truce: Button("结束休战", action: model.toggleTruce)
                case .cameraUnavailable: Button("重试摄像头", action: model.retry)
                default: EmptyView()
                }
            }
            .buttonStyle(DeskButton(fill: GooseInk.ink, height: 36))
        }
    }

    @ViewBuilder private var liveOverlay: some View {
        VStack(spacing: 6) {
            if model.stretchStage != .idle {
                HStack {
                    Text("颈椎操   \(model.stretchSeconds) / 15 秒").foregroundStyle(GooseInk.mint)
                    Spacer()
                    Button("退出", action: model.cancelStretchGame).buttonStyle(.plain)
                }
                Text(model.stretchStage.prompt).frame(maxWidth: .infinity, alignment: .leading)
                DeskTrack(value: model.stretchHoldProgress, height: 8)
            } else if model.countdownSeconds > 0 {
                Text("\(model.countdownSeconds)").font(.system(size: 43, weight: .black))
                Text("转向平时看的屏幕，自然坐直")
            } else if model.calibrating {
                Text(model.calibratingTarget == .front ? "看着摄像头，保持坐直…" : "看着主屏，保持坐直…")
            } else if model.baselineSnapshot == nil {
                Text("在「工位」里校准坐姿，开启巡逻。")
            } else if model.state == .warning || model.state == .critical || model.state == .grace {
                Text((model.geometry?.reason ?? model.reason).guidance.title + "，稳住 2 秒")
            }
        }
        .font(.system(size: 13, weight: .bold))
        .foregroundStyle(.white)
        .padding(10)
        .background(.black.opacity(0.76), in: RoundedRectangle(cornerRadius: 10))
        .opacity(model.stretchStage != .idle || model.countdownSeconds > 0 || model.calibrating ||
                 model.baselineSnapshot == nil || [.warning, .critical, .grace].contains(model.state) ? 1 : 0)
        .padding(10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
    }

    private var meters: some View {
        let g = model.geometry
        let limits = model.sensitivity.limits
        let neck = (g?.neckCollapse ?? 0) / limits.neckCollapse
        let shoulder = (g?.shoulderTilt ?? 0) / limits.shoulderTilt
        return VStack(spacing: 7) {
            HStack(spacing: 18) {
                meter("塌腰", ratio: (g?.slouch ?? 0) / limits.slouch)
                meter("探头", ratio: ((g?.zoom ?? 1) - 1) / (limits.zoom - 1))
            }
            HStack(spacing: 18) {
                meter("歪头", ratio: (g?.roll ?? 0) / limits.roll)
                meter("颈肩", ratio: g?.bodyPoseActive == true ? max(neck, shoulder) : 0)
            }
        }
    }

    private func meter(_ label: String, ratio: Double) -> some View {
        let color = ratio >= 1 ? GooseInk.warning : GooseInk.green
        return HStack(spacing: 8) {
            Text(label).font(.system(size: 12, weight: .medium))
                .foregroundStyle(ratio >= 1 ? color : GooseInk.muted)
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(GooseInk.ink.opacity(0.12))
                    Capsule().fill(color).frame(width: geo.size.width * min(1, max(0, ratio / 1.5)))
                }
            }
            .frame(height: 7)
            if ratio >= 1 { Image(systemName: "exclamationmark").font(.caption.bold()).foregroundStyle(color) }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(label)
        .accessibilityValue(model.geometry == nil ? "等待画面" : (ratio >= 1 ? "请调整" : "正常范围"))
    }
}
