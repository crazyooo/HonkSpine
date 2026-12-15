// Run with ./scripts/verify-macos-share.sh. No camera, Keychain, real
// clipboard, player data, public servers or credentials are accessed.
import SwiftUI
import HonkSpineCore
import Vision

private final class VolatilePreferences: UserDefaults {
    private var values: [String: Any] = [:]
    override func object(forKey key: String) -> Any? { values[key] }
    override func string(forKey key: String) -> String? { values[key] as? String }
    override func bool(forKey key: String) -> Bool { values[key] as? Bool ?? false }
    override func dictionary(forKey key: String) -> [String: Any]? { values[key] as? [String: Any] }
    override func set(_ value: Any?, forKey key: String) { values[key] = value }
    override func set(_ value: Bool, forKey key: String) { values[key] = value }
    override func removeObject(forKey key: String) { values.removeValue(forKey: key) }
}

@main
struct VerifyMacShare {
    @MainActor static func main() async throws {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        let args = CommandLine.arguments.dropFirst().compactMap(UInt16.init)
        guard args.count == 2 else { fatalError("Use scripts/verify-macos-share.sh") }
        let mascot = NSImage(contentsOfFile: "server/web/goose.png")
        let room = RoomInvitation(code: "GOOSE-TEST", origin: .official)!
        try verify(.room(room), name: "invite", mascot: mascot)
        let examples = [(0, 0, 0, 0), (55, 302, 2, 0), (628, 1024, 3, 1), (999_999, 86_400, 99_999, 99_999)]
        for (xp, best, parries, critiques) in examples {
            let snapshot = GameSnapshot(totalXP: xp, level: 4, todayXP: xp, longestStreak: best,
                                        critiques: critiques, perfectParries: parries, streak: 0,
                                        deltaVsYesterdayAtSameTime: nil)
            let card = DailyCard(snapshot: snapshot, date: Date())
            try verify(.daily(card), name: "report-\(xp)", mascot: mascot)
        }
        try await verifyViews(room)
        try verifyWorkstations()
        verifyMigration()
        try await verifyLobby(args.map { "http://127.0.0.1:\($0)" })
    }

    @MainActor static func verifyWorkstations() throws {
        let root = URL(fileURLWithPath: ".build/share-check/" + UUID().uuidString, isDirectory: true)
        let prefs = VolatilePreferences()
        prefs.set("muted", forKey: "audio")
        let model = AppCoordinator(defaults: prefs, dataRoot: root)
        precondition(model.closed && !model.cameraRunning && model.page == .desk)
        func frame(_ y: Double) -> CalibrationBaseline {
            CalibrationMath.baseline([PostureMetrics(eyeCenterY: y, ipd: 0.1, faceMidY: y - 0.1,
                                                    faceHeight: 0.35, rollDeg: 0, yawDeg: 0)])!
        }
        let first = frame(0.61), front = frame(0.64), second = frame(0.74)
        model.chooseLayout(.facingCamera)
        model.applyCalibration(first, target: .front)
        model.draftSceneName = "书房"
        model.saveDraftSceneAndComplete()
        precondition(model.scenes.count == 1 && model.baselineSnapshot == first)
        model.reopenOnboarding(newScene: true)
        model.chooseLayout(.sideDisplay)
        model.applyCalibration(front, target: .front)
        model.saveDraftSceneAndComplete()
        precondition(model.scenes.count == 1 && model.baselineSnapshot == first && !model.onboardingCompleted)
        model.applyCalibration(second, target: .work)
        model.skipOnboarding()
        precondition(model.deskLayout == .facingCamera && model.baselineSnapshot == first)
        precondition(model.draftWorkBaseline == nil && model.scenes.count == 1)
        model.reopenOnboarding(newScene: true)
        model.chooseLayout(.sideDisplay)
        model.applyCalibration(front, target: .front)
        model.applyCalibration(second, target: .work)
        model.draftSceneName = "书房"
        model.saveDraftSceneAndComplete()
        precondition(model.scenes.count == 1 && !model.onboardingCompleted)
        model.draftSceneName = "外接屏"
        model.saveDraftSceneAndComplete()
        precondition(model.scenes.count == 2)
        prefs.set(false, forKey: "closed")
        let restored = AppCoordinator(defaults: prefs, dataRoot: root)
        precondition(restored.activeSceneID == model.scenes.last?.id && restored.baselineSnapshot == second)
        precondition(restored.frontBaselineSnapshot == front && !restored.closed && !restored.cameraRunning)
        print("✓ workstation drafts, cancel, duplicate names, active selection across restart and camera preference")
    }

