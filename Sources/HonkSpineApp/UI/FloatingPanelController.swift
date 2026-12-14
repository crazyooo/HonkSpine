import SwiftUI
import HonkSpineCore

private final class MenuActionBox: NSObject {
    let handler: () -> Void
    init(_ handler: @escaping () -> Void) { self.handler = handler }
    @objc func run() { handler() }
}

private class PassivePanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
    init(size: NSSize) {
        super.init(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        isOpaque = false; backgroundColor = .clear; level = .floating
        hidesOnDeactivate = false; isReleasedWhenClosed = false; ignoresMouseEvents = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
    }
}
private final class PetPanel: PassivePanel {}
private final class ToastPanel: PassivePanel {}
private final class FullScreenAlertPanel: NSPanel {
    var onEscape: (() -> Void)?
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.screenSaverWindow)))
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        ignoresMouseEvents = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
    }
    override func cancelOperation(_ sender: Any?) { onEscape?() }
}
private final class PetHost: NSHostingView<DesktopPetView> {
    var onToggleControl: (() -> Void)?
    var onDoubleClick: (() -> Void)?
    var onPetRubbed: (() -> Void)?
    var onRightMenu: ((NSEvent, NSView) -> Void)?
    private var tracking: NSTrackingArea?
    private var lastHoverPoint: NSPoint?
    private var hoverTravel: CGFloat = 0
    private var lastRubAt = Date.distantPast

    required init(rootView: DesktopPetView) { super.init(rootView: rootView) }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: bounds,
                                  options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        tracking = area
    }

    override func mouseMoved(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        if let prev = lastHoverPoint {
            let step = hypot(pt.x - prev.x, pt.y - prev.y)
            if step < 40 { hoverTravel += step }
            if hoverTravel >= 140 && Date().timeIntervalSince(lastRubAt) >= 4.0 {
                hoverTravel = 0
                lastRubAt = Date()
                onPetRubbed?()
            }
        }
        lastHoverPoint = pt
    }

    override func mouseExited(with event: NSEvent) {
        lastHoverPoint = nil
        hoverTravel = 0
    }

    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 {
            onDoubleClick?()
            return
        }
        guard let window else { return }
        let startLocation = NSEvent.mouseLocation
        let startOrigin = window.frame.origin
        var dragged = false
        while let next = window.nextEvent(matching: [.leftMouseDragged, .leftMouseUp]) {
            let current = NSEvent.mouseLocation
            let dx = current.x - startLocation.x
            let dy = current.y - startLocation.y
            if next.type == .leftMouseDragged {
                if !dragged && hypot(dx, dy) >= 4 { dragged = true }
                if dragged {
                    window.setFrameOrigin(NSPoint(x: startOrigin.x + dx, y: startOrigin.y + dy))
                }
            } else if next.type == .leftMouseUp {
                if !dragged { onToggleControl?() }
                break
            }
        }
    }

    override func rightMouseDown(with event: NSEvent) {
        onRightMenu?(event, self)
    }
}
private final class ToastHost: NSHostingView<CritiqueToastView> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}
private final class FullScreenAlertHost: NSHostingView<FullScreenCritiqueView> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}
final class FloatingPanelController: NSObject, NSWindowDelegate {
    private let pet = PetPanel(size: NSSize(width: 210, height: 164))
    private let toast = ToastPanel(size: NSSize(width: 286, height: 138))
    private var fullScreenAlerts: [FullScreenAlertPanel] = []
    private let control: NSWindow
    private weak var model: AppCoordinator?
    private var placedControlOnce = false
    private var hapticTimer: Timer?
    private var hapticCount = 0
    private var previousFrontApp: NSRunningApplication?

