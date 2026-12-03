import AVFoundation
import AppKit
import HonkSpineCore

enum CalibrationTarget { case front, work }
enum PetMoodBubble { case none, love, annoyed, parry, bribed, stretch }
enum StretchStage: Int {
    case idle = 0, tiltLeft = 1, tiltRight = 2, lookUp = 3, completed = 4
    var prompt: String {
        switch self {
        case .idle: return ""
        case .tiltLeft: return "动作 1/3：头向左歪一下，保持 1 秒"
        case .tiltRight: return "动作 2/3：头向右歪一下，保持 1 秒"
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
    @Published var debugExpanded = false
    var previewSession: AVCaptureSession { camera.previewSession }
    var statusChanged: ((String) -> Void)?
    private let defaults = UserDefaults.standard
    private let scenesFile: URL
    private let camera = CameraCaptureService(), guardService = SystemGuardService(), hotkeys = GlobalHotKeyManager()
    private let audio: SoundFeedbackPlayer
    private var stats: GameStatsStore?
    private var machine = PostureStateMachine(), baseline: CalibrationBaseline?, secondaryBaseline: CalibrationBaseline?
    private var stretchHoldSince: Double?
    private var lastStretchRewardAt = Date.distantPast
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
        audio = SoundFeedbackPlayer(root: root)
        onboardingCompleted = defaults.bool(forKey: "onboardingCompleted")
        deskLayout = DeskLayout(rawValue: defaults.string(forKey: "deskLayout") ?? "") ?? .sideDisplay
        sensitivity = Sensitivity(rawValue: defaults.string(forKey: "sensitivity") ?? "") ?? .balanced
        audioPolicy = AudioPolicy(rawValue: defaults.string(forKey: "audio") ?? "") ?? .headphonesOnly
        alertIntensity = AlertIntensity(rawValue: defaults.string(forKey: "alertIntensity") ?? "") ?? .fullscreen
        batterySleep = defaults.object(forKey: "battery") as? Bool ?? false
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
            switch id { case 1: self?.beginCalibration(window: 1); case 2: self?.toggleTruce(); default: self?.toggleEyes() }
        }
        if !hotkeys.start() { notice = "部分快捷键已被占用，可使用菜单栏操作。" }
        guardService.ownAudioActive = { [weak self] in self?.audio.active ?? false }
        guardService.onChange = { [weak self] in self?.reconcile() }
        guardService.start()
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
        let matched: Bool
        switch stretchStage {
        case .tiltLeft: matched = rollDelta >= 9.0 || rollDelta <= -9.0 && false // Mirror-friendly: detect clear tilt one side
        case .tiltRight: matched = rollDelta <= -9.0
        case .lookUp: matched = frame.faceMidY >= baseY + 0.035
        default: matched = false
        }
        // In Vision coordinates, left/right head roll sign depends on mirroring; accept positive first, negative second.
        let passed: Bool
        switch stretchStage {
        case .tiltLeft: passed = rollDelta >= 9.0
        case .tiltRight: passed = rollDelta <= -9.0
        case .lookUp: passed = frame.faceMidY >= baseY + 0.032
        default: passed = false
        }
        _ = matched
        if passed {
            stretchHoldSince = stretchHoldSince ?? now
            let held = now - (stretchHoldSince ?? now)
            stretchHoldProgress = min(1.0, held / 1.1)
            if held >= 1.1 {
                stretchHoldSince = nil
                stretchHoldProgress = 0
                if stretchStage == .tiltLeft {
                    stretchStage = .tiltRight
                    if audible { audio.effect("parry") }
                } else if stretchStage == .tiltRight {
                    stretchStage = .lookUp
                    if audible { audio.effect("parry") }
                } else if stretchStage == .lookUp {
                    stretchStage = .completed
                    let cooledDown = Date().timeIntervalSince(lastStretchRewardAt) >= 1800
                    if cooledDown {
                        lastStretchRewardAt = Date()
                        stats?.awardBonusXP(100, at: Date())
                        snapshot = stats?.snapshot(at: Date())
                        save()
                        showPetBubble(.stretch, "颈椎操通关！+100 XP 🎁")
                    } else {
                        showPetBubble(.stretch, "舒展完成！脖子轻松多了～")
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
        stretchStage = .tiltLeft
        stretchHoldSince = nil
        stretchHoldProgress = 0
        camera.setRate(6)
        showPetBubble(.stretch, "跟我一起做 15 秒颈椎操！")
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
        if stats?.spendXP(10, at: date) == true {
            snapshot = stats?.snapshot(at: date)
            save()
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
        let title = state.sleeping ? "🦢 休眠" : "🦢 Lv.\(snapshot?.level ?? 1) · \(Int(snapshot?.streak ?? 0) / 60)m"
        statusChanged?(title)
    }

    private struct ScenesEnvelope: Codable {
        var activeSceneID: UUID?
        var scenes: [PostureScene]
    }

    private func loadScenes() {
        guard let data = try? Data(contentsOf: scenesFile),
              let envelope = try? JSONDecoder().decode(ScenesEnvelope.self, from: data) else { return }
        scenes = envelope.scenes
        if let activeID = envelope.activeSceneID, let scene = scenes.first(where: { $0.id == activeID }) {
            applySceneState(scene)
        } else if let first = scenes.first {
            applySceneState(first)
        }
    }

    private func persistScenes() {
        let dir = scenesFile.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let envelope = ScenesEnvelope(activeSceneID: activeSceneID, scenes: scenes)
        if let data = try? JSONEncoder().encode(envelope) {
            try? data.write(to: scenesFile, options: .atomic)
        }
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
        applySceneState(scene)
        persistScenes()
        notice = "已切换场景「\(scene.name)」"
    }

    func deleteScene(_ id: UUID) {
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
        persistScenes()
    }

    func saveDraftSceneAndComplete() {
        let trimmed = draftSceneName.trimmingCharacters(in: .whitespacesAndNewlines)
        let name = trimmed.isEmpty ? (deskLayout == .sideDisplay ? "外接大屏工位" : "MacBook 正对工位") : trimmed
        let work = draftWorkBaseline ?? baseline
        let front = draftFrontBaseline ?? frontBaselineSnapshot
        let scene = PostureScene(name: name, layout: deskLayout, frontBaseline: front, workBaseline: work)
        if let existingIdx = scenes.firstIndex(where: { $0.name == name }) {
            var updated = scene
            updated.id = scenes[existingIdx].id
            scenes[existingIdx] = updated
            applySceneState(updated)
        } else {
            scenes.append(scene)
            applySceneState(scene)
        }
        persistScenes()
        onboardingCompleted = true
        panels?.movePetToControlScreen()
        notice = "已保存场景「\(name)」，大鹅开始巡逻！"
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
        onboardingStep = 1
        if newScene {
            draftFrontBaseline = nil
            draftWorkBaseline = nil
            draftSceneName = deskLayout == .sideDisplay ? "外接大屏工位 \(scenes.count + 1)" : "正对镜头工位 \(scenes.count + 1)"
        } else {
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
            guard let self, self.calibrating, self.calibrationID == id else { return }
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
                if self.onboardingCompleted, let activeID = self.activeSceneID,
                   let idx = self.scenes.firstIndex(where: { $0.id == activeID }) {
                    self.scenes[idx].layout = self.deskLayout
                    if target == .front { self.scenes[idx].frontBaseline = result }
                    if target == .work || self.deskLayout == .facingCamera { self.scenes[idx].workBaseline = result }
                    self.persistScenes()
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
        generation += 1; camera.stopSynchronously(generation: generation)
        guardService.stop(); hotkeys.stop(); audio.stop(); save()
    }
}
