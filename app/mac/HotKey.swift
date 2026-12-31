import Carbon.HIToolbox
import Foundation

/// A key that works in every app. The Carbon interface needs no Accessibility permission. Lives as long as the app.
final class HotKey {
    var onPress: (() -> Void)?
    var onRelease: (() -> Void)?
    /// For the page and the menu, "" when no key could be had.
    private(set) var name = ""

    private let id: UInt32
    private var key: EventHotKeyRef?
    private var handler: EventHandlerRef?

    init(id: UInt32) { self.id = id }

    /// Option-Space, or Control-Option-Space when another app has taken that.
    func registerTalk() {
        register([(kVK_Space, optionKey, "⌥Space"), (kVK_Space, controlKey | optionKey, "⌃⌥Space")])
    }

    /// Control-Option-M.
    func registerMute() { register([(kVK_ANSI_M, controlKey | optionKey, "⌃⌥M")]) }

    private func register(_ choices: [(key: Int, modifiers: Int, name: String)]) {
        let types = [
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed)),
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyReleased)),
        ]
        let me = Unmanaged.passUnretained(self).toOpaque()
        let installed = InstallEventHandler(GetEventDispatcherTarget(), { _, event, data in
            guard let event, let data else { return OSStatus(eventNotHandledErr) }
            let me = Unmanaged<HotKey>.fromOpaque(data).takeUnretainedValue()
            // Every handler gets the events of all keys.
            var pressed = EventHotKeyID()
            let status = GetEventParameter(
                event, UInt32(kEventParamDirectObject), UInt32(typeEventHotKeyID), nil,
                MemoryLayout<EventHotKeyID>.size, nil, &pressed)
            guard status == noErr, pressed.id == me.id else { return OSStatus(eventNotHandledErr) }
            if GetEventKind(event) == UInt32(kEventHotKeyPressed) { me.onPress?() } else { me.onRelease?() }
            return noErr
        }, types.count, types, me, &handler)
        guard installed == noErr else { return }

        for choice in choices {
            let hotKey = EventHotKeyID(signature: OSType(0x4A52_5653), id: id) // "JRVS"
            let status = RegisterEventHotKey(UInt32(choice.key), UInt32(choice.modifiers), hotKey, GetEventDispatcherTarget(), 0, &key)
            if status == noErr {
                name = choice.name
                return
            }
        }
    }
}
