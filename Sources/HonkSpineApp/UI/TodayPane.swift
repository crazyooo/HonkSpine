import HonkSpineCore
import SwiftUI

struct TodayPane: View {
    @ObservedObject var model: AppCoordinator
    let height: CGFloat

    var body: some View {
        let extra = max(0, height - 500)
        VStack(spacing: 15) {
            challenge
                .frame(minHeight: 218 + extra * 0.46)
                .background(DeskDots().opacity(0.45))
                .deskCard(fill: GooseInk.mint)
            ReminderOptions(model: model)
                .padding(.horizontal, 18).padding(.vertical, 15)
                .frame(minHeight: 152 + extra * 0.30)
                .deskCard()
            stretch
                .frame(minHeight: 100 + extra * 0.24)
                .deskCard()
        }
        .monospacedDigit()
    }

    private var challenge: some View {
        let stats = model.snapshot
        let best = stats?.longestStreak ?? 0
        let badge = DailyBadge(seconds: best)
        let target = badge.next?.rawValue ?? 1800
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("今日最长连击", systemImage: "trophy").deskTitle()
                Spacer()
                Text(badge.title).font(.system(size: 13, weight: .heavy))
                    .padding(.horizontal, 12).padding(.vertical, 5)
                    .background(GooseInk.paper, in: Capsule())
                    .overlay(Capsule().strokeBorder(GooseInk.ink, lineWidth: 1.5))
                    .rotationEffect(.degrees(3))
            }
            HStack(alignment: .bottom) {
                Text(deskClock(best))
                    .font(.system(size: 56, weight: .black, design: .rounded)).italic()
                    .lineLimit(1).minimumScaleFactor(0.55)
                    .accessibilityLabel("今日最长连击 \(best / 60) 分 \(best % 60) 秒")
                Spacer(minLength: 4)
                VStack(alignment: .trailing, spacing: 3) {
                    Text("\(stats?.todayXP ?? 0) XP").font(.system(size: 24, weight: .heavy, design: .rounded))
                    Text(stats?.deltaVsYesterdayAtSameTime.map { String(format: "比昨日此时 %+d", $0) }
                        ?? "今日经验")
                        .font(.system(size: 12, weight: .medium))
                }
                .lineLimit(1).minimumScaleFactor(0.7)
                .padding(.bottom, 6)
            }
            DeskTrack(value: Double(best) / Double(target), color: GooseInk.ink)
            Text(badge.next.map { "连击到 \(deskClock($0.rawValue)) 解锁「\($0.title)」" }
                ?? "今日称号已集齐，起身活动一下吧。")
                .font(.system(size: 13, weight: .semibold))
            Rectangle().fill(GooseInk.ink.opacity(0.25)).frame(height: 1)
            HStack(spacing: 4) {
                Text("当前连击  \(deskClock(Int(stats?.streak ?? 0)))")
                Spacer(minLength: 2)
                Text("招架  \(stats?.perfectParries ?? 0) 次")
                Spacer(minLength: 2)
                Text("\(stats?.totalXP ?? 0) XP 可用")
            }
            .font(.system(size: 12, weight: .semibold))
            .lineLimit(1).minimumScaleFactor(0.8)
        }
        .padding(.horizontal, 19).padding(.vertical, 15)
    }

    private var stretch: some View {
        let active = model.stretchStage != .idle
        return HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 6) {
                Label("15 秒颈椎操", systemImage: "figure.mind.and.body").deskTitle()
                Text(active ? "看左侧提示，按舒服的幅度活动。" :
                    model.cameraRunning ? "跟着大鹅缓慢舒展，量力而行。" : "开启摄像头后就能跟练。").deskDetail()
            }
            Spacer(minLength: 0)
            Button(active ? "结束舒展" : "开始舒展") {
                if active { model.cancelStretchGame() } else { model.startStretchGame() }
            }
            .buttonStyle(DeskButton(fill: model.cameraRunning ? GooseInk.gold : GooseInk.card))
            .disabled(!model.cameraRunning || model.calibrating || model.countdownSeconds > 0)
        }
        .padding(18)
    }
}

