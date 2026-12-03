import AppKit
import CoreAudio
import IOKit
import IOKit.ps

final class SystemGuardService {
    private(set) var meeting = false, otherAudio = false, headphones = false, battery = false
    private var locked = false, sleeping = false
    var screenUnavailable: Bool { locked || sleeping }
    private(set) var idle = 0.0
    var onChange: (() -> Void)?
    var ownAudioActive: () -> Bool = { false }
    private var inputQuietSince: Double?
    private var observers: [(NotificationCenter, NSObjectProtocol)] = []
    private var registrations: [(AudioObjectID, AudioObjectPropertyAddress, AudioObjectPropertyListenerBlock)] = []
    private var trackedInputs: Set<AudioObjectID> = [], output: AudioObjectID = 0
    private var timer: Timer?
    private let system = AudioObjectID(kAudioObjectSystemObject)

    private func read(_ id: AudioObjectID, _ selector: AudioObjectPropertySelector,
                      scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> UInt32? {
        var address = AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
        var value: UInt32 = 0, size = UInt32(MemoryLayout<UInt32>.size)
        guard id != 0, AudioObjectGetPropertyData(id, &address, 0, nil, &size, &value) == noErr else { return nil }
        return value
    }

    private func readName(_ id: AudioObjectID) -> String {
        var address = AudioObjectPropertyAddress(mSelector: kAudioObjectPropertyName,
                                                 mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        var unmanaged: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard id != 0,
              AudioObjectGetPropertyData(id, &address, 0, nil, &size, &unmanaged) == noErr,
              let name = unmanaged?.takeRetainedValue() else { return "" }
        return name as String
    }

    private func allDevices() -> [AudioObjectID] {
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDevices,
                                                 mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr, size > 0 else { return [] }
        let count = Int(size) / MemoryLayout<AudioObjectID>.size
        var devices = Array(repeating: AudioObjectID(0), count: count)
        guard AudioObjectGetPropertyData(system, &address, 0, nil, &size, &devices) == noErr else { return [] }
        return devices
    }

    private func channelCount(_ id: AudioObjectID, scope: AudioObjectPropertyScope) -> Int {
        var address = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyStreamConfiguration,
                                                 mScope: scope,
                                                 mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        guard id != 0, AudioObjectGetPropertyDataSize(id, &address, 0, nil, &size) == noErr, size > 0 else { return 0 }
        let raw = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: MemoryLayout<AudioBufferList>.alignment)
        defer { raw.deallocate() }
        guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, raw) == noErr else { return 0 }
        let list = UnsafeMutableAudioBufferListPointer(raw.assumingMemoryBound(to: AudioBufferList.self))
        return list.reduce(0) { $0 + Int($1.mNumberChannels) }
    }

