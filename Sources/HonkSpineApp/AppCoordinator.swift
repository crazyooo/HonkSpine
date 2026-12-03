import AVFoundation
import AppKit
import ServiceManagement
import HonkSpineCore

enum CalibrationTarget { case front, work }
enum PetMoodBubble { case none, love, annoyed, parry, bribed, stretch }
enum StretchStage: Int {
    case idle = 0, tiltFirst = 1, tiltSecond = 2, lookUp = 3, completed = 4
    var prompt: String {
        switch self {
        case .idle: return ""
        case .tiltFirst: return "动作 1/3：头向任意一侧歪一下，保持 1 秒"
        case .tiltSecond: return "动作 2/3：很好！现在向反方向歪一下，保持 1 秒"
        case .lookUp: return "动作 3/3：下巴微抬看上方，舒展颈椎"
        case .completed: return "🎉 颈椎操完成！护颈能量满格！"
        }
    }
}

final class AppCoordinator: ObservableObject {
    @Published private(set) var state: PostureState = .uncalibrated
    @Published private(set) var snapshot: GameSnapshot?
    @Published private(set) var geometry: Geometry?
    @Published private(set) var overlay: VisionOverlay?
    @Published private(set) var baselineSnapshot: CalibrationBaseline?
    @Published private(set) var frontBaselineSnapshot: CalibrationBaseline?
    @Published private(set) var cameraRunning = false
    @Published private(set) var headphonesReady = false
    @Published private(set) var luma = 0.0
    @Published private(set) var idle = 0.0
    @Published private(set) var notice = ""
    @Published private(set) var storageNotice = ""
    @Published private(set) var calibrating = false
    @Published private(set) var calibratingTarget: CalibrationTarget = .work
    @Published private(set) var countdownSeconds = 0
    @Published private(set) var warningCountdown: Double?
    @Published private(set) var recoveryProgress: Double = 0
    @Published private(set) var shakenAt = Date.distantPast
    @Published private(set) var recoveredAt = Date.distantPast
    @Published private(set) var parryAt = Date.distantPast
    @Published private(set) var petBubbleKind: PetMoodBubble = .none
    @Published private(set) var petBubbleText = ""
    @Published private(set) var petBubbleAt = Date.distantPast
    @Published private(set) var stretchStage: StretchStage = .idle
    @Published private(set) var stretchHoldProgress: Double = 0
    @Published var petCenterOnScreen = CGPoint(x: 1200, y: 120)
    @Published private(set) var reason = CritiqueReason.slouch
    @Published private(set) var subtitle = ""
    @Published private(set) var simulated = false
    @Published private(set) var truceUntil: Date?
    @Published private(set) var closed = false
    @Published var onboardingCompleted: Bool { didSet { defaults.set(onboardingCompleted, forKey: "onboardingCompleted") } }
    @Published var onboardingStep = 1
    @Published var deskLayout: DeskLayout { didSet { defaults.set(deskLayout.rawValue, forKey: "deskLayout"); machine.reset() } }
    @Published var scenes: [PostureScene] = []
    @Published var activeSceneID: UUID?
    @Published var draftSceneName = "外接大屏工位"
    @Published private(set) var draftFrontBaseline: CalibrationBaseline?
    @Published private(set) var draftWorkBaseline: CalibrationBaseline?
    @Published var sensitivity: Sensitivity { didSet { defaults.set(sensitivity.rawValue, forKey: "sensitivity"); machine.reset() } }
    @Published var audioPolicy: AudioPolicy { didSet { defaults.set(audioPolicy.rawValue, forKey: "audio"); if !audible { audio.stop() } } }
    @Published var alertIntensity: AlertIntensity { didSet { defaults.set(alertIntensity.rawValue, forKey: "alertIntensity") } }
    @Published var batterySleep: Bool { didSet { defaults.set(batterySleep, forKey: "battery"); reconcile() } }
    @Published var launchAtLogin = false
    @Published private(set) var launchAtLoginNeedsApproval = false
    @Published var leaderboardExpanded = false
    @Published var leaderboardOnlineTab = false
    @Published var onlineEnabled: Bool { didSet { defaults.set(onlineEnabled, forKey: "onlineEnabled"); if onlineEnabled { syncOnlineNow() } } }
    @Published var onlineServerURL: String { didSet { defaults.set(onlineServerURL, forKey: "onlineServerURL") } }
    @Published var onlineNickname: String { didSet { defaults.set(onlineNickname, forKey: "onlineNickname") } }
    @Published var onlineShareGlobal: Bool { didSet { defaults.set(onlineShareGlobal, forKey: "onlineShareGlobal") } }
    @Published var onlineRoomCode: String { didSet { defaults.set(onlineRoomCode, forKey: "onlineRoomCode") } }
    @Published var onlineRoomName: String { didSet { defaults.set(onlineRoomName, forKey: "onlineRoomName") } }
    @Published var onlineScope = "global" // "global" | "room"
    @Published var onlinePeriod = "today" // "today" | "week"
    @Published var roomCodeInput = ""
    @Published private(set) var onlineEntries: [OnlineBoardEntry] = []
    @Published private(set) var onlineStatusText = ""
    @Published private(set) var onlineSyncing = false
    @Published var onlineConfigExpanded = false
    @Published var debugExpanded = false
    var myUserUUIDString: String { stats?.userUUID.uuidString ?? fallbackUserUUID }
    var previewSession: AVCaptureSession { camera.previewSession }
    var statusChanged: ((String) -> Void)?
    private let defaults = UserDefaults.standard
    private let scenesFile: URL
    private let fallbackUserUUID: String
    private let camera = CameraCaptureService(), guardService = SystemGuardService(), hotkeys = GlobalHotKeyManager()
    private let audio: SoundFeedbackPlayer
    private let online = OnlineSyncService()
    private var onlineTimer: Timer?
    private var stats: GameStatsStore?
    private var machine = PostureStateMachine(), baseline: CalibrationBaseline?, secondaryBaseline: CalibrationBaseline?
    private var stretchHoldSince: Double?
    private var stretchFirstSign: Double = 1
    private var lastStretchInviteAt = Date.distantPast
    private var editingSceneID: UUID?
    private var scenesLoadFailed = false
    private var panels: FloatingPanelController?
    private var generation = 0, wanted: Bool?, batteryOverride = false, failed = false
    private var calibrationID = 0, samples: [PostureMetrics] = []
    private var lastSample: (PostureMetrics, Double)?, lastSave = Date.distantPast
    private var startedAt: Double?
    private var toastID = 0
    private var now: Double { ProcessInfo.processInfo.systemUptime }
    var audible: Bool {
        !guardService.otherAudio && !guardService.meeting && !guardService.screenUnavailable &&
        (audioPolicy == .always || (audioPolicy == .headphonesOnly && guardService.headphones))
    }