    init(model: AppCoordinator) {
        self.model = model
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 810, height: 664),
                              styleMask: [.titled, .closable, .miniaturizable],
                              backing: .buffered, defer: false)
        window.title = "大鹅督察 · 脊柱指挥台"
        window.titlebarAppearsTransparent = true
        window.appearance = NSAppearance(named: .darkAqua)
        window.backgroundColor = NSColor(calibratedRed: 0.06, green: 0.08, blue: 0.11, alpha: 1)
        window.isReleasedWhenClosed = false
        window.isMovableByWindowBackground = true
        window.collectionBehavior = [.moveToActiveSpace]
        window.contentView = NSHostingView(rootView: MenuBarPopoverView(model: model))
        self.control = window
        super.init()
        control.delegate = self
        pet.hasShadow = false; pet.isMovableByWindowBackground = false
        let petHost = PetHost(rootView: DesktopPetView(model: model))
        petHost.onToggleControl = { [weak self] in self?.toggleControlPanel() }
        petHost.onDoubleClick = { [weak model] in model?.pokeGooseReaction() }
        petHost.onPetRubbed = { [weak model] in model?.petLoveReaction() }
        petHost.onRightMenu = { [weak self] event, view in self?.showPetContextMenu(event: event, in: view) }
        pet.contentView = petHost
        toast.contentView = ToastHost(rootView: CritiqueToastView(model: model))
        let visible = NSScreen.main?.visibleFrame ?? .zero
        var position = NSPoint(x: visible.maxX - pet.frame.width - 24, y: visible.minY + 24)
        if let saved = UserDefaults.standard.string(forKey: "petOrigin") {
            let p = NSPointFromString(saved)
            if NSScreen.screens.contains(where: { $0.visibleFrame.contains(NSRect(origin: p, size: pet.frame.size)) }) { position = p }
        }
        pet.setFrameOrigin(position)
        model.petCenterOnScreen = CGPoint(x: pet.frame.midX, y: pet.frame.midY)
        pet.delegate = self
    }
    private func showPetContextMenu(event: NSEvent, in view: NSView) {
        let menu = NSMenu()
        menu.addItem(makeItem("打开 / 收起指挥台") { [weak self] in self?.toggleControlPanel() })
        menu.addItem(makeItem("晒战报…") { [weak self] in
            self?.showControlPanel()
            self?.model?.showDailyReport()
        })
        menu.addItem(makeItem("邀朋友 / 加入好友房…") { [weak self] in
            self?.showControlPanel()
            self?.model?.showFriends()
        })
        menu.addItem(makeItem("🧘 做 15 秒颈椎操 (+100 XP)") { [weak self] in
            self?.showControlPanel()
            self?.model?.startStretchGame()
        })
        menu.addItem(makeItem("💖 摸摸大鹅") { [weak self] in self?.model?.petLoveReaction() })
        menu.addItem(makeItem("📣 试听暴击") { [weak self] in self?.model?.simulate() })
        menu.addItem(.separator())
        menu.addItem(makeItem(model?.truceUntil == nil ? "☕ 休战 30 分钟" : "▶️ 恢复巡逻") { [weak self] in self?.model?.toggleTruce() })
        menu.addItem(makeItem(model?.closed == true ? "👀 睁眼开摄像头" : "🙈 闭眼灭绿灯") { [weak self] in self?.model?.toggleEyes() })
        menu.addItem(.separator())
        menu.addItem(makeItem("退出大鹅督察") { NSApp.terminate(nil) })
        NSMenu.popUpContextMenu(menu, with: event, for: view)
    }
    private func makeItem(_ title: String, handler: @escaping () -> Void) -> NSMenuItem {
        let box = MenuActionBox(handler)
        let item = NSMenuItem(title: title, action: #selector(MenuActionBox.run), keyEquivalent: "")
        item.target = box
        item.representedObject = box
        return item
    }
    func showPet() { pet.orderFrontRegardless() }
    func movePetToControlScreen() {
        let targetScreen = control.screen ?? activeMouseScreen() ?? NSScreen.main
        guard let visible = targetScreen?.visibleFrame else { return }
        let p = NSPoint(x: visible.maxX - pet.frame.width - 24, y: visible.minY + 24)
        pet.setFrameOrigin(p)
        model?.petCenterOnScreen = CGPoint(x: pet.frame.midX, y: pet.frame.midY)
        UserDefaults.standard.set(NSStringFromPoint(p), forKey: "petOrigin")
        pet.orderFrontRegardless()
    }
    private func activeMouseScreen() -> NSScreen? {
        let mouse = NSEvent.mouseLocation
        return NSScreen.screens.first(where: { NSMouseInRect(mouse, $0.frame, false) })
    }
    func showControlPanel() {
        if !placedControlOnce {
            placeControlPanel()
            placedControlOnce = true
        }
        model?.refreshLaunchAtLoginStatus()
        model?.setControlPanelVisible(true)
        if control.isMiniaturized { control.deminiaturize(nil) }
        control.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
    func toggleControlPanel() {
        if control.isVisible {
            control.orderOut(nil)
            model?.setControlPanelVisible(false)
        } else {
            showControlPanel()
        }
    }
    func windowWillClose(_ notification: Notification) {
        if (notification.object as? NSWindow) === control {
            model?.setControlPanelVisible(false)
        }
    }
    func windowDidMove(_ notification: Notification) {
        guard (notification.object as? NSWindow) === pet else { return }
        model?.petCenterOnScreen = CGPoint(x: pet.frame.midX, y: pet.frame.midY)
        UserDefaults.standard.set(NSStringFromPoint(pet.frame.origin), forKey: "petOrigin")
        if toast.isVisible { placeToast() }
    }
    private func placeControlPanel() {
        let bounds = (pet.screen ?? NSScreen.main)?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1280, height: 800)
        let width: CGFloat = min(810, bounds.width - 40)
        let height: CGFloat = min(664, bounds.height - 40)
        let x = bounds.midX - width / 2
        let y = bounds.midY - height / 2
        control.setFrame(NSRect(x: x, y: y, width: width, height: height), display: true)
    }
    private func placeToast() {
        let bounds = (pet.screen ?? NSScreen.main)?.visibleFrame ?? pet.frame
        let x = max(bounds.minX, min(pet.frame.midX - toast.frame.width / 2, bounds.maxX - toast.frame.width))
        let above = pet.frame.maxY + 4
        let y = above + toast.frame.height <= bounds.maxY ? above : max(bounds.minY, pet.frame.minY - toast.frame.height)
        toast.setFrameOrigin(NSPoint(x: x, y: y))
    }
    private func triggerHapticBurst() {
        hapticTimer?.invalidate()
        hapticCount = 0
        NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .now)
        let timer = Timer(timeInterval: 0.14, repeats: true) { [weak self] t in
            guard let self else { t.invalidate(); return }
            self.hapticCount += 1
            NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now)
            if self.hapticCount >= 7 { t.invalidate(); self.hapticTimer = nil }
        }
        RunLoop.main.add(timer, forMode: .common)
        hapticTimer = timer
    }
    func showCritique(intensity: AlertIntensity) {
        hideCritique()
        triggerHapticBurst()
        switch intensity {
        case .fullscreen:
            guard let model else { return }
            let front = NSWorkspace.shared.frontmostApplication
            if front?.bundleIdentifier != Bundle.main.bundleIdentifier {
                previousFrontApp = front
            }
            let activeScreen = activeMouseScreen() ?? control.screen ?? NSScreen.main ?? pet.screen ?? NSScreen.screens.first
            let screens = NSScreen.screens.isEmpty ? [activeScreen].compactMap { $0 } : NSScreen.screens
            var keyPanel: FullScreenAlertPanel?
            for screen in screens {
                let panel = FullScreenAlertPanel()
                panel.contentView = FullScreenAlertHost(rootView: FullScreenCritiqueView(model: model))
                panel.onEscape = { [weak model] in model?.dismissToast() }
                panel.setFrame(screen.frame, display: true)
                panel.orderFrontRegardless()
                if screen == activeScreen { keyPanel = panel }
                fullScreenAlerts.append(panel)
            }
            if let primary = keyPanel ?? fullScreenAlerts.first {
                primary.makeKeyAndOrderFront(nil)
                NSApp.activate(ignoringOtherApps: true)
            }
        case .corner:
            placeToast()
            toast.orderFrontRegardless()
        }
    }
    func hideCritique() {
        hapticTimer?.invalidate()
        hapticTimer = nil
        let hadFullScreen = !fullScreenAlerts.isEmpty
        toast.orderOut(nil)
        for panel in fullScreenAlerts { panel.orderOut(nil) }
        fullScreenAlerts.removeAll()
        if hadFullScreen, let prev = previousFrontApp {
            previousFrontApp = nil
            prev.activate()
        }
    }
}