    @MainActor static func verifyMigration() {
        let old = VolatilePreferences()
        let personal = HonkOrigin("https://friends.example")!
        let original = UUID().uuidString
        let secret = UUID().uuidString
        old.set(personal.value + "/", forKey: "onlineServerURL")
        old.set(true, forKey: "onlineEnabled")
        old.set("GOOSE-TEST", forKey: "onlineRoomCode")
        old.set(secret, forKey: "onlineAuthToken")
        let lobby = OnlineLobby(legacyID: original, defaults: old, sample: { _ in nil },
                                onPoke: { _ in }, onCopy: { _ in false })
        precondition(lobby.playerID == original && lobby.code == "GOOSE-TEST")
        old.set(HonkOrigin.official.value, forKey: "onlineServerURL")
        let scoped = AccountScope(defaults: old)
        precondition(scoped.owner == personal)
        precondition(scoped.legacyCredential(for: .official) == nil)
        precondition(scoped.legacyCredential(for: personal) == secret)
        precondition(HonkOrigin.official.playerID(original, preserving: scoped.owner) != original)
        old.removeObject(forKey: "onlineAuthToken")
        precondition(AccountScope(defaults: old).owner == personal)
        let unknown = VolatilePreferences()
        unknown.set(secret, forKey: "onlineAuthToken")
        unknown.set("https://friends.example/path", forKey: "onlineServerURL")
        precondition(AccountScope(defaults: unknown).owner == nil)
        unknown.set(HonkOrigin.official.value, forKey: "onlineServerURL")
        precondition(AccountScope(defaults: unknown).legacyCredential(for: .official) == nil)
        let implicit = VolatilePreferences()
        implicit.set(secret, forKey: "onlineAuthToken")
        implicit.set(true, forKey: "onlineEnabled")
        precondition(AccountScope(defaults: implicit).legacyCredential(for: .official) == secret)
        print("✓ v0.3 migration binds both legacy ID and credential to one confirmed origin")
    }

    @MainActor static func verify(_ card: PosterContent, name: String, mascot: NSImage?) throws {
        guard let image = DailyPoster.render(card, mascot: mascot),
              image.width == 1080, image.height == 1440,
              let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
        else { fatalError("战报生成失败") }
        let file = URL(fileURLWithPath: ".build/preview-\(name).png")
        try png.write(to: file, options: .atomic)
        let request = VNDetectBarcodesRequest()
        request.symbologies = [.qr]
        try VNImageRequestHandler(url: file).perform([request])
        guard request.results?.first?.payloadStringValue == card.link else { fatalError("二维码读取失败") }
        print("✓ \(file.lastPathComponent) · 1080 × 1440 · QR")
    }

