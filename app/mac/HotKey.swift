import Carbon.HIToolbox
import Foundation

/// A key that works in every app. The Carbon interface needs no Accessibility permission.
final class HotKey {
    var onPress: (() -> Void)?
    var onRelease: (() -> Void)?
    /// For the page and the menu, "" when no key could be had.
    private(set) var name = ""

    private var key: EventHotKeyRef?
    private var handler: EventHandlerRef?

    /// Option-Space, or Control-Option-Space when another app has taken that. Lives as long as the app.
    func register() {
        let types = [
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed)),
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyReleased)),
        ]
        let me = Unmanaged.passUnretained(self).toOpaque()
        let installed = InstallEventHandler(GetEventDispatcherTarget(), { _, event, data in
            guard let event, let data else { return OSStatus(eventNotHandledErr) }
            let me = Unmanaged<HotKey>.fromOpaque(data).takeUnretainedValue()
            if GetEventKind(event) == UInt32(kEventHotKeyPressed) { me.onPress?() } else { me.onRelease?() }
            return noErr
        }, types.count, types, me, &handler)
        guard installed == noErr else { return }

        for (modifiers, name) in [(optionKey, "⌥Space"), (controlKey | optionKey, "⌃⌥Space")] {
            let id = EventHotKeyID(signature: OSType(0x4A52_5653), id: 1) // "JRVS"
            let status = RegisterEventHotKey(UInt32(kVK_Space), UInt32(modifiers), id, GetEventDispatcherTarget(), 0, &key)
            if status == noErr {
                self.name = name
                return
            }
        }
    }
}
