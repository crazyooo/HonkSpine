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
    override var mouseDownCanMoveWindow: Bool { true }
    override func mouseDown(with event: NSEvent) { window?.performDrag(with: event) }
}
private final class ToastHost: NSHostingView<CritiqueToastView> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}
final class FloatingPanelController: NSObject, NSWindowDelegate {
    private let pet = PetPanel(size: NSSize(width: 184, height: 146))
    private let toast = ToastPanel(size: NSSize(width: 258, height: 126))
    init(model: AppCoordinator) {
        super.init()
        pet.hasShadow = false; pet.isMovableByWindowBackground = true
        pet.contentView = PetHost(rootView: DesktopPetView(model: model))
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
    func windowDidMove(_ notification: Notification) {
        UserDefaults.standard.set(NSStringFromPoint(pet.frame.origin), forKey: "petOrigin")
        if toast.isVisible { placeToast() }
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
