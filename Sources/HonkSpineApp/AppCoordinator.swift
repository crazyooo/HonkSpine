import AVFoundation
import AppKit
import ServiceManagement
import HonkSpineCore

enum CalibrationTarget { case front, work }
enum ConsolePage: String, CaseIterable {
    case today = "今日", desk = "工位", ranking = "排行", settings = "设置"
}
enum PetMoodBubble { case none, love, annoyed, parry, bribed, stretch }
extension StretchStage {
    var prompt: String {
        switch self {
        case .idle: return ""
        case .tiltFirst: return "动作 1/3：头向任意一侧歪一下，保持 1 秒"
        case .tiltSecond: return "动作 2/3：很好！现在向反方向歪一下，保持 1 秒"
        case .lookUp: return "动作 3/3：下巴微抬看上方，舒展颈椎"
        case .relax: return "动作到位！慢慢回正，放松肩膀。"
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
    var holdingUpright: Bool { machine.isRecovering }
    @Published private(set) var shakenAt = Date.distantPast
    @Published private(set) var recoveredAt = Date.distantPast
    @Published private(set) var parryAt = Date.distantPast
    @Published private(set) var petBubbleKind: PetMoodBubble = .none
    @Published private(set) var petBubbleText = ""
    @Published private(set) var petBubbleAt = Date.distantPast
    @Published private var exercise: StretchExercise?
    var stretchStage: StretchStage { exercise?.stage ?? .idle }
    var stretchHoldProgress: Double { exercise?.progress ?? 0 }
    var stretchSeconds: Int { min(15, Int(exercise?.elapsed ?? 0)) }
    @Published var petCenterOnScreen = CGPoint(x: 1200, y: 120)
    @Published private(set) var reason = CritiqueReason.slouch
    @Published private(set) var subtitle = ""
    @Published private(set) var previewStarted: Date?
    @Published private(set) var reminderVisible = false
    @Published private(set) var reminderError = ""
    @Published private(set) var confirmingBreak = false
    var simulated: Bool { previewStarted != nil }
    @Published private(set) var truceUntil: Date?
    @Published private(set) var closed = false
    @Published var onboardingCompleted: Bool { didSet { defaults.set(onboardingCompleted, forKey: "onboardingCompleted") } }
    @Published var onboardingStep = 1
    @Published var deskLayout: DeskLayout { didSet { defaults.set(deskLayout.rawValue, forKey: "deskLayout"); machine.reset() } }
    @Published private var draftLayout: DeskLayout?
    var setupLayout: DeskLayout { draftLayout ?? deskLayout }
    @Published var scenes: [PostureScene] = []
    @Published var activeSceneID: UUID?
    @Published var draftSceneName = "外接大屏工位"
    @Published private(set) var draftFrontBaseline: CalibrationBaseline?
    @Published private(set) var draftWorkBaseline: CalibrationBaseline?
    @Published var sensitivity: Sensitivity { didSet { defaults.set(sensitivity.rawValue, forKey: "sensitivity"); machine.reset() } }
    @Published var audioPolicy: AudioPolicy { didSet { defaults.set(audioPolicy.rawValue, forKey: "audio"); if !audible { audio.stop() } } }
    @Published var alertIntensity: AlertIntensity { didSet { defaults.set(alertIntensity.rawValue, forKey: "alertIntensity") } }
    @Published var vividReminders: Bool { didSet { defaults.set(vividReminders, forKey: "vividReminders") } }
    @Published var batterySleep: Bool { didSet { defaults.set(batterySleep, forKey: "battery"); reconcile() } }
    @Published var launchAtLogin = false
    @Published private(set) var launchAtLoginNeedsApproval = false
    @Published var page = ConsolePage.today
    @Published var leaderboardOnlineTab = false
    @Published var sharing: ShareDestination?
    lazy var lobby = OnlineLobby(
        legacyID: stats?.userUUID.uuidString ?? fallbackUserUUID, defaults: defaults,
        sample: { [weak self] day in
            guard let self, let snap = self.stats?.onlineSnapshot(for: day) else { return nil }
            return (snap, self.mappedOnlineStatus())
        },
        onPoke: { [weak self] message in
            guard let self else { return }
            self.shakenAt = Date()
            self.showPetBubble(.annoyed, "📣 \(message)")
            if self.audible { self.audio.effect("honk") }
        },
        onCopy: { text in
            NSPasteboard.general.clearContents()
            return NSPasteboard.general.setString(text, forType: .string)
        }
    )
    @Published var debugExpanded = false
    var previewSession: AVCaptureSession { camera.previewSession }
    var statusChanged: ((String) -> Void)?
    private let defaults: UserDefaults
    private let scenesFile: URL
    private let fallbackUserUUID: String
    private let camera = CameraCaptureService(), guardService = SystemGuardService(), hotkeys = GlobalHotKeyManager()
    private let audio: SoundFeedbackPlayer
    private var onlineTimer: Timer?
    private var stats: GameStatsStore?
    private var machine = PostureStateMachine(), baseline: CalibrationBaseline?, secondaryBaseline: CalibrationBaseline?
    private var stretchStarted = 0.0
    private var lastStretchInviteAt = Date.distantPast
    private var editingSceneID: UUID?
    private var scenesLoadFailed = false
    private var panels: FloatingPanelController?
    private var generation = 0, wanted: Bool?, batteryOverride = false, failed = false
    private var calibrationID = 0, samples: [PostureMetrics] = []
    private var lastSample: (PostureMetrics, Double)?, lastSave = Date.distantPast
    private var startedAt: Double?
    private(set) var toastID = 0
    private var now: Double { ProcessInfo.processInfo.systemUptime }
    var audible: Bool {
        !guardService.otherAudio && !guardService.meeting && !guardService.screenUnavailable &&
        (audioPolicy == .always || (audioPolicy == .headphonesOnly && guardService.headphones))
    }

    init(defaults: UserDefaults = .standard, dataRoot: URL? = nil) {
        self.defaults = defaults
        let root = dataRoot ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("HonkSpine")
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
        vividReminders = defaults.object(forKey: "vividReminders") as? Bool ?? true
        batterySleep = defaults.object(forKey: "battery") as? Bool ?? false
        leaderboardOnlineTab = defaults.bool(forKey: "onlineEnabled")
        if dataRoot == nil { refreshLaunchAtLoginStatus() }
        closed = defaults.bool(forKey: "closed")
        if closed { state = .eyesClosed }
        truceUntil = defaults.object(forKey: "truceUntil") as? Date
        loadScenes()
        if !scenes.isEmpty && !scenesLoadFailed { onboardingCompleted = true }
        if !onboardingCompleted { page = .desk }
        if baseline == nil, let data = defaults.data(forKey: "baseline") {
            baseline = try? JSONDecoder().decode(CalibrationBaseline.self, from: data)
            baselineSnapshot = baseline
        }
        // A new player can explore and preview before requesting camera access.
        // Existing players keep their previous setting, including legacy profiles.
        if defaults.object(forKey: "closed") == nil && baseline == nil && scenes.isEmpty &&
            defaults.object(forKey: "onlineEnabled") == nil && !FileManager.default.fileExists(atPath: root.appendingPathComponent("stats.json").path) {
            closed = true
            state = .eyesClosed
            defaults.set(true, forKey: "closed")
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
            self?.lobby.sync()
        }
        RunLoop.main.add(syncTimer, forMode: .common)
        self.onlineTimer = syncTimer
        lobby.sync()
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
            if !enable { cameraRunning = false; cancelStretchGame() }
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
            let layoutForStep: DeskLayout = (calibratingTarget == .front) ? .facingCamera : setupLayout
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
        let time = now
        guard time - stretchStarted <= 60 else {
            cancelStretchGame()
            showPetBubble(.stretch, "先歇一歇，随时可以重新开始。")
            return
        }
        let old = stretchStage
        let completed = exercise?.observe(at: time, hasFace: frame.reliableFace,
                                          rollDelta: frame.rollDeg - (baseline?.rollDeg ?? 0),
                                          lift: frame.faceMidY - (baseline?.faceMidY ?? 0.55))
        guard completed == true else {
            if stretchStage != old && audible { audio.effect("parry") }
            return
        }
        do {
            let date = Date()
            let awarded = try stats?.claimStretchReward(100, cooldown: 1800, at: date) ?? false
            snapshot = stats?.snapshot(at: date)
            showPetBubble(.stretch, awarded ? "颈椎操通关！+100 XP 🎁" : "舒展完成！冷却中本次不重复加分")
        } catch {
            storageNotice = "颈椎操奖励写入失败，请检查磁盘与文件权限。"
        }
        if audible { audio.effect("levelup") }
        camera.setRate(state.sampleRate)
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.5) { [weak self] in
            if self?.stretchStage == .completed { self?.exercise = nil }
        }
    }

    func startStretchGame() {
        guard cameraRunning, gate() == nil else { notice = "请先开启摄像头再做颈椎操。"; return }
        guard !calibrating && countdownSeconds == 0 else { notice = "等坐姿校准结束后再做操吧。"; return }
        page = .today
        dismissToast()
        machine.reset()
        exercise = StretchExercise()
        stretchStarted = now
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

    func showDailyReport() {
        let date = Date()
        guard let snap = stats?.snapshot(at: date) else {
            notice = "暂时无法读取积分，未生成战报。"
            return
        }
        let origin = lobby.settings.origin ?? .official
        let board = LeaderboardEngine.todayBoard(playerXP: snap.todayXP, playerLevel: snap.level, at: date)
        let text = LeaderboardEngine.dailyReportText(snapshot: snap, board: board, date: date, origin: origin)
        sharing = .poster(.daily(DailyCard(snapshot: snap, date: date, origin: origin)), text)
    }

    func showFriends() {
        sharing = .friends
    }

    func openInvitation(_ url: URL) {
        panels?.showControlPanel()
        lobby.prefill(url)
        showFriends()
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

    func openWebLeaderboard() {
        guard let origin = lobby.settings.origin else {
            notice = "请先填写正确的联机地址。"
            return
        }
        let roomURL = lobby.scope == "room" ? lobby.currentRoom?.link : nil
        if let url = URL(string: roomURL ?? origin.value + "/#leaderboard") {
            NSWorkspace.shared.open(url)
        }
    }

    func cancelStretchGame() {
        guard exercise != nil else { return }
        exercise = nil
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

    func cancelBreakPurchase() { confirmingBreak = false }

    func bribeGoose() {
        guard reminderVisible, !simulated else { return }
        guard confirmingBreak else {
            guard (snapshot?.totalXP ?? 0) >= 10 else { return }
            confirmingBreak = true
            return
        }
        confirmingBreak = false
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
                snapshot = stats?.snapshot(at: date)
                reminderError = "可用积分不足 10 XP"
            }
        } catch {
            reminderError = "积分未扣除，请重试"
            storageNotice = "扣减 XP 写入失败，已取消本次贿赂。"
        }
    }

    private func showPetBubble(_ kind: PetMoodBubble, _ text: String) {
        petBubbleKind = kind
        petBubbleText = text
        petBubbleAt = Date()
    }

    func apply(_ update: PostureUpdate) {
        let previous = state, oldLevel = snapshot?.level, oldBest = snapshot?.longestStreak
        state = update.state
        let date = Date()
        stats?.record(update, at: date)
        snapshot = stats?.snapshot(at: date)
        if !simulated && update.state != .critical && previous == .critical { dismissToast() }
        if update.state != previous { camera.setRate(update.state.sampleRate) }
        switch update.event {
        case .critique(let reason): showCrit(reason, demo: false)
        case .perfectParry:
            if !simulated { dismissToast() }
            parryAt = Date()
            recoveredAt = Date()
            showPetBubble(.parry, "✨ PERFECT PARRY · 极限招架！")
            if audible { audio.effect("parry") }
        case .recovered:
            if !simulated { dismissToast() }
            _ = audio.feedback("praise", audible: audible)
            recoveredAt = Date()
            showPetBubble(.love, "已挺直 · 保住连击！")
        case nil: break
        }
        if let level = snapshot?.level, let oldLevel, level > oldLevel, audible { audio.effect("levelup") }
        if update.state == .good, let oldBest, let best = snapshot?.longestStreak, best > oldBest,
           DailyBadge(seconds: best) != DailyBadge(seconds: oldBest) {
            showPetBubble(.love, "今日解锁「\(DailyBadge(seconds: best).title)」！")
        }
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

    private func persistScenes(active: UUID? = nil) throws {
        guard !scenesLoadFailed else { throw CocoaError(.fileWriteNoPermission) }
        let dir = scenesFile.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let envelope = ScenesEnvelope(activeSceneID: active ?? activeSceneID, scenes: scenes)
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
        let name = trimmed.isEmpty ? (setupLayout == .sideDisplay ? "外接大屏工位" : "MacBook 正对工位") : trimmed
        guard let front = draftFrontBaseline, setupLayout == .facingCamera || draftWorkBaseline != nil,
              !calibrating && countdownSeconds == 0 else {
            notice = "请先完成这个工位的坐姿采集。"
            return
        }
        let work = setupLayout == .facingCamera ? front : draftWorkBaseline

        // Distinguish editing an existing scene (by ID) vs creating a new scene (never silently overwrite duplicate names).
        if let editID = editingSceneID, let idx = scenes.firstIndex(where: { $0.id == editID }) {
            if scenes.contains(where: { $0.id != editID && $0.name == name }) {
                notice = "已有同名场景「\(name)」，请换一个名称后再保存。"
                return
            }
            let backup = scenes[idx]
            let updated = PostureScene(id: editID, name: name, layout: setupLayout, frontBaseline: front, workBaseline: work, createdAt: backup.createdAt)
            scenes[idx] = updated
            do {
                try persistScenes(active: updated.id)
                applySceneState(updated)
                draftLayout = nil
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
            let created = PostureScene(name: name, layout: setupLayout, frontBaseline: front, workBaseline: work)
            scenes.append(created)
            do {
                try persistScenes(active: created.id)
                applySceneState(created)
                draftLayout = nil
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
        guard !calibrating, countdownSeconds == 0 else { return }
        if !onboardingCompleted {
            page = .desk
            onboardingStep = 3
            if draftFrontBaseline == nil || setupLayout == .facingCamera {
                calibrateFrontStep()
                return
            }
        }
        if setupLayout == .sideDisplay {
            startGuidedCalibration(target: .work, delaySeconds: 3)
        } else {
            beginCalibration(window: 1.5, target: .front)
        }
    }

    func calibrateFrontStep() {
        guard countdownSeconds == 0 else { return }
        beginCalibration(window: 1.5, target: .front)
    }

    func calibrateWorkStep(delaySeconds: Int = 3) {
        guard onboardingCompleted || draftFrontBaseline != nil else { return }
        startGuidedCalibration(target: .work, delaySeconds: delaySeconds)
    }

    func startGuidedCalibration(target: CalibrationTarget = .work, delaySeconds: Int = 3) {
        guard gate() == nil else { notice = "请先开启摄像头（如正在电池休眠请点继续使用），再进行校准。"; return }
        guard !calibrating, countdownSeconds == 0 else { return }
        cancelStretchGame()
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

    func skipOnboarding() {
        cancelCalibration()
        editingSceneID = nil
        draftLayout = nil
        draftFrontBaseline = nil
        draftWorkBaseline = nil
        notice = ""
        onboardingCompleted = true
        page = .today
    }

    func chooseLayout(_ layout: DeskLayout) {
        guard layout != setupLayout else { return }
        cancelCalibration()
        draftLayout = layout
        draftWorkBaseline = nil
        draftFrontBaseline = nil
        if draftSceneName == "外接大屏工位" || draftSceneName == "MacBook 正对工位" {
            draftSceneName = layout == .sideDisplay ? "外接大屏工位" : "MacBook 正对工位"
        }
    }

    func reopenOnboarding(newScene: Bool = false) {
        cancelCalibration()
        page = .desk
        draftLayout = nil
        notice = ""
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
        cancelStretchGame()
        dismissToast()
        machine.reset(); apply(PostureUpdate(.uncalibrated))
        calibratingTarget = target
        let boundSceneID = activeSceneID
        let stepLayout: DeskLayout = (target == .front) ? .facingCamera : setupLayout
        samples = []
        if let (frame, time) = lastSample, now - time < 1, frame.isCalibratable(for: stepLayout) { samples.append(frame) }
        calibrating = true
        notice = target == .front
            ? "看向摄像头，自然坐直约 1.5 秒…"
            : "看着主屏，保持坐直约 1.5 秒…"
        camera.setRate(6)
        let id = calibrationID
        DispatchQueue.main.asyncAfter(deadline: .now() + window) { [weak self] in
            guard let self, self.calibrating, self.calibrationID == id, self.activeSceneID == boundSceneID else { return }
            let result = CalibrationMath.baseline(self.samples, layout: stepLayout)
            self.cancelCalibration()
            guard let result else {
                self.notice = target == .front
                    ? "没能看清双眼，请正脸面对摄像头再试一次。"
                    : "请确保摄像头能拍到你的侧脸，再试一次。"
                return
            }
            self.applyCalibration(result, target: target)
        }
    }

    func applyCalibration(_ result: CalibrationBaseline, target: CalibrationTarget) {
        if !onboardingCompleted {
            // Keep the current workstation live until the user saves this draft.
            if target == .front {
                draftFrontBaseline = result
                if setupLayout == .facingCamera { draftWorkBaseline = result }
            } else {
                draftWorkBaseline = result
            }
            notice = setupLayout == .sideDisplay && draftWorkBaseline == nil
                ? "已记住正脸。接下来转向平时看的屏幕。"
                : "坐姿已采集，点「保存工位」后生效。"
        } else {
            if target == .front { frontBaselineSnapshot = result }
            if target == .work || deskLayout == .facingCamera || baseline == nil {
                baseline = result
                baselineSnapshot = result
            }
            secondaryBaseline = deskLayout == .sideDisplay ? frontBaselineSnapshot : nil
            notice = "已更新当前坐姿基准。"
            if let primary = baseline, let data = try? JSONEncoder().encode(primary) {
                defaults.set(data, forKey: "baseline")
            }
            if let index = scenes.firstIndex(where: { $0.id == activeSceneID }) {
                scenes[index].layout = deskLayout
                if target == .front { scenes[index].frontBaseline = result }
                if target == .work || deskLayout == .facingCamera { scenes[index].workBaseline = result }
                do { try persistScenes() } catch { storageNotice = "校准已应用，但工位暂未保存。" }
            }
        }
        if audible { audio.effect("parry") }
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
    func simulate() {
        showCrit(.slouch, demo: true)
    }
    func toggleControlPanel() { panels?.toggleControlPanel() }
    func setControlPanelVisible(_ visible: Bool) { camera.setPreviewBoost(visible) }

    func showCrit(_ cause: CritiqueReason, demo: Bool) {
        guard !demo || !reminderVisible else { return }
        toastID += 1
        reminderVisible = true
        confirmingBreak = false
        reminderError = ""
        reason = cause
        previewStarted = demo ? Date() : nil
        if !demo {
            shakenAt = Date()
            subtitle = audio.feedback("crit", audible: audible)
        }
        panels?.showCritique(intensity: alertIntensity)
        if demo {
            let id = toastID
            DispatchQueue.main.asyncAfter(deadline: .now() + 7.5) { [weak self] in
                if self?.toastID == id { self?.dismissToast() }
            }
        }
    }
    func dismissToast() {
        toastID += 1
        panels?.hideCritique()
        reminderVisible = false
        confirmingBreak = false
        previewStarted = nil
    }
    func truceFromReminder() {
        guard reminderVisible, !simulated else { return }
        dismissToast()
        if truceUntil == nil { toggleTruce() }
    }
    func correct() {
        guard reminderVisible, !simulated else { return }
        dismissToast()
        panels?.showControlPanel()
        page = .desk
        // The last frame is likely the very posture we just flagged. Wait for
        // an explicit, upright sample before replacing a saved baseline.
        notice = "自然坐直后，再点校准。原来的工位会保留到采集成功。"
    }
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
