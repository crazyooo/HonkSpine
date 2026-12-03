import Carbon

final class GlobalHotKeyManager {
    var action: ((UInt32) -> Void)?
    private var handler: EventHandlerRef?
    private var keys: [EventHotKeyRef] = []
    func start() -> Bool {
        var event = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let status = InstallEventHandler(GetApplicationEventTarget(), { _, event, context in
            guard let event, let context else { return OSStatus(eventNotHandledErr) }
            var id = EventHotKeyID()
            let result = GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                           nil, MemoryLayout<EventHotKeyID>.size, nil, &id)
            guard result == noErr, id.signature == 0x484f4e4b else { return OSStatus(eventNotHandledErr) }
            Unmanaged<GlobalHotKeyManager>.fromOpaque(context).takeUnretainedValue().action?(id.id)
            return noErr
        }, 1, &event, Unmanaged.passUnretained(self).toOpaque(), &handler)
        guard status == noErr else { return false }
        for (index, code) in [kVK_ANSI_C, kVK_ANSI_P, kVK_ANSI_E].enumerated() {
            var ref: EventHotKeyRef?
            let id = EventHotKeyID(signature: 0x484f4e4b, id: UInt32(index + 1))
            if RegisterEventHotKey(UInt32(code), UInt32(optionKey | cmdKey), id, GetApplicationEventTarget(), 0, &ref) == noErr,
               let ref { keys.append(ref) }
        }
        return keys.count == 3
    }
    func stop() {
        for key in keys { UnregisterEventHotKey(key) }
        keys.removeAll()
        if let handler { RemoveEventHandler(handler); self.handler = nil }
    }
}
