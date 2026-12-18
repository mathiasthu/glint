import AppKit
import Carbon.HIToolbox

/// A system-wide shortcut through Carbon, which needs no Accessibility permission.
@MainActor final class HotKey {
    static let shared = HotKey()
    var action: () -> Void = {}
    private var ref: EventHotKeyRef?
    private var handlerInstalled = false

    @discardableResult func register(_ s: Shortcut) -> Bool {
        unregister()
        if !handlerInstalled {
            var type = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
            InstallEventHandler(GetApplicationEventTarget(), { _, _, _ in
                MainActor.assumeIsolated { HotKey.shared.action() }
                return noErr
            }, 1, &type, nil, nil)
            handlerInstalled = true
        }
        return RegisterEventHotKey(s.keyCode, s.modifiers, EventHotKeyID(signature: 0x4E41_4221, id: 1), GetApplicationEventTarget(), 0, &ref) == noErr
    }
    func unregister() {
        if let ref { UnregisterEventHotKey(ref) }
        ref = nil
    }
}
