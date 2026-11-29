import AppKit
import Carbon
import Foundation

/// Global hotkey via Carbon RegisterEventHotKey: no accessibility permission
/// required. Conflicts surface as an error and the shortcut can be disabled.
@MainActor
final class GlobalHotKey {
    private var hotKeyRef: EventHotKeyRef?
    private var handlerRef: EventHandlerRef?
    private(set) var registrationError: String?
    var onTrigger: (() -> Void)?

    static let carbonModifiers: UInt32 = UInt32(controlKey | optionKey)

    /// Converts NSEvent modifier raw flags to Carbon masks.
    static func carbonFlags(from nsFlags: UInt) -> UInt32 {
        var flags: UInt32 = 0
        let ns = NSEvent.ModifierFlags(rawValue: nsFlags)
        if ns.contains(.control) { flags |= UInt32(controlKey) }
        if ns.contains(.option) { flags |= UInt32(optionKey) }
        if ns.contains(.command) { flags |= UInt32(cmdKey) }
        if ns.contains(.shift) { flags |= UInt32(shiftKey) }
        return flags
    }

    func register(keyCode: UInt16, nsModifiers: UInt) {
        unregister()
        registrationError = nil
        var eventType = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let selfPtr = Unmanaged.passUnretained(self).toOpaque()
        InstallEventHandler(GetApplicationEventTarget(), { _, event, userData in
            guard let userData, let event else { return noErr }
            let hotKey = Unmanaged<GlobalHotKey>.fromOpaque(userData).takeUnretainedValue()
            var hkID = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil, MemoryLayout<EventHotKeyID>.size, nil, &hkID)
            if hkID.id == 1 {
                DispatchQueue.main.async { hotKey.onTrigger?() }
            }
            return noErr
        }, 1, &eventType, selfPtr, &handlerRef)

        let hotKeyID = EventHotKeyID(signature: OSType(0x504C4E53), id: 1) // "PLNS"
        let status = RegisterEventHotKey(
            UInt32(keyCode),
            Self.carbonFlags(from: nsModifiers),
            hotKeyID,
            GetApplicationEventTarget(),
            0,
            &hotKeyRef
        )
        if status != noErr {
            registrationError = String(localized: "Shortcut conflicts with another application or the system.")
            hotKeyRef = nil
        }
    }

    func unregister() {
        if let hotKeyRef {
            UnregisterEventHotKey(hotKeyRef)
            self.hotKeyRef = nil
        }
        if let handlerRef {
            RemoveEventHandler(handlerRef)
            self.handlerRef = nil
        }
    }
}