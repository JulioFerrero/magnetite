import Carbon.HIToolbox
import MagnetiteCore

final class HotKey {
    private static var nextID: UInt32 = 1
    private var hotKeyRef: EventHotKeyRef?, handlerRef: EventHandlerRef?
    private let id: UInt32, action: () -> Void
    convenience init?(combo: KeyCombo, action: @escaping () -> Void) { self.init(keyCode: combo.keyCode, modifiers: combo.modifiers, action: action) }
    init?(keyCode: UInt32, modifiers: UInt32, action: @escaping () -> Void) {
        (id, self.action) = (Self.nextID, action)
        Self.nextID += 1
        var type = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let handler: EventHandlerUPP = { _, event, me in
            var pressed = EventHotKeyID()
            guard let event, let me, GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
                                                       MemoryLayout<EventHotKeyID>.size, nil, &pressed) == noErr else { return OSStatus(eventNotHandledErr) }
            let hotKey = Unmanaged<HotKey>.fromOpaque(me).takeUnretainedValue()
            guard pressed.id == hotKey.id else { return OSStatus(eventNotHandledErr) }
            hotKey.action()
            return noErr
        }
        guard InstallEventHandler(GetApplicationEventTarget(), handler, 1, &type, Unmanaged.passUnretained(self).toOpaque(), &handlerRef) == noErr,
              RegisterEventHotKey(keyCode, modifiers, EventHotKeyID(signature: 0x4D47_4E54, id: id), GetApplicationEventTarget(), 0, &hotKeyRef) == noErr
        else { return nil }
    }
    deinit {
        if let hotKeyRef { UnregisterEventHotKey(hotKeyRef) }
        if let handlerRef { RemoveEventHandler(handlerRef) }
    }
}