    init() {
        let root = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("HonkSpine")
        scenesFile = root.appendingPathComponent("scenes.json")
        if let savedFallback = defaults.string(forKey: "fallbackUserUUID") {
            fallbackUserUUID = savedFallback
        } else {
            let created = UUID().uuidString
            defaults.set(created, forKey: "fallbackUserUUID")
            fallbackUserUUID = created
        }
        audio = SoundFeedbackPlayer(root: root)
        onboardingCompleted = defaults.bool(forKey: "onboardingCompleted")
        deskLayout = DeskLayout(rawValue: defaults.string(forKey: "deskLayout") ?? "") ?? .sideDisplay
        sensitivity = Sensitivity(rawValue: defaults.string(forKey: "sensitivity") ?? "") ?? .balanced
        audioPolicy = AudioPolicy(rawValue: defaults.string(forKey: "audio") ?? "") ?? .headphonesOnly
        alertIntensity = AlertIntensity(rawValue: defaults.string(forKey: "alertIntensity") ?? "") ?? .fullscreen
        batterySleep = defaults.object(forKey: "battery") as? Bool ?? false
        onlineEnabled = defaults.bool(forKey: "onlineEnabled")
        onlineServerURL = defaults.string(forKey: "onlineServerURL") ?? "https://goose.crazymaxcode.com"
        onlineNickname = defaults.string(forKey: "onlineNickname") ?? (NSFullUserName().isEmpty ? "大鹅宿主" : NSFullUserName())
        onlineShareGlobal = defaults.object(forKey: "onlineShareGlobal") as? Bool ?? true
        onlineRoomCode = defaults.string(forKey: "onlineRoomCode") ?? ""
        onlineRoomName = defaults.string(forKey: "onlineRoomName") ?? ""
        leaderboardOnlineTab = defaults.bool(forKey: "onlineEnabled")
        onlineConfigExpanded = !defaults.bool(forKey: "onlineEnabled")
        refreshLaunchAtLoginStatus()
        closed = defaults.bool(forKey: "closed")
        truceUntil = defaults.object(forKey: "truceUntil") as? Date
        loadScenes()
        if scenes.isEmpty { onboardingCompleted = false }
        if baseline == nil, let data = defaults.data(forKey: "baseline") {
            baseline = try? JSONDecoder().decode(CalibrationBaseline.self, from: data)
            baselineSnapshot = baseline
        }
        draftSceneName = deskLayout == .sideDisplay ? "外接大屏工位" : "MacBook 正对工位"
        do {
            stats = try GameStatsStore(file: root.appendingPathComponent("stats.json"))
            snapshot = stats?.snapshot(at: Date())
        } catch { storageNotice = "无法读取积分档案，已暂停记分以保留原记录。" }
        do { try audio.prepare() } catch { notice = "语音包目录创建失败，请检查文件夹权限。" }
    }

