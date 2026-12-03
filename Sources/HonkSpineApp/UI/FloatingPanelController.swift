import SwiftUI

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
private final class PetHost: NSHostingView<DesktopPetView> {
    var onToggleControl: (() -> Void)?
    required init(rootView: DesktopPetView) { super.init(rootView: rootView) }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) {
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
        onToggleControl?()
    }
}
private final class ToastHost: NSHostingView<CritiqueToastView> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}
final class FloatingPanelController: NSObject, NSWindowDelegate {
    private let pet = PetPanel(size: NSSize(width: 184, height: 146))
    private let toast = ToastPanel(size: NSSize(width: 258, height: 126))
    private let control: NSPanel
    init(model: AppCoordinator) {
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 356, height: 520),
                            styleMask: [.titled, .closable, .utilityWindow, .nonactivatingPanel],
                            backing: .buffered, defer: false)
        panel.title = "大鹅督察 · 控制面板"
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.contentView = NSHostingView(rootView: MenuBarPopoverView(model: model))
        self.control = panel
        super.init()
        pet.hasShadow = false; pet.isMovableByWindowBackground = false
        let petHost = PetHost(rootView: DesktopPetView(model: model))
        petHost.onToggleControl = { [weak self] in self?.toggleControlPanel() }
        pet.contentView = petHost
        toast.contentView = ToastHost(rootView: CritiqueToastView(model: model))
        let visible = NSScreen.main?.visibleFrame ?? .zero
        var position = NSPoint(x: visible.maxX - pet.frame.width - 24, y: visible.minY + 24)
        if let saved = UserDefaults.standard.string(forKey: "petOrigin") {
            let p = NSPointFromString(saved)
            if NSScreen.screens.contains(where: { $0.visibleFrame.contains(NSRect(origin: p, size: pet.frame.size)) }) { position = p }
        }
        pet.setFrameOrigin(position)
        pet.delegate = self
    }
    func showPet() { pet.orderFrontRegardless() }
    func showControlPanel() {
        placeControlPanel()
        control.orderFrontRegardless()
    }
    func toggleControlPanel() {
        if control.isVisible {
            control.orderOut(nil)
        } else {
            showControlPanel()
        }
    }
    func windowDidMove(_ notification: Notification) {
        UserDefaults.standard.set(NSStringFromPoint(pet.frame.origin), forKey: "petOrigin")
        if toast.isVisible { placeToast() }
    }
    private func placeControlPanel() {
        let bounds = (pet.screen ?? NSScreen.main)?.visibleFrame ?? pet.frame
        let size = control.contentView?.fittingSize ?? control.frame.size
        let panelWidth = max(356, size.width)
        let panelHeight = min(bounds.height - 40, max(440, size.height + 28))
        let x = max(bounds.minX + 12, min(pet.frame.maxX - panelWidth, bounds.maxX - panelWidth - 16))
        let above = pet.frame.maxY + 12
        let y = above + panelHeight <= bounds.maxY ? above : max(bounds.minY + 16, bounds.maxY - panelHeight - 24)
        control.setFrame(NSRect(x: x, y: y, width: panelWidth, height: panelHeight), display: true)
    }
    private func placeToast() {
        let bounds = (pet.screen ?? NSScreen.main)?.visibleFrame ?? pet.frame
        let x = max(bounds.minX, min(pet.frame.midX - toast.frame.width / 2, bounds.maxX - toast.frame.width))
        let above = pet.frame.maxY + 4
        let y = above + toast.frame.height <= bounds.maxY ? above : max(bounds.minY, pet.frame.minY - toast.frame.height)
        toast.setFrameOrigin(NSPoint(x: x, y: y))
    }
    func showToast() { placeToast(); toast.orderFrontRegardless() }
    func hideToast() { toast.orderOut(nil) }
}
