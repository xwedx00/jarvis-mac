import AppKit

/// Puts the parts together: core, page, voice, key and menus.
@MainActor
final class App: NSObject, NSApplicationDelegate {
    private let keeper = CoreKeeper()
    private let client = CoreClient()
    private let events = EventReader()
    private let page = PageWindow()
    private let key = HotKey(id: 1)
    private let muteKey = HotKey(id: 2)
    private lazy var talk = Talk(client: client)

    private var statusItem: NSStatusItem?
    private let statusLine = NSMenuItem(title: "Starting", action: nil, keyEquivalent: "")
    private let handsFreeItem = NSMenuItem(title: "Hands-free", action: #selector(App.toggleHandsFree), keyEquivalent: "")
    private let muteItem = NSMenuItem(title: "Mute Microphone", action: #selector(App.toggleMute), keyEquivalent: "")
    private var engine = ""
    private var seenStarts = 0
    private var lastState: NSDictionary = [:]

    // MARK: Start and end

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.mainMenu = mainMenu()
        makeStatusItem()

        keeper.onChange = { [weak self] in self?.coreChanged($0) }
        events.onEvent = { [weak self] in self?.event($0) }
        events.onEnd = { [weak self] in
            self?.talk.coreIsGone()
            // Not at once, in case it is refused again and again.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in self?.keeper.check() }
        }
        page.onMessage = { [weak self] in self?.message($0) }
        page.onLoaded = { [weak self] in self?.sendState(always: true) }
        page.onRetry = { [weak self] in self?.keeper.check(userAsked: true) }
        talk.onChange = { [weak self] in self?.sendState(always: false) }
        talk.onVoices = { [weak self] in
            guard let self else { return }
            self.page.send(self.talk.voiceList)
        }
        key.onPress = { [weak self] in self?.talk.press(fromPage: false) }
        key.onRelease = { [weak self] in self?.talk.letGo(tapToggles: true) }
        key.registerTalk()
        muteKey.onPress = { [weak self] in self?.toggleMute() }
        muteKey.registerMute()
        page.onAway = { [weak self] in self?.talk.pageIsAway() }
        page.onOpen = { [weak self] in self?.talk.windowIsOpen($0) }

        page.show()
        keeper.check()
        showState()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        page.show()
        return false
    }

    func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool { true }

    /// Also when the user logs out: the engine stores its conversations first.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if keeper.state == .stopping { return .terminateLater }
        talk.setMuted(true)
        events.stop()
        talk.coreIsGone()
        keeper.stop {
            // Never answer from within the question.
            DispatchQueue.main.async { NSApp.reply(toApplicationShouldTerminate: true) }
        }
        return .terminateLater
    }

    // MARK: Core

    private func coreChanged(_ state: CoreKeeper.State) {
        switch state {
        case .starting:
            page.notice("Starting Jarvis…", canRetry: false)
        case .failed(let text):
            page.notice(text, canRetry: true)
        case .ready(let address):
            client.address = address
            events.start(address, fresh: keeper.starts != seenStarts)
            seenStarts = keeper.starts
            page.load(address)
        case .stopping:
            break
        }
        showState()
    }

    private func event(_ event: [String: Any]) {
        switch event["type"] as? String {
        case "hello":
            engine = (event["engine"] as? [String: Any])?["state"] as? String ?? engine
            showState()
        case "engine":
            engine = event["state"] as? String ?? engine
            showState()
        default:
            break
        }
        talk.event(event)
    }

    // MARK: Page

    private func message(_ message: [String: Any]) {
        let on = message["on"] as? Bool
        switch message["do"] as? String {
        case "talk":
            if on ?? true { talk.press(fromPage: true) } else { talk.letGo(tapToggles: false) }
        case "stopTalking":
            talk.letGo(tapToggles: false)
        case "wake":
            talk.wake()
        case "microphone":
            if let on { talk.setTurn(on) } else { talk.toggleTurn() }
        case "mute":
            talk.setMuted(on ?? !talk.isMuted)
        case "cancel":
            talk.cancel()
        case "standby":
            talk.setStandby(on ?? false)
        case "handsFree":
            talk.setHandsFree(on ?? !talk.isHandsFree)
        case "voices":
            page.send(talk.voiceList)
        case "setVoice":
            talk.setVoice(id: message["id"] as? String, rate: message["rate"] as? Double, sample: message["sample"] as? String)
        case "getModels":
            talk.getModels()
        case "openVoiceSettings":
            openSettings(message["pane"] as? String ?? "voices")
        case "chooseWorkspace":
            page.choose(folder: true) { [weak self] path in self?.page.send(["type": "workspace", "workspace": path]) }
        case "chooseFile":
            let purpose = message["for"] as? String ?? ""
            page.choose(folder: false) { [weak self] path in self?.page.send(["type": "file", "file": path, "for": purpose]) }
        case "openLink":
            if let url = (message["url"] as? String).flatMap({ URL(string: $0) }) { page.openOutside(url) }
        case "state":
            sendState(always: true)
        default:
            break
        }
    }

    private func sendState(always: Bool) {
        var state = talk.state
        state["key"] = key.name
        state["muteKey"] = muteKey.name
        let new = state as NSDictionary
        if !always && new == lastState { return }
        lastState = new
        page.send(state)
        showState()
    }