    func start() {
        panels = FloatingPanelController(model: self)
        panels?.showPet()
        panels?.showControlPanel()
        camera.onFrame = { [weak self] token, frame, overlay in
            guard let self, token == self.generation, self.wanted == true else { return }
            self.overlay = overlay
            self.receive(frame)
        }
        camera.onRunning = { [weak self] token in
            guard let self, token == self.generation else { return }
            self.cameraRunning = true
            self.startedAt = self.now
        }
        camera.onError = { [weak self] token, message in
            guard let self, token == self.generation else { return }
            self.cameraRunning = false
            self.failed = true; self.notice = message; self.reconcile()
        }
        hotkeys.action = { [weak self] id in
            switch id { case 1: self?.calibrate(); case 2: self?.toggleTruce(); default: self?.toggleEyes() }
        }
        if !hotkeys.start() { notice = "部分快捷键已被占用，可使用菜单栏操作。" }
        guardService.ownAudioActive = { [weak self] in self?.audio.active ?? false }
        guardService.onChange = { [weak self] in self?.reconcile() }
        guardService.start()
        let syncTimer = Timer(timeInterval: 40, repeats: true) { [weak self] _ in
            guard let self, self.onlineEnabled else { return }
            self.syncOnlineNow()
        }
        RunLoop.main.add(syncTimer, forMode: .common)
        self.onlineTimer = syncTimer
        if onlineEnabled { syncOnlineNow() }
    }

    private func gate() -> PostureState? {
        if closed { return .eyesClosed }
        if guardService.screenUnavailable { return .locked }
        if guardService.meeting { return .meetingPaused }
        if let truceUntil, truceUntil > Date() { return .truce }
        if guardService.battery && batterySleep && !batteryOverride { return .batteryPaused }
        if failed { return .cameraUnavailable }
        return nil
    }

    private func reconcile() {
        idle = guardService.idle
        headphonesReady = guardService.headphones
        if !guardService.battery { batteryOverride = false }
        if let until = truceUntil, until <= Date() { truceUntil = nil; defaults.removeObject(forKey: "truceUntil") }
        let pause = gate()
        let enable = pause == nil
        if wanted != enable {
            wanted = enable
            generation += 1
            machine.reset(); lastSample = nil; geometry = nil; overlay = nil
            if !enable { cameraRunning = false }
            cancelCalibration()
            camera.setEnabled(enable, generation: generation)
            startedAt = nil
            if enable { notice = ""; apply(PostureUpdate(.searching)) }
        }
        if let pause {
            if state != pause { dismissToast(); audio.stop() }
            if state != pause { apply(PostureUpdate(pause)); save() }
            else {
                let date = Date()
                stats?.record(PostureUpdate(pause), at: date)
                snapshot = stats?.snapshot(at: date)
            }
        } else if idle >= 600 && state != .idlePaused {
            machine.reset(); warningCountdown = nil; recoveryProgress = 0; apply(PostureUpdate(.idlePaused))
        } else if let last = lastSample?.1 ?? startedAt, now - last > 15 {
            failed = true; notice = "尚未收到摄像头画面，请检查权限与连接后重试。"; reconcile(); return
        }
        if !audible && audio.active { audio.stop() }
        if Date().timeIntervalSince(lastSave) >= 10 { save() }
    }

    private func receive(_ frame: PostureMetrics) {
        lastSample = (frame, now); luma = frame.lumaMean
        if calibrating {
            let layoutForStep: DeskLayout = (calibratingTarget == .front) ? .facingCamera : deskLayout
            if frame.isCalibratable(for: layoutForStep) { samples.append(frame) } else { samples.removeAll() }
            return
        }
        if stretchStage != .idle && stretchStage != .completed {
            evaluateStretch(frame)
            return
        }
        let update = machine.step(at: now, metrics: frame, baseline: baseline,
                                  secondaryBaseline: secondaryBaseline,
                                  sensitivity: sensitivity, idleSeconds: idle, layout: deskLayout)
        geometry = machine.geometry
        warningCountdown = machine.warningCountdown
        recoveryProgress = machine.recoveryProgress
        apply(update)
    }