    @MainActor static func verifyViews(_ room: RoomInvitation) async throws {
        // Exercise the same SwiftUI views as the shipping app. We deliberately
        // never call start() or show a window, so camera and hotkeys stay off.
        let root = URL(fileURLWithPath: ".build/share-check/" + UUID().uuidString, isDirectory: true)
        precondition(LiveEyedGooseCanvas.ready)
        try await capture(VStack {
            HStack {
                LiveEyedGooseCanvas(pupilOffset: CGSize(width: -4, height: -2), tiltDegrees: -5)
                LiveEyedGooseCanvas(smiling: true, tiltDegrees: 5)
                LiveEyedGooseCanvas(warning: true, tiltDegrees: -9)
                LiveEyedGooseCanvas(angry: true, phase: 0.05)
            }
            HStack {
                LiveEyedGooseCanvas(sleeping: true)
                LiveEyedGooseCanvas(sunglasses: true)
                LiveEyedGooseCanvas(sunglasses: true, crown: true, tiltDegrees: 5)
                LiveEyedGooseCanvas(sunglasses: true, crown: true, halo: true, tiltDegrees: -5)
            }
        }.frame(width: 720, height: 360).background(GooseInk.paper), name: "pet")
        let prefs = VolatilePreferences()
        prefs.set(true, forKey: "closed")
        prefs.set("工位小鹅", forKey: "onlineNickname")
        let seed = try GameStatsStore(file: root.appendingPathComponent("stats.json"))
        let now = Date()
        for i in 0...160 {
            seed.record(PostureUpdate(.good), at: now.addingTimeInterval(Double(i - 160) * 6))
        }
        seed.awardBonusXP(468, at: now)
        try seed.save()
        let model = AppCoordinator(defaults: prefs, dataRoot: root)
        precondition(!model.cameraRunning && model.closed && !model.lobby.enabled)
        precondition(model.vividReminders && model.alertIntensity == .fullscreen)
        precondition(!ReminderFeedback.preview(elapsed: 4.49).holding)
        precondition(ReminderFeedback.preview(elapsed: 4.5) == ReminderFeedback(holding: true, seconds: 0))
        precondition(ReminderFeedback.preview(elapsed: 5.5).seconds == 1)
        precondition(ReminderFeedback.preview(elapsed: 6.5).complete)
        precondition(ReminderLayout(screen: CGSize(width: 2560, height: 1440), vivid: true).width == 1280)
        precondition(ReminderLayout(screen: CGSize(width: 2560, height: 1440), vivid: false).width == 570)
        model.vividReminders = false
        model.alertIntensity = .corner
        let restored = AppCoordinator(defaults: prefs, dataRoot: root)
        precondition(!restored.vividReminders && restored.alertIntensity == .corner)
        restored.simulate()
        try await capture(CritiqueToastView(model: restored), name: "quiet-corner")
        restored.dismissToast()
        model.vividReminders = true
        model.alertIntensity = .fullscreen
        for step in 1...3 {
            model.onboardingStep = step
            try await capture(MenuBarPopoverView(model: model).frame(width: 960, height: 704), name: "setup-\(step)")
        }
        model.onboardingCompleted = true
        model.page = .today
        try await capture(MenuBarPopoverView(model: model).frame(width: 960, height: 704), name: "dashboard")
        try await capture(MenuBarPopoverView(model: model).frame(width: 716, height: 590), name: "compact")
        for page in [ConsolePage.ranking, .desk, .settings] {
            model.page = page
            try await capture(MenuBarPopoverView(model: model).frame(width: 960, height: 704), name: "\(page)")
        }
        let beforeXP = model.snapshot?.totalXP
        let beforeSound = model.audioPolicy
        model.simulate()
        guard let began = model.previewStarted else { fatalError("Missing reminder preview") }
        model.simulate()
        model.bribeGoose()
        model.correct()
        model.truceFromReminder()
        precondition(model.simulated && model.reminderVisible && model.previewStarted == began)
        precondition(model.audioPolicy == beforeSound && model.shakenAt == .distantPast && model.subtitle.isEmpty)
        precondition(model.snapshot?.totalXP == beforeXP && model.truceUntil == nil && !model.calibrating)
        precondition(!model.cameraRunning && model.closed && !model.lobby.enabled && model.page == .settings)
        try await capture(FullScreenCritiqueView(model: model).frame(width: 920, height: 600), name: "preview")
        try await capture(CritiqueToastView(model: model), name: "corner-preview")
        // Let this one run to the end, then verify the real auto-close timer.
        try await Task.sleep(for: .seconds(max(0, 5.1 - Date().timeIntervalSince(began))))
        try await capture(FullScreenCritiqueView(model: model).frame(width: 920, height: 600), name: "holding")
        try await Task.sleep(for: .seconds(max(0, 7.7 - Date().timeIntervalSince(began))))
        precondition(!model.simulated && !model.reminderVisible)
        precondition(model.closed && !model.cameraRunning && model.snapshot?.totalXP == beforeXP)
        print("✓ preview isolation · no camera, sound, calibration, XP or truce")
        model.audioPolicy = .muted
        model.simulate()
        let activePreview = model.previewStarted
        model.apply(PostureUpdate(.warning))
        model.apply(PostureUpdate(.good, .perfectParry))
        model.apply(PostureUpdate(.good, .recovered))
        precondition(model.reminderVisible && model.simulated && model.previewStarted == activePreview)
        model.showCrit(.forward, demo: false)
        model.simulate()
        precondition(model.reason == .forward && !model.simulated && model.reminderVisible)
        try await capture(FullScreenCritiqueView(model: model).frame(width: 920, height: 600), name: "reminder")
        try await capture(CritiqueToastView(model: model), name: "corner")
        model.correct()
        precondition(model.page == .desk && !model.calibrating && model.countdownSeconds == 0)
        precondition(!model.reminderVisible && model.notice.contains("坐直后"))
        model.showCrit(.forward, demo: false)
        model.bribeGoose()
        precondition(model.confirmingBreak && model.snapshot?.totalXP == beforeXP)
        try await capture(CritiqueToastView(model: model), name: "corner-confirm")
        model.cancelBreakPurchase()
        precondition(!model.confirmingBreak && model.snapshot?.totalXP == beforeXP)
        model.bribeGoose()
        model.showCrit(.unevenShoulders, demo: false)
        precondition(!model.confirmingBreak)
        for (w, h) in [(610, 490), (1512, 982), (2560, 1440)] {
            try await capture(FullScreenCritiqueView(model: model).frame(width: CGFloat(w), height: CGFloat(h)),
                              name: "reminder-\(w)")
        }
        try await capture(CritiqueToastView(model: model), name: "corner-long")
        model.vividReminders = false
        try await capture(FullScreenCritiqueView(model: model).frame(width: 920, height: 600), name: "quiet-full")
        model.vividReminders = true
        model.bribeGoose()
        model.bribeGoose()
        model.bribeGoose()
        precondition(!model.reminderVisible && model.snapshot?.totalXP == (beforeXP ?? 0) - 10)
        precondition(model.truceUntil != nil && !model.cameraRunning)
        print("✓ real reminder priority · explicit purchase and exactly one charge")
        let lobby = model.lobby
        try await capture(FriendsSheet(lobby: lobby, showInvitation: { _ in }), name: "new-room")
        lobby.input = room.link
        try await capture(FriendsSheet(lobby: lobby, showInvitation: { _ in }), name: "incoming")
        prefs.set(true, forKey: "onlineEnabled")
        prefs.set(false, forKey: "onlineShareGlobal")
        prefs.set(room.code, forKey: "onlineRoomCode")
        let active = OnlineLobby(legacyID: UUID().uuidString, defaults: prefs,
                                 sample: { _ in nil }, onPoke: { _ in }, onCopy: { _ in false })
        try await capture(FriendsSheet(lobby: active, showInvitation: { _ in }), name: "room")
        try await capture(PosterSheet(content: .room(room), message: room.message, showFriends: {}), name: "poster")
    }

