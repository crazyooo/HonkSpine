import AVFoundation
import AppKit
import HonkSpineCore

final class AppCoordinator: ObservableObject {
    @Published private(set) var state: PostureState = .uncalibrated
    @Published private(set) var snapshot: GameSnapshot?
    @Published private(set) var geometry: Geometry?
    @Published private(set) var overlay: VisionOverlay?
    @Published private(set) var baselineSnapshot: CalibrationBaseline?
    @Published private(set) var cameraRunning = false
    @Published private(set) var headphonesReady = false
    @Published private(set) var luma = 0.0
    @Published private(set) var idle = 0.0
    @Published private(set) var notice = ""
    @Published private(set) var storageNotice = ""
    @Published private(set) var calibrating = false
    @Published private(set) var countdownSeconds = 0
    @Published private(set) var shakenAt = Date.distantPast
    @Published private(set) var recoveredAt = Date.distantPast
    @Published private(set) var reason = CritiqueReason.slouch
    @Published private(set) var subtitle = ""
    @Published private(set) var simulated = false
    @Published private(set) var truceUntil: Date?
    @Published private(set) var closed = false
    @Published var onboardingCompleted: Bool { didSet { defaults.set(onboardingCompleted, forKey: "onboardingCompleted") } }
    @Published var onboardingStep = 1
    @Published var deskLayout: DeskLayout { didSet { defaults.set(deskLayout.rawValue, forKey: "deskLayout"); machine.reset() } }
    @Published var sensitivity: Sensitivity { didSet { defaults.set(sensitivity.rawValue, forKey: "sensitivity"); machine.reset() } }
    @Published var audioPolicy: AudioPolicy { didSet { defaults.set(audioPolicy.rawValue, forKey: "audio"); if !audible { audio.stop() } } }
    @Published var alertIntensity: AlertIntensity { didSet { defaults.set(alertIntensity.rawValue, forKey: "alertIntensity") } }
    @Published var batterySleep: Bool { didSet { defaults.set(batterySleep, forKey: "battery"); reconcile() } }
    @Published var debugExpanded = false
    var previewSession: AVCaptureSession { camera.previewSession }
    var statusChanged: ((String) -> Void)?
    private let defaults = UserDefaults.standard
    private let camera = CameraCaptureService(), guardService = SystemGuardService(), hotkeys = GlobalHotKeyManager()
    private let audio: SoundFeedbackPlayer
    private var stats: GameStatsStore?
    private var machine = PostureStateMachine(), baseline: CalibrationBaseline?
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
        audio = SoundFeedbackPlayer(root: root)
        onboardingCompleted = defaults.bool(forKey: "onboardingCompleted")
        deskLayout = DeskLayout(rawValue: defaults.string(forKey: "deskLayout") ?? "") ?? .facingCamera
        sensitivity = Sensitivity(rawValue: defaults.string(forKey: "sensitivity") ?? "") ?? .balanced
        audioPolicy = AudioPolicy(rawValue: defaults.string(forKey: "audio") ?? "") ?? .headphonesOnly
        alertIntensity = AlertIntensity(rawValue: defaults.string(forKey: "alertIntensity") ?? "") ?? .fullscreen
        batterySleep = defaults.object(forKey: "battery") as? Bool ?? true
        closed = defaults.bool(forKey: "closed")
        truceUntil = defaults.object(forKey: "truceUntil") as? Date
        if let data = defaults.data(forKey: "baseline") {
            baseline = try? JSONDecoder().decode(CalibrationBaseline.self, from: data)
            baselineSnapshot = baseline
        }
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
        } else if idle >= 120 && state != .idlePaused {
            machine.reset(); apply(PostureUpdate(.idlePaused))
        } else if idle >= 30 && [.critical, .warning, .grace].contains(state) {
            machine.reset(); apply(PostureUpdate(.idleGrace))
        } else if let last = lastSample?.1 ?? startedAt, now - last > 12 {
            failed = true; notice = "尚未收到摄像头画面，请检查权限与连接后重试。"; reconcile(); return
        }
        if !audible && audio.active { audio.stop() }
        if Date().timeIntervalSince(lastSave) >= 10 { save() }
    }

    private func receive(_ frame: PostureMetrics) {
        lastSample = (frame, now); luma = frame.lumaMean
        if calibrating {
            if frame.isCalibratable(for: deskLayout) { samples.append(frame) } else { samples.removeAll() }
            return
        }
        let update = machine.step(at: now, metrics: frame, baseline: baseline, sensitivity: sensitivity,
                                  idleSeconds: idle, layout: deskLayout)
        geometry = machine.geometry
        apply(update)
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
        case .recovered:
            dismissToast()
            _ = audio.feedback("praise", audible: audible)
            recoveredAt = Date()
        case nil: break
        }
        if let level = snapshot?.level, let oldLevel, level > oldLevel, audible { audio.effect("levelup") }
        let title = state.sleeping ? "🦢 休眠" : "🦢 Lv.\(snapshot?.level ?? 1) · \(Int(snapshot?.streak ?? 0) / 60)m"
        statusChanged?(title)
    }

    func calibrate() { beginCalibration(window: 1.5) }

    func startGuidedCalibration(delaySeconds: Int = 3) {
        guard gate() == nil else { notice = "请先开启摄像头（如正在电池休眠请点继续使用），再进行校准。"; return }
        guard !calibrating, countdownSeconds == 0 else { return }
        calibrationID += 1
        let id = calibrationID
        countdownSeconds = delaySeconds
        notice = deskLayout == .sideDisplay
            ? "请自然看向你平时工作的主显示屏并坐直…"
            : "请挺直坐好并看向摄像头…"
        func tick(_ remaining: Int) {
            guard self.calibrationID == id else { return }
            if remaining <= 0 {
                self.countdownSeconds = 0
                self.beginCalibration(window: 1.5)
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
        onboardingCompleted = true
        panels?.movePetToControlScreen()
    }

    func reopenOnboarding() {
        onboardingStep = 1
        onboardingCompleted = false
    }

    func summonPetToCurrentScreen() {
        panels?.movePetToControlScreen()
    }

    private func beginCalibration(window: Double) {
        guard gate() == nil else { notice = "请先恢复摄像头，再挺直坐好进行校准。"; return }
        guard !calibrating else { return }
        dismissToast()
        machine.reset(); apply(PostureUpdate(.uncalibrated))
        samples = []
        if let (frame, time) = lastSample, now - time < 1, frame.isCalibratable(for: deskLayout) { samples.append(frame) }
        calibrating = true
        notice = deskLayout == .sideDisplay ? "保持看主显示屏的挺直姿势，正在锁定…" : "请挺直坐好，目视摄像头…"
        camera.setRate(6)
        let id = calibrationID
        DispatchQueue.main.asyncAfter(deadline: .now() + window) { [weak self] in
            guard let self, self.calibrating, self.calibrationID == id else { return }
            let result = CalibrationMath.baseline(self.samples, layout: self.deskLayout)
            self.cancelCalibration()
            if let result, let data = try? JSONEncoder().encode(result) {
                self.baseline = result; self.baselineSnapshot = result
                self.defaults.set(data, forKey: "baseline")
                self.notice = self.deskLayout == .sideDisplay
                    ? "已锁定外接大屏坐姿基准！以后保持看主屏挺直即可。"
                    : "已锁定标准坐姿！绿线就是你的护颈基准。"
                if self.audible { self.audio.effect("parry") }
            } else {
                self.notice = self.deskLayout == .sideDisplay
                    ? "画面中未稳定识别到人脸，请微调摄像头角度确保拍到你的侧脸后重试。"
                    : "没能看清双眼，请面向摄像头，再校准一次。"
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
