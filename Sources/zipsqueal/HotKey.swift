import Carbon.HIToolbox
import ZipsquealCore

/// Global press/release hotkey through Carbon's RegisterEventHotKey. Unlike
/// a CGEventTap this needs no Input Monitoring permission, and it consumes
/// the keystroke so the front app never sees Option+Space.
final class HotKey {
    private var ref: EventHotKeyRef?
    private var handler: EventHandlerRef?
    private let onPress: () -> Void
    private let onRelease: () -> Void

    private let id: UInt32

    /// `id` must be unique per HotKey in the process: every handler sees
    /// every hotkey event and passes on the ones that aren't its own.
    init(_ spec: HotkeySpec, id: UInt32, onPress: @escaping () -> Void, onRelease: @escaping () -> Void) throws {
        self.id = id
        self.onPress = onPress
        self.onRelease = onRelease

        var types = [
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed)),
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyReleased)),
        ]
        let me = Unmanaged.passUnretained(self).toOpaque()
        var status = InstallEventHandler(GetApplicationEventTarget(), { _, event, user in
            guard let event, let user else { return OSStatus(eventNotHandledErr) }
            let hk = Unmanaged<HotKey>.fromOpaque(user).takeUnretainedValue()
            var hkID = EventHotKeyID()
            let got = GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                        nil, MemoryLayout<EventHotKeyID>.size, nil, &hkID)
            guard got == noErr, hkID.signature == HotKey.signature, hkID.id == hk.id else {
                return OSStatus(eventNotHandledErr) // another HotKey's event
            }
            switch GetEventKind(event) {
            case UInt32(kEventHotKeyPressed): hk.onPress()
            case UInt32(kEventHotKeyReleased): hk.onRelease()
            default: return OSStatus(eventNotHandledErr)
            }
            return noErr
        }, types.count, &types, me, &handler)
        guard status == noErr else { throw HotKeyError.status("InstallEventHandler", status) }

        let hkID = EventHotKeyID(signature: HotKey.signature, id: id)
        status = RegisterEventHotKey(spec.keyCode, spec.modifiers, hkID, GetApplicationEventTarget(), 0, &ref)
        guard status == noErr else {
            // eventHotKeyExistsErr (-9878): another app registered the same
            // combination through Carbon. Apps using an event tap (Handy may)
            // don't cause this error; both apps then fire, so quit the other one.
            throw HotKeyError.status("RegisterEventHotKey(\(spec))", status)
        }
    }

    static let signature = OSType(0x7A73_7121) // 'zsq!'

    deinit {
        if let ref { UnregisterEventHotKey(ref) }
        if let handler { RemoveEventHandler(handler) }
    }

    enum HotKeyError: Error, CustomStringConvertible {
        case status(String, OSStatus)
        var description: String {
            switch self {
            case let .status(what, s): "\(what) failed: OSStatus \(s)\(s == -9878 ? " (hotkey already taken by another app)" : "")"
            }
        }
    }
}