struct ReminderOptions: View {
    @ObservedObject var model: AppCoordinator

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("提醒方式", systemImage: "bell").deskTitle()
                Spacer()
                Toggle("醒目模式", isOn: $model.vividReminders)
                    .toggleStyle(.switch).controlSize(.small).tint(GooseInk.green)
                    .font(.system(size: 13, weight: .semibold))
                    .fixedSize().padding(.trailing, 6)
                    .help("用红色大字提醒，坐直后变绿。关闭可换回黄卡。")
                Button(action: model.simulate) {
                    Label(model.simulated ? "正在预览" : "静音预览", systemImage: "play")
                }
                .deskLink().disabled(model.reminderVisible)
                .help("只在当前屏幕演示，不发声、不扣分")
            }
            HStack(spacing: 10) {
                ForEach(AlertIntensity.allCases, id: \.self) { mode in
                    let selected = mode == model.alertIntensity
                    Button { model.alertIntensity = mode } label: {
                        Label(mode.label, systemImage: mode == .corner ? "macwindow" : "viewfinder")
                    }
                    .buttonStyle(DeskButton(fill: selected ? GooseInk.ink : GooseInk.card,
                                            expand: true, height: 40))
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
            Text((model.alertIntensity == .fullscreen ? "所有屏幕同步，Esc 跳过。" : "在大鹅旁边提醒，不打断打字。")
                 + (model.vividReminders ? "坐直变绿，稳住 2 秒收起。" : "坐直 2 秒自动收起。"))
                .deskDetail()
        }
    }
}

struct PreferencesPane: View {
    @ObservedObject var model: AppCoordinator

    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            VStack(alignment: .leading, spacing: 14) {
                Text("声音与启动").deskTitle()
                DetectionPreferences(model: model)
                HStack {
                    Label(model.headphonesReady ? "耳机已连接" : "未检测到耳机", systemImage: "headphones").deskDetail()
                    Spacer()
                    Button("打开语音包目录 ↗", action: model.openPacks).deskLink()
                }
                Divider()
                Toggle("使用电池时自动休眠", isOn: $model.batterySleep)
                Toggle(model.launchAtLoginNeedsApproval ? "开机启动 · 待系统批准" : "开机启动",
                       isOn: Binding(get: { model.launchAtLogin }, set: model.setLaunchAtLogin))
                if !model.notice.isEmpty { Text(model.notice).deskDetail() }
            }
            .toggleStyle(.switch).controlSize(.small)
            .padding(18).deskCard()
            VStack(alignment: .leading, spacing: 11) {
                Text("快捷操作").deskTitle()
                shortcut("校准当前坐姿", "⌥ ⌘ C")
                shortcut("休战或恢复", "⌥ ⌘ P")
                shortcut("开关摄像头", "⌥ ⌘ E")
                shortcut("跳过全屏提醒", "Esc")
                Divider()
                DisclosureGroup("查看监测数据", isExpanded: $model.debugExpanded) {
                    readings
                }
            }
            .padding(18).deskCard()
            HStack {
                Button("管理联机", action: model.showFriends)
                Button("召回大鹅", action: model.summonPetToCurrentScreen)
                Button("退出应用") { NSApp.terminate(nil) }
            }
            .buttonStyle(DeskButton(expand: true))
        }
    }

    private func shortcut(_ label: String, _ key: String) -> some View {
        HStack {
            Text(label)
            Spacer()
            Text(key).font(.system(size: 12, weight: .bold))
                .padding(.horizontal, 8).padding(.vertical, 2)
                .background(GooseInk.softMint, in: RoundedRectangle(cornerRadius: 6))
        }
    }

    private var readings: some View {
        let g = model.geometry
        let face = model.overlay?.faceBox != nil
        let body = model.overlay?.leftShoulder != nil && model.overlay?.rightShoulder != nil
        func fmt(_ n: Double?) -> String { n.map { String(format: "%.2f", $0) } ?? "—" }
        return VStack(alignment: .leading, spacing: 6) {
            Text("人脸 \(face ? "已入镜" : "未入镜") · 双肩 \(body ? "已入镜" : "未入镜")")
            Text("亮度 \(Int(model.luma)) · 键鼠空闲 \(Int(model.idle)) 秒")
            Text("塌腰 \(fmt(g?.slouch)) · 距离 \(fmt(g?.zoom)) 倍 · 头倾 \(fmt(g?.roll))°")
            Text("缩脖 \(fmt(g?.neckCollapse)) · 肩斜 \(fmt(g?.shoulderTilt))°")
            if g?.ipdUnstable == true { Text("双眼距离不稳定，大鹅正在参考脸部高度。") }
        }
        .deskDetail().monospacedDigit().frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, 7)
    }
}

struct DetectionPreferences: View {
    @ObservedObject var model: AppCoordinator

    var body: some View {
        Group {
            Picker("提醒声音", selection: $model.audioPolicy) {
                ForEach(AudioPolicy.allCases, id: \.self) { Text($0.label).tag($0) }
            }
            Picker("检测灵敏度", selection: $model.sensitivity) {
                ForEach(Sensitivity.allCases, id: \.self) { Text($0.label).tag($0) }
            }
        }
        .pickerStyle(.segmented).controlSize(.regular)
    }
}