    private func hasActiveInputStream(_ id: AudioObjectID) -> Bool {
        var address = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyStreams,
                                                 mScope: kAudioObjectPropertyScopeInput,
                                                 mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        guard id != 0, AudioObjectGetPropertyDataSize(id, &address, 0, nil, &size) == noErr, size > 0 else { return false }
        let count = Int(size) / MemoryLayout<AudioStreamID>.size
        var streams = Array(repeating: AudioStreamID(0), count: count)
        guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, &streams) == noErr else { return false }
        return streams.contains { read($0, kAudioStreamPropertyIsActive) == 1 }
    }

    private func isInputRunning(_ id: AudioObjectID) -> Bool {
        guard channelCount(id, scope: kAudioObjectPropertyScopeInput) > 0 else { return false }
        guard read(id, kAudioDevicePropertyDeviceIsRunningSomewhere, scope: kAudioObjectPropertyScopeInput) == 1 else {
            return false
        }
        if channelCount(id, scope: kAudioObjectPropertyScopeOutput) > 0 {
            return hasActiveInputStream(id)
        }
        return true
    }

    private func isConfirmedHeadphones(_ id: AudioObjectID) -> Bool {
        guard id != 0 else { return false }
        if read(id, kAudioDevicePropertyDataSource, scope: kAudioObjectPropertyScopeOutput) == 0x6864706e {
            return true
        }
        let transport = read(id, kAudioDevicePropertyTransportType) ?? 0
        let name = readName(id).lowercased()
        let speakerTokens = ["speaker", "soundbar", "homepod", "pill", "hdmi", "display", "monitor", "projector", "tv", "音箱", "音响", "扬声器", "显示器"]
        if speakerTokens.contains(where: { name.contains($0) }) { return false }
        let headphoneTokens = ["airpods", "headphone", "headset", "earphone", "earbud", "buds", "beats studio", "beats solo", "beats fit", "beats flex", "powerbeats", "freebuds", "pods", "wh-", "wf-", "耳机"]
        switch transport {
        case kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE, kAudioDeviceTransportTypeUSB:
            return headphoneTokens.contains(where: { name.contains($0) })
        default:
            return false
        }
    }

    private func listen(_ id: AudioObjectID, _ selector: AudioObjectPropertySelector,
                        scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) {
        guard id != 0 else { return }
        var addr = AudioObjectPropertyAddress(mSelector: selector, mScope: scope,
                                              mElement: kAudioObjectPropertyElementMain)
        let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in self?.refresh() }
        if AudioObjectAddPropertyListenerBlock(id, &addr, .main, block) == noErr {
            registrations.append((id, addr, block))
        }
    }

    private func clearListeners() {
        for (id, address, block) in registrations {
            var address = address
            AudioObjectRemovePropertyListenerBlock(id, &address, .main, block)
        }
        registrations.removeAll()
    }

    func start() {
        let workspace = NSWorkspace.shared.notificationCenter
        let distributed = DistributedNotificationCenter.default()
        func observe(_ center: NotificationCenter, _ name: Notification.Name, _ change: @escaping () -> Void) {
            let token = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                change(); self?.refresh()
            }
            observers.append((center, token))
        }
        let info = CGSessionCopyCurrentDictionary() as? [String: Any]
        locked = info?["CGSSessionScreenIsLocked"] as? Bool ?? false
        observe(workspace, NSWorkspace.screensDidSleepNotification) { [weak self] in self?.sleeping = true }
        observe(workspace, NSWorkspace.screensDidWakeNotification) { [weak self] in self?.sleeping = false }
        observe(distributed, .init("com.apple.screenIsLocked")) { [weak self] in self?.locked = true }
        observe(distributed, .init("com.apple.screenIsUnlocked")) { [weak self] in self?.locked = false }
        refresh()
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in self?.refresh() }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func refresh() {
        let now = ProcessInfo.processInfo.systemUptime
        let inputDevices = Set(allDevices().filter { channelCount($0, scope: kAudioObjectPropertyScopeInput) > 0 })
        let newOutput = read(system, kAudioHardwarePropertyDefaultOutputDevice) ?? 0
        if registrations.isEmpty || trackedInputs != inputDevices || output != newOutput {
            clearListeners()
            trackedInputs = inputDevices; output = newOutput
            listen(system, kAudioHardwarePropertyDevices)
            listen(system, kAudioHardwarePropertyDefaultInputDevice)
            listen(system, kAudioHardwarePropertyDefaultOutputDevice)
            for device in trackedInputs {
                listen(device, kAudioDevicePropertyDeviceIsRunningSomewhere, scope: kAudioObjectPropertyScopeInput)
            }
            listen(output, kAudioDevicePropertyDeviceIsRunningSomewhere, scope: kAudioObjectPropertyScopeOutput)
            listen(output, kAudioDevicePropertyDataSource, scope: kAudioObjectPropertyScopeOutput)
        }
        if trackedInputs.contains(where: { isInputRunning($0) }) {
            meeting = true; inputQuietSince = nil
        } else if meeting {
            inputQuietSince = inputQuietSince ?? now
            meeting = now - (inputQuietSince ?? now) < 5
        }
        otherAudio = read(output, kAudioDevicePropertyDeviceIsRunningSomewhere, scope: kAudioObjectPropertyScopeOutput) == 1 && !ownAudioActive()
        headphones = isConfirmedHeadphones(output)
        if let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue() {
            battery = (IOPSGetProvidingPowerSourceType(info)?.takeUnretainedValue() as String?) == kIOPSBatteryPowerValue
        }
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOHIDSystem"))
        if service != 0 {
            if let ns = IORegistryEntryCreateCFProperty(service, "HIDIdleTime" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? NSNumber {
                idle = ns.doubleValue / 1e9
            }
            IOObjectRelease(service)
        }
        onChange?()
    }

    func stop() {
        timer?.invalidate()
        clearListeners()
        for (center, token) in observers { center.removeObserver(token) }
        observers.removeAll()
    }
}
