import Darwin
import SwiftUI

@main
struct HonkSpineApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    var body: some Scene { Settings { EmptyView() } }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    private let coordinator = AppCoordinator()
    private var item: NSStatusItem?
    private var lockFD: Int32 = -1
    private var pendingInvitation: URL?

    private func acquireSingleInstanceLock() -> Bool {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("HonkSpine")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let path = dir.appendingPathComponent(".app.lock").path
        let fd = open(path, O_CREAT | O_RDWR, 0o644)
        guard fd >= 0 else { return true }
        if flock(fd, LOCK_EX | LOCK_NB) != 0 {
            close(fd)
            return false
        }
        lockFD = fd
        return true
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard acquireSingleInstanceLock() else {
            NSApp.terminate(nil)
            return
        }
        NSApp.setActivationPolicy(.accessory)
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item?.button?.title = "🦢"
        item?.button?.target = self
        item?.button?.action = #selector(toggle)
        coordinator.statusChanged = { [weak self] in self?.item?.button?.title = $0 }
        coordinator.start()
        if let url = pendingInvitation {
            pendingInvitation = nil
            DispatchQueue.main.async { [weak self] in self?.coordinator.openInvitation(url) }
        }
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        guard urls.count == 1, let url = urls.first, url.scheme?.lowercased() == "honkspine" else { return }
        if item == nil { pendingInvitation = url }
        else { coordinator.openInvitation(url) }
    }
    @objc private func toggle() {
        coordinator.toggleControlPanel()
    }
    func applicationWillTerminate(_ notification: Notification) {
        guard lockFD >= 0 else { return }
        coordinator.stop()
        flock(lockFD, LOCK_UN)
        close(lockFD)
        lockFD = -1
    }
}