    private func evaluateStretch(_ frame: PostureMetrics) {
        guard frame.reliableFace else { stretchHoldSince = nil; stretchHoldProgress = 0; return }
        let baseRoll = baseline?.rollDeg ?? 0
        let baseY = baseline?.faceMidY ?? 0.55
        let rollDelta = frame.rollDeg - baseRoll
        let passed: Bool
        switch stretchStage {
        case .tiltFirst:
            passed = abs(rollDelta) >= 9.0
            if passed { stretchFirstSign = rollDelta >= 0 ? 1 : -1 }
        case .tiltSecond:
            passed = (rollDelta * -stretchFirstSign) >= 9.0
        case .lookUp:
            passed = frame.faceMidY >= baseY + 0.032
        default:
            passed = false
        }
        if passed {
            stretchHoldSince = stretchHoldSince ?? now
            let held = now - (stretchHoldSince ?? now)
            stretchHoldProgress = min(1.0, held / 1.1)
            if held >= 1.1 {
                stretchHoldSince = nil
                stretchHoldProgress = 0
                if stretchStage == .tiltFirst {
                    stretchStage = .tiltSecond
                    if audible { audio.effect("parry") }
                } else if stretchStage == .tiltSecond {
                    stretchStage = .lookUp
                    if audible { audio.effect("parry") }
                } else if stretchStage == .lookUp {
                    stretchStage = .completed
                    do {
                        let awarded = try stats?.claimStretchReward(100, cooldown: 1800, at: Date()) ?? false
                        snapshot = stats?.snapshot(at: Date())
                        if awarded {
                            showPetBubble(.stretch, "颈椎操通关！+100 XP 🎁")
                        } else {
                            showPetBubble(.stretch, "舒展完成！冷却中本次不重复加分")
                        }
                    } catch {
                        storageNotice = "颈椎操奖励写入失败，请检查磁盘与文件权限。"
                    }
                    if audible { audio.effect("levelup") }
                    camera.setRate(state.sampleRate)
                    DispatchQueue.main.asyncAfter(deadline: .now() + 3.5) { [weak self] in
                        if self?.stretchStage == .completed { self?.stretchStage = .idle }
                    }
                }
            }
        } else {
            stretchHoldSince = nil
            stretchHoldProgress = max(0, stretchHoldProgress - 0.15)
        }
    }

    func startStretchGame() {
        guard gate() == nil else { notice = "请先开启摄像头再做颈椎操。"; return }
        dismissToast()
        machine.reset()
        stretchStage = .tiltFirst
        stretchHoldSince = nil
        stretchHoldProgress = 0
        camera.setRate(6)
        showPetBubble(.stretch, "跟我一起做 15 秒颈椎操！")
    }