    private func openSettings(_ name: String) {
        let panes = [
            "voices": "com.apple.Accessibility-Settings.extension?SpokenContent",
            "microphone": "com.apple.preference.security?Privacy_Microphone",
            "speech": "com.apple.preference.security?Privacy_SpeechRecognition",
            "dictation": "com.apple.Keyboard-Settings.extension",
        ]
        guard let pane = panes[name], let url = URL(string: "x-apple.systempreferences:" + pane) else { return }
        NSWorkspace.shared.open(url)
    }

    // MARK: Menus

    private func mainMenu() -> NSMenu {
        let bar = NSMenu()
        func add(_ title: String, _ items: [NSMenuItem]) {
            let menu = NSMenu(title: title)
            for item in items { menu.addItem(item) }
            let item = NSMenuItem()
            item.submenu = menu
            bar.addItem(item)
        }
        /// Without a target it goes to whatever has the keyboard, for example a text field of the page.
        func item(_ title: String, _ action: Selector, _ key: String, _ modifiers: NSEvent.ModifierFlags = .command, own: Bool = false) -> NSMenuItem {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
            item.keyEquivalentModifierMask = modifiers
            if own { item.target = self }
            return item
        }
        add("Jarvis", [
            item("About Jarvis", #selector(NSApplication.orderFrontStandardAboutPanel(_:)), ""),
            .separator(),
            item("Hide Jarvis", #selector(NSApplication.hide(_:)), "h"),
            item("Hide Others", #selector(NSApplication.hideOtherApplications(_:)), "h", [.command, .option]),
            .separator(),
            item("Quit Jarvis", #selector(NSApplication.terminate(_:)), "q"),
        ])
        add("Edit", [
            item("Undo", Selector(("undo:")), "z"),
            item("Redo", Selector(("redo:")), "z", [.command, .shift]),
            .separator(),
            item("Cut", #selector(NSText.cut(_:)), "x"),
            item("Copy", #selector(NSText.copy(_:)), "c"),
            item("Paste", #selector(NSText.paste(_:)), "v"),
            item("Select All", #selector(NSText.selectAll(_:)), "a"),
        ])
        add("View", [
            item("Mute Microphone", #selector(toggleMute), "m", [.command, .shift], own: true),
            item("Reload", #selector(reloadPage), "r", own: true),
            item("Full Screen", #selector(toggleFullScreen), "f", [.command, .control], own: true),
        ])
        add("Window", [
            item("Show Jarvis", #selector(showWindow), "0", own: true),
            item("Close", #selector(NSWindow.performClose(_:)), "w"),
            item("Minimize", #selector(NSWindow.performMiniaturize(_:)), "m"),
        ])
        return bar
    }

    private func makeStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        let menu = NSMenu()
        menu.autoenablesItems = false
        statusLine.isEnabled = false
        handsFreeItem.target = self
        muteItem.target = self
        let show = NSMenuItem(title: "Show Jarvis", action: #selector(showWindow), keyEquivalent: "")
        show.target = self
        let hush = NSMenuItem(title: "Be Quiet", action: #selector(stopSpeaking), keyEquivalent: "")
        hush.target = self
        let quit = NSMenuItem(title: "Quit Jarvis", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "")
        quit.target = NSApp
        let entries: [NSMenuItem] = [statusLine, .separator(), show, handsFreeItem, muteItem, hush, .separator(), quit]
        for entry in entries { menu.addItem(entry) }
        item.menu = menu
        statusItem = item
    }

    private func showState() {
        let (line, symbol) = stateLine()
        statusLine.title = line
        handsFreeItem.state = talk.isHandsFree ? .on : .off
        muteItem.state = talk.isMuted ? .on : .off
        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: line)
        image?.isTemplate = true
        statusItem?.button?.image = image
        statusItem?.button?.toolTip = line
    }

    /// In words, and as a symbol for the menu bar.
    private func stateLine() -> (String, String) {
        switch keeper.state {
        case .failed: return ("The core is not running", "exclamationmark.triangle")
        case .starting: return ("Starting", "circle.dotted")
        case .stopping: return ("Storing the conversations…", "circle.dotted")
        case .ready: break
        }
        if talk.isListening { return ("Listening", "mic.fill") }
        if talk.isSpeaking { return ("Speaking", "speaker.wave.2.fill") }
        if engine == "reading" || engine == "writing" { return ("Thinking", "ellipsis.circle") }
        if engine == "starting" { return ("The model is being loaded", "circle.dotted") }
        if engine == "off" { return ("The model is not loaded", "pause.circle") }
        if talk.isMuted { return ("The microphone is muted", "mic.slash.fill") }
        if talk.isHandsFree { return ("Waiting for your voice", "mic") }
        return (key.name.isEmpty ? "Ready" : "Ready, hold \(key.name) to talk", "circle.circle")
    }

    @objc private func toggleHandsFree() { talk.setHandsFree(!talk.isHandsFree) }
    @objc private func toggleMute() { talk.setMuted(!talk.isMuted) }
    @objc private func stopSpeaking() { talk.stopSpeaking() }
    @objc private func showWindow() { page.show() }
    @objc private func reloadPage() { page.reload() }
    @objc private func toggleFullScreen() { page.toggleFullScreen() }
}
