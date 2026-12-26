import AppKit
import Carbon.HIToolbox

/// A single opt-in shortcut. No keyboard event tap or accessibility permission.
@MainActor
final class Shortcut {
    private var hotKey: EventHotKeyRef?
    private var handler: EventHandlerRef?
    var press: (() -> Void)?

    func setEnabled(_ enabled: Bool) -> Bool {
        if let hotKey { UnregisterEventHotKey(hotKey); self.hotKey = nil }
        if let handler { RemoveEventHandler(handler); self.handler = nil }
        guard enabled else { return true }
        let ident = EventHotKeyID(signature: 0x42594C54, id: 1)
        let target = GetApplicationEventTarget()
        let result = RegisterEventHotKey(UInt32(kVK_ANSI_B), UInt32(controlKey | optionKey),
                                         ident, target, 0, &hotKey)
        guard result == noErr else { return false }
        var type = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let status = InstallEventHandler(target, { _, event, ptr in
            guard let ptr, let event else { return OSStatus(eventNotHandledErr) }
            var id = EventHotKeyID()
            let read = GetEventParameter(event, EventParamName(kEventParamDirectObject),
                                          EventParamType(typeEventHotKeyID), nil,
                                          MemoryLayout<EventHotKeyID>.size, nil, &id)
            guard read == noErr, id.signature == 0x42594C54 else { return OSStatus(eventNotHandledErr) }
            let object = Unmanaged<Shortcut>.fromOpaque(ptr).takeUnretainedValue()
            MainActor.assumeIsolated { object.press?() }
            return noErr
        }, 1, &type, Unmanaged.passUnretained(self).toOpaque(), &handler)
        if status != noErr { _ = setEnabled(false); return false }
        return true
    }
}