    func refreshLaunchAtLoginStatus() {
        let status = SMAppService.mainApp.status
        launchAtLogin = (status == .enabled)
        launchAtLoginNeedsApproval = (status == .requiresApproval)
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            refreshLaunchAtLoginStatus()
            if launchAtLoginNeedsApproval {
                notice = "请在「系统设置 → 通用 → 登录项」中允许大鹅督察开机启动。"
            } else {
                notice = launchAtLogin ? "已开启开机自动启动大鹅督察。" : "已关闭开机自启。"
            }
        } catch {
            refreshLaunchAtLoginStatus()
            notice = "将 HonkSpine.app 移入「应用程序」文件夹后即可开启开机自启。"
        }
    }

    func todayLeaderboard(at date: Date = Date()) -> [LeaderboardEntry] {
        LeaderboardEngine.todayBoard(playerXP: snapshot?.todayXP ?? 0, playerLevel: snapshot?.level ?? 1, at: date)
    }

    func copyDailyReport() {
        let nowDate = Date()
        let snap = snapshot ?? GameSnapshot(totalXP: 0, level: 1, todayXP: 0, longestStreak: 0, critiques: 0, perfectParries: 0, streak: 0, deltaVsYesterdayAtSameTime: nil)
        let board = todayLeaderboard(at: nowDate)
        let text = LeaderboardEngine.dailyReportText(snapshot: snap, board: board, date: nowDate)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        notice = "📋 今日脊柱体检战报已复制到剪贴板！"
        showPetBubble(.love, "战报已复制，快去炫耀吧！")
    }

    private func mappedOnlineStatus() -> String {
        switch state {
        case .good, .grace: return "good"
        case .warning: return "warning"
        case .critical: return "critical"
        case .truce: return "truce"
        default: return "sleeping"
        }
    }

    func syncOnlineNow() {
        let base = onlineServerURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !base.isEmpty else {
            onlineStatusText = "请先填写你的 VPS 域名或测试地址"
            return
        }
        onlineSyncing = true
        let snap = snapshot
        online.heartbeat(
            baseURL: base,
            userUUID: myUserUUIDString,
            nickname: onlineNickname,
            level: snap?.level ?? 1,
            totalXP: snap?.totalXP ?? 0,
            todayXP: snap?.todayXP ?? 0,
            streakSeconds: Int(snap?.streak ?? 0),
            longestStreak: snap?.longestStreak ?? 0,
            critiques: snap?.critiques ?? 0,
            perfectParries: snap?.perfectParries ?? 0,
            status: mappedOnlineStatus(),
            roomCode: onlineRoomCode.isEmpty ? nil : onlineRoomCode,
            shareGlobal: onlineShareGlobal
        ) { [weak self] result in
            guard let self else { return }
            switch result {
            case .success(let res):
                if let latest = res.pokes.last {
                    self.shakenAt = Date()
                    self.showPetBubble(.annoyed, "📣 \(latest.message)")
                    if self.audible { self.audio.effect("honk") }
                }
                self.refreshOnlineBoard()
            case .failure(let err):
                self.onlineSyncing = false
                self.onlineStatusText = "同步失败：\(err.localizedDescription)"
            }
        }
    }

    func refreshOnlineBoard() {
        let base = onlineServerURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !base.isEmpty else { return }
        if onlineScope == "room" && onlineRoomCode.isEmpty {
            onlineEntries = []
            onlineSyncing = false
            onlineStatusText = "请先创建或输入房间码加入好友房"
            return
        }
        onlineSyncing = true
        online.fetchLeaderboard(baseURL: base, scope: onlineScope, period: onlinePeriod,
                                roomCode: onlineRoomCode.isEmpty ? nil : onlineRoomCode) { [weak self] result in
            guard let self else { return }
            self.onlineSyncing = false
            switch result {
            case .success(let board):
                self.onlineEntries = board.entries
                if let rName = board.room_name { self.onlineRoomName = rName }
                self.onlineStatusText = "已同步 · \(board.period == "today" ? board.day_key : board.week_key)"
            case .failure(let err):
                self.onlineStatusText = err.localizedDescription
            }
        }
    }

    func createOnlineRoom() {
        let base = onlineServerURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !base.isEmpty else { onlineStatusText = "请先填写服务器地址"; return }
        onlineSyncing = true
        let roomTitle = "\(onlineNickname.prefix(8))的护颈小队"
        online.createRoom(baseURL: base, userUUID: myUserUUIDString, nickname: onlineNickname, roomName: roomTitle) { [weak self] result in
            guard let self else { return }
            switch result {
            case .success(let res):
                self.onlineRoomCode = res.room_code
                self.onlineRoomName = res.room_name
                self.onlineScope = "room"
                self.onlineEnabled = true
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(res.room_code, forType: .string)
                self.notice = "🎉 好友房已创建：\(res.room_code)（已复制，快发给朋友！）"
                self.syncOnlineNow()
            case .failure(let err):
                self.onlineSyncing = false
                self.onlineStatusText = err.localizedDescription
            }
        }
    }

    func joinOnlineRoom() {
        let base = onlineServerURL.trimmingCharacters(in: .whitespacesAndNewlines)
        let code = roomCodeInput.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard !base.isEmpty, !code.isEmpty else { onlineStatusText = "请填写服务器地址和房间码"; return }
        onlineSyncing = true
        online.joinRoom(baseURL: base, userUUID: myUserUUIDString, nickname: onlineNickname, roomCode: code) { [weak self] result in
            guard let self else { return }
            switch result {
            case .success(let res):
                self.onlineRoomCode = res.room_code
                self.onlineRoomName = res.room_name
                self.roomCodeInput = ""
                self.onlineScope = "room"
                self.onlineEnabled = true
                self.notice = "✅ 已加入好友房「\(res.room_name)」(\(res.room_code))"
                self.syncOnlineNow()
            case .failure(let err):
                self.onlineSyncing = false
                self.onlineStatusText = err.localizedDescription
            }
        }
    }

    func leaveOnlineRoom() {
        let base = onlineServerURL.trimmingCharacters(in: .whitespacesAndNewlines)
        onlineRoomCode = ""
        onlineRoomName = ""
        onlineScope = "global"
        guard !base.isEmpty else { return }
        online.leaveRoom(baseURL: base, userUUID: myUserUUIDString) { [weak self] _ in
            self?.refreshOnlineBoard()
        }
    }

    func copyRoomCode() {
        guard !onlineRoomCode.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(onlineRoomCode, forType: .string)
        notice = "📋 好友房口令 \(onlineRoomCode) 已复制，快发给朋友！"
    }

    func pokeOnlinePlayer(_ targetUUID: String) {
        let base = onlineServerURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !base.isEmpty else { return }
        online.poke(baseURL: base, userUUID: myUserUUIDString, targetUUID: targetUUID) { [weak self] result in
            guard let self else { return }
            switch result {
            case .success(let res):
                self.notice = "📣 \(res.message ?? "已隔空嘎了 TA 一下！")"
                if self.audible { self.audio.effect("parry") }
            case .failure(let err):
                self.notice = err.localizedDescription
            }
        }
    }

    func openWebLeaderboard() {
        guard let url = online.webBoardURL(baseURL: onlineServerURL) else {
            notice = "请先填写你的联机服务器地址"
            return
        }
        NSWorkspace.shared.open(url)
    }

    func cancelStretchGame() {
        stretchStage = .idle
        stretchHoldSince = nil
        stretchHoldProgress = 0
        camera.setRate(state.sampleRate)
    }

    func petLoveReaction() {
        let lines = ["别光撸我，腰挺直了没？", "手感不错，赏你个笑脸～", "呼噜噜…继续保持这坐姿！", "再摸鹅毛要炸啦 ❤️"]
        showPetBubble(.love, lines.randomElement() ?? "开心！")
        if audible { audio.effect("parry") }
    }

    func pokeGooseReaction() {
        let lines = ["再戳我啄你鼠标了啊！！", "嘎！别戳大鹅，去干活！", "警告：正在激怒脊柱督察！"]
        shakenAt = Date()
        showPetBubble(.annoyed, lines.randomElement() ?? "嘎！！")
        if audible { audio.effect("honk") }
    }

    func bribeGoose() {
        let date = Date()
        do {
            if try stats?.spendXP(10, at: date) == true {
                snapshot = stats?.snapshot(at: date)
                dismissToast()
                truceUntil = date.addingTimeInterval(300)
                defaults.set(truceUntil, forKey: "truceUntil")
                reconcile()
                showPetBubble(.bribed, "收了你 10 XP，放你摸鱼 5 分钟，哼！")
                if audible { audio.effect("parry") }
            } else {
                notice = "XP 不足 10 点，暂时贿赂不了大鹅！"
                showPetBubble(.annoyed, "连 10 XP 都没有还想贿赂我？！")
                if audible { audio.effect("honk") }
            }
        } catch {
            storageNotice = "扣减 XP 写入失败，已取消本次贿赂。"
        }
    }

    private func showPetBubble(_ kind: PetMoodBubble, _ text: String) {
        petBubbleKind = kind
        petBubbleText = text
        petBubbleAt = Date()
    }

    private func apply(_ update: PostureUpdate) {
        let previous = state, oldLevel = snapshot?.level
        state = update.state
        let date = Date()
        stats?.record(update, at: date)
        snapshot = stats?.snapshot(at: date)
        if update.state != .critical && previous == .critical { dismissToast() }
        if update.state != previous { camera.setRate(update.state.sampleRate) }
        switch update.event {
        case .critique(let reason): showCrit(reason, demo: false)
        case .perfectParry:
            dismissToast()
            parryAt = Date()
            recoveredAt = Date()
            showPetBubble(.parry, "✨ PERFECT PARRY · 极限招架！")
            if audible { audio.effect("parry") }
        case .recovered:
            dismissToast()
            _ = audio.feedback("praise", audible: audible)
            recoveredAt = Date()
            showPetBubble(.love, "已挺直 · 保住连击！")
        case nil: break
        }
        if let level = snapshot?.level, let oldLevel, level > oldLevel, audible { audio.effect("levelup") }
        // Every 45m of continuous upright sitting, gently invite a 15s stretch break on the pet bubble.
        if let streak = snapshot?.streak, streak >= 2700,
           Date().timeIntervalSince(lastStretchInviteAt) >= 2700,
           stretchStage == .idle, state == .good {
            lastStretchInviteAt = Date()
            showPetBubble(.stretch, "连坐 45m 啦！右键做颈椎操 +100 XP")
        }
        let title = state.sleeping ? "🦢 休眠" : "🦢 Lv.\(snapshot?.level ?? 1) · \(Int(snapshot?.streak ?? 0) / 60)m"
        statusChanged?(title)
    }

    private struct ScenesEnvelope: Codable {
        var activeSceneID: UUID?
        var scenes: [PostureScene]
    }

    private func loadScenes() {
        guard FileManager.default.fileExists(atPath: scenesFile.path) else { return }
        do {
            let data = try Data(contentsOf: scenesFile)
            let envelope = try JSONDecoder().decode(ScenesEnvelope.self, from: data)
            scenes = envelope.scenes
            if let activeID = envelope.activeSceneID, let scene = scenes.first(where: { $0.id == activeID }) {
                applySceneState(scene)
            } else if let first = scenes.first {
                applySceneState(first)
            }
        } catch {
            scenesLoadFailed = true
            storageNotice = "无法读取场景档案（scenes.json），已暂停写入以保留原文件。"
        }
    }

    private func persistScenes() throws {
        guard !scenesLoadFailed else { throw CocoaError(.fileWriteNoPermission) }
        let dir = scenesFile.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let envelope = ScenesEnvelope(activeSceneID: activeSceneID, scenes: scenes)
        let data = try JSONEncoder().encode(envelope)
        try data.write(to: scenesFile, options: .atomic)
    }

    private func applySceneState(_ scene: PostureScene) {
        activeSceneID = scene.id
        deskLayout = scene.layout
        baseline = scene.primaryBaseline
        secondaryBaseline = scene.secondaryBaseline
        baselineSnapshot = baseline
        frontBaselineSnapshot = scene.frontBaseline
        machine.reset()
        if let primary = baseline, let data = try? JSONEncoder().encode(primary) {
            defaults.set(data, forKey: "baseline")
        }
    }

    func selectScene(_ scene: PostureScene) {
        cancelCalibration()
        applySceneState(scene)
        do {
            try persistScenes()
            notice = "已切换场景「\(scene.name)」"
        } catch {
            storageNotice = "切换已生效，但场景档案暂未写入磁盘。"
        }
    }

    func deleteScene(_ id: UUID) {
        cancelCalibration()
        let backup = scenes
        let prevActive = activeSceneID
        scenes.removeAll { $0.id == id }
        if activeSceneID == id {
            if let next = scenes.first {
                applySceneState(next)
            } else {
                activeSceneID = nil
                baseline = nil; secondaryBaseline = nil
                baselineSnapshot = nil; frontBaselineSnapshot = nil
            }
        }
        do {
            try persistScenes()
        } catch {
            scenes = backup
            if let prevActive, let restored = scenes.first(where: { $0.id == prevActive }) { applySceneState(restored) }
            storageNotice = "删除场景写入失败，已恢复原列表。"
        }
    }

    func saveDraftSceneAndComplete() {
        let trimmed = draftSceneName.trimmingCharacters(in: .whitespacesAndNewlines)
        let name = trimmed.isEmpty ? (deskLayout == .sideDisplay ? "外接大屏工位" : "MacBook 正对工位") : trimmed
        let work = draftWorkBaseline ?? baseline
        let front = draftFrontBaseline ?? frontBaselineSnapshot

        // Distinguish editing an existing scene (by ID) vs creating a new scene (never silently overwrite duplicate names).
        if let editID = editingSceneID, let idx = scenes.firstIndex(where: { $0.id == editID }) {
            if scenes.contains(where: { $0.id != editID && $0.name == name }) {
                notice = "已有同名场景「\(name)」，请换一个名称后再保存。"
                return
            }
            let backup = scenes[idx]
            let updated = PostureScene(id: editID, name: name, layout: deskLayout, frontBaseline: front, workBaseline: work, createdAt: backup.createdAt)
            scenes[idx] = updated
            do {
                try persistScenes()
                applySceneState(updated)
                editingSceneID = nil
                onboardingCompleted = true
                panels?.movePetToControlScreen()
                notice = "已更新场景「\(name)」，大鹅继续巡逻！"
            } catch {
                scenes[idx] = backup
                storageNotice = "场景保存失败，请检查磁盘空间与权限。"
            }
        } else {
            if scenes.contains(where: { $0.name == name }) {
                notice = "已有同名场景「\(name)」，请修改名称避免覆盖旧工位。"
                return
            }
            let created = PostureScene(name: name, layout: deskLayout, frontBaseline: front, workBaseline: work)
            scenes.append(created)
            do {
                try persistScenes()
                applySceneState(created)
                editingSceneID = nil
                onboardingCompleted = true
                panels?.movePetToControlScreen()
                notice = "已保存场景「\(name)」，大鹅开始巡逻！"
            } catch {
                scenes.removeAll { $0.id == created.id }
                storageNotice = "场景保存失败，请检查磁盘空间与权限。"
            }
        }
    }

    func calibrate() {
        if deskLayout == .sideDisplay {
            startGuidedCalibration(target: .work, delaySeconds: 3)
        } else {
            beginCalibration(window: 1.5, target: .front)
        }
    }

    func calibrateFrontStep() {
        beginCalibration(window: 1.5, target: .front)
    }

    func calibrateWorkStep(delaySeconds: Int = 3) {
        startGuidedCalibration(target: .work, delaySeconds: delaySeconds)
    }

    func startGuidedCalibration(target: CalibrationTarget = .work, delaySeconds: Int = 3) {
        guard gate() == nil else { notice = "请先开启摄像头（如正在电池休眠请点继续使用），再进行校准。"; return }
        guard !calibrating, countdownSeconds == 0 else { return }
        calibrationID += 1
        let id = calibrationID
        calibratingTarget = target
        countdownSeconds = delaySeconds
        notice = target == .front
            ? "请正脸看向摄像头并挺直坐好…"
            : "请自然转向你平时工作的主显示屏并坐直…"
        func tick(_ remaining: Int) {
            guard self.calibrationID == id else { return }
            if remaining <= 0 {
                self.countdownSeconds = 0
                self.beginCalibration(window: 1.5, target: target)
                return
            }
            self.countdownSeconds = remaining
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
                guard let self, self.calibrationID == id else { return }
                tick(remaining - 1)
            }
        }
        tick(delaySeconds)
    }

    func completeOnboarding() {
        if draftFrontBaseline != nil || draftWorkBaseline != nil {
            saveDraftSceneAndComplete()
        } else {
            onboardingCompleted = true
            panels?.movePetToControlScreen()
        }
    }

    func reopenOnboarding(newScene: Bool = false) {
        cancelCalibration()
        onboardingStep = 1
        if newScene {
            editingSceneID = nil
            draftFrontBaseline = nil
            draftWorkBaseline = nil
            draftSceneName = deskLayout == .sideDisplay ? "外接大屏工位 \(scenes.count + 1)" : "正对镜头工位 \(scenes.count + 1)"
        } else {
            editingSceneID = activeSceneID
            draftFrontBaseline = frontBaselineSnapshot
            draftWorkBaseline = baselineSnapshot
            if let current = scenes.first(where: { $0.id == activeSceneID }) {
                draftSceneName = current.name
            }
        }
        onboardingCompleted = false
    }

    func summonPetToCurrentScreen() {
        panels?.movePetToControlScreen()
    }

    private func beginCalibration(window: Double, target: CalibrationTarget = .work) {
        guard gate() == nil else { notice = "请先恢复摄像头，再挺直坐好进行校准。"; return }
        guard !calibrating else { return }
        dismissToast()
        machine.reset(); apply(PostureUpdate(.uncalibrated))
        calibratingTarget = target
        let boundSceneID = activeSceneID
        let stepLayout: DeskLayout = (target == .front) ? .facingCamera : deskLayout
        samples = []
        if let (frame, time) = lastSample, now - time < 1, frame.isCalibratable(for: stepLayout) { samples.append(frame) }
        calibrating = true
        notice = target == .front
            ? "第 1 步：正对摄像头保持挺直，正在锁人体比例尺…"
            : "第 2 步：保持正常看主屏的挺直姿势，正在锁工作基准…"
        camera.setRate(6)
        let id = calibrationID
        DispatchQueue.main.asyncAfter(deadline: .now() + window) { [weak self] in
            guard let self, self.calibrating, self.calibrationID == id, self.activeSceneID == boundSceneID else { return }
            let result = CalibrationMath.baseline(self.samples, layout: stepLayout)
            self.cancelCalibration()
            if let result {
                if target == .front {
                    self.draftFrontBaseline = result
                    self.frontBaselineSnapshot = result
                    if self.deskLayout == .facingCamera {
                        self.draftWorkBaseline = result
                        self.baseline = result
                        self.secondaryBaseline = nil
                        self.baselineSnapshot = result
                    } else if self.baseline == nil {
                        self.baseline = result
                        self.baselineSnapshot = result
                    } else {
                        self.secondaryBaseline = result
                    }
                    self.notice = self.deskLayout == .sideDisplay
                        ? "✅ 第 1 步正脸比例尺已锁定！现在点第 2 步，转向外接大屏再定一下。"
                        : "✅ 已锁定正对摄像头基准！"
                } else {
                    self.draftWorkBaseline = result
                    self.baseline = result
                    self.secondaryBaseline = self.draftFrontBaseline ?? self.frontBaselineSnapshot
                    self.baselineSnapshot = result
                    self.notice = "✅ 第 2 步正常看屏基准已锁定！可以起个名字保存场景。"
                }
                if let primary = self.baseline, let data = try? JSONEncoder().encode(primary) {
                    self.defaults.set(data, forKey: "baseline")
                }
                if self.onboardingCompleted, let boundSceneID,
                   let idx = self.scenes.firstIndex(where: { $0.id == boundSceneID }) {
                    self.scenes[idx].layout = self.deskLayout
                    if target == .front { self.scenes[idx].frontBaseline = result }
                    if target == .work || self.deskLayout == .facingCamera { self.scenes[idx].workBaseline = result }
                    do { try self.persistScenes() } catch { self.storageNotice = "校准已应用，但场景档案暂未写入磁盘。" }
                }
                if self.audible { self.audio.effect("parry") }
            } else {
                self.notice = target == .front
                    ? "没能看清双眼，请正脸面对摄像头再试一次。"
                    : "画面中未稳定识别到人脸，请确保摄像头能拍到你的侧脸后重试。"
            }
        }
    }

    private func cancelCalibration() {
        calibrationID += 1; calibrating = false; countdownSeconds = 0; samples.removeAll()
        camera.setRate(state.sampleRate)
    }
    func toggleEyes() { closed.toggle(); defaults.set(closed, forKey: "closed"); reconcile() }
    func toggleTruce() {
        truceUntil = truceUntil == nil ? Date().addingTimeInterval(1800) : nil
        defaults.set(truceUntil, forKey: "truceUntil"); reconcile()
    }
    func resumeBattery() { batteryOverride = true; reconcile() }
    func retry() { camera.resetConfiguration(); failed = false; reconcile() }
    func openPacks() { NSWorkspace.shared.open(audio.packs) }
    func simulate() { showCrit(.slouch, demo: true) }
    func toggleControlPanel() { panels?.toggleControlPanel() }
    func setControlPanelVisible(_ visible: Bool) { camera.setPreviewBoost(visible) }

    private func showCrit(_ cause: CritiqueReason, demo: Bool) {
        toastID += 1
        reason = cause; simulated = demo; shakenAt = Date()
        subtitle = audio.feedback("crit", audible: audible)
        panels?.showCritique(intensity: alertIntensity)
        if demo {
            let id = toastID
            DispatchQueue.main.asyncAfter(deadline: .now() + 8) { [weak self] in
                if self?.toastID == id { self?.dismissToast() }
            }
        }
    }
    func dismissToast() { toastID += 1; simulated = false; panels?.hideCritique() }
    func correct() { dismissToast(); calibrate() }
    private func save() {
        lastSave = Date()
        do { try stats?.save() } catch { storageNotice = "积分暂未保存，请检查磁盘空间与文件夹权限。" }
    }
    func stop() {
        onlineTimer?.invalidate(); onlineTimer = nil
        generation += 1; camera.stopSynchronously(generation: generation)
        guardService.stop(); hotkeys.stop(); audio.stop(); save()
    }
}