    @MainActor static func capture(_ content: some View, name: String) async throws {
        let view = NSHostingView(rootView: content.background(Color(red: 0.08, green: 0.10, blue: 0.12)))
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: view.fittingSize),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: .aqua)
        window.isReleasedWhenClosed = false
        window.contentView = view
        window.layoutIfNeeded()
        try await Task.sleep(for: .milliseconds(360))
        view.setFrameSize(view.fittingSize)
        view.layoutSubtreeIfNeeded()
        let rect = view.bounds
        guard let image = view.bitmapImageRepForCachingDisplay(in: rect) else { fatalError("无法渲染界面") }
        view.cacheDisplay(in: rect, to: image)
        let file = URL(fileURLWithPath: ".build/ui-\(name).png")
        try image.representation(using: .png, properties: [:])!.write(to: file, options: .atomic)
        print("✓ \(file.lastPathComponent) · offscreen · camera and networking off")
    }

    @MainActor static func verifyLobby(_ servers: [String]) async throws {
        var clipboard = ""
        func player(_ name: String) -> OnlineLobby {
            let defaults = VolatilePreferences()
            defaults.set(name, forKey: "onlineNickname")
            defaults.set(servers[0], forKey: "onlineServerURL")
            let snapshot = GameSnapshot(totalXP: 122, level: 1, todayXP: 122, longestStreak: 320,
                                        critiques: 0, perfectParries: 1, streak: 320, deltaVsYesterdayAtSameTime: nil)
            return OnlineLobby(legacyID: UUID().uuidString, defaults: defaults,
                               service: OnlineSyncService(credential: { _ in UUID().uuidString }),
                               sample: { day in precondition(day.offsetHours == -7); return (snapshot, "good") }, onPoke: { _ in },
                               onCopy: { clipboard = $0; return true })
        }
        func finished(_ lobby: OnlineLobby, failure: Bool = false) async throws {
            while lobby.busy { try await Task.sleep(for: .milliseconds(10)) }
            precondition(lobby.error.isEmpty != failure)
        }
        let host = player("host"), guest = player("guest")
        precondition(!host.enabled && !host.settings.shareGlobal)
        host.enterRoom(draft: host.settings, create: true)
        try await finished(host)
        precondition(host.enabled && host.code.hasPrefix("GOOSE-") && clipboard.contains(host.currentRoom!.link))
        let invite = clipboard
        guest.input = "https://other.example/#room=" + host.code
        guest.enterRoom(draft: guest.settings, create: false)
        precondition(!guest.enabled && !guest.busy && guest.settings.address == servers[0])
        guest.input = "NO-SUCH-ROOM"
        guest.enterRoom(draft: guest.settings, create: false)
        try await finished(guest, failure: true)
        precondition(!guest.enabled && guest.code.isEmpty)
        let parameter = servers[0].addingPercentEncoding(withAllowedCharacters: .alphanumerics)!
        guest.prefill(URL(string: "honkspine://join/\(host.code)?server=\(parameter)")!)
        precondition(!guest.enabled && !guest.busy && guest.invitation == host.currentRoom)
        guest.enterRoom(draft: guest.settings, create: false)
        guest.sync() // This timer tick must not overwrite a pending join.
        try await finished(guest)
        precondition(guest.enabled && guest.code == host.code && guest.playerCount == 2 && guest.finishers == 2)
        guest.changeBoard(scope: "global", period: "today")
        try await finished(guest)
        precondition(guest.entries.isEmpty)
        guest.changeBoard(scope: "room", period: "today")
        guest.changeBoard(scope: "room", period: "week")
        try await finished(guest)
        precondition(guest.entries.count == 2 && guest.period == "week")
        guest.leave()
        try await finished(guest)
        precondition(guest.code.isEmpty)
        guest.input = invite
        guest.enterRoom(draft: guest.settings, create: false)
        try await finished(guest)
        precondition(guest.currentRoom == host.currentRoom)
        var draft = guest.settings
        draft.address = servers[1]
        guest.configure(draft)
        try await finished(guest)
        precondition(guest.code.isEmpty)
        draft.address = servers[0]
        guest.configure(draft)
        try await finished(guest)
        precondition(guest.code == host.code)
        guest.disconnect()
        guest.sync()
        precondition(!guest.enabled && !guest.busy && guest.entries.isEmpty)
        print("✓ Room create, deep links, confirmation, scope, switching, leave and rejoin")
    }
}
