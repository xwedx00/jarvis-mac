import AVFoundation
import Speech

/// The conversation: when the microphone is open, who is speaking, what goes to the core. Main thread only.
final class Talk {
    /// Something in `state` has changed.
    var onChange: (() -> Void)?
    /// There are other voices to choose from now.
    var onVoices: (() -> Void)?

    private let client: CoreClient
    private let audio = Audio()
    private let speaker: Speaker
    private let local = LocalSpeech()
    private let appleIn = AppleSpeechIn(language: Talk.language)
    private let appleOut = AppleSpeechOut(language: Talk.language)

    /// One sentence of the user.
    private final class Sentence {
        let recognizer: Recognizer
        /// Jarvis was speaking when it began, so it may be Jarvis' own voice until the words say otherwise.
        var isDoubtful: Bool
        var text = ""
        /// Its last 8 s, to hear whether it is finished.
        var sound: [Float] = []
        init(_ recognizer: Recognizer, isDoubtful: Bool) {
            self.recognizer = recognizer
            self.isDoubtful = isDoubtful
        }
    }

    private(set) var isHandsFree = false
    private var key = HoldOrTap()
    private var isKeyDown = false
    private var presses = 0
    private var lettingGo: DispatchWorkItem?
    /// The sentence that gets the sound.
    private var current: Sentence?
    /// All whose last word is still to come, `current` included.
    private var open: [Sentence] = []

    private var detector = TurnDetector()
    private var turns: LocalTurns?
    private var gate = EchoGate()
    private var lastAudible = 0.0
    /// Recognition and both small models want 16 kHz.
    private var resampler = Resampler(to: Talk.format)
    private static let format = AVAudioFormat(standardFormatWithSampleRate: 16000, channels: 1)!
    /// What was heard just before speech was noticed.
    private var before: [Float] = []

    private var userLevel = LevelSmoother()
    private var jarvisLevel = LevelSmoother()
    private var ticker: Timer?
    private var quietTicks = 0
    private var problem: Problem?
    private var told = ""

    /// The models speak and understand English. This only picks the accent for the Mac's own speech.
    private static let language = Locale.preferredLanguages.first { VoiceRanking.base($0) == "en" } ?? "en-US"

    init(client: CoreClient) {
        self.client = client
        speaker = Speaker(audio: audio, out: appleOut)
        speaker.speed = UserDefaults.standard.object(forKey: "rate") as? Double ?? 1
        audio.onSound = { [weak self] in self?.hear($0) }
        audio.onPlayed = { [weak self] in self?.played($0) }
        audio.onSpeakerLost = { [weak self] in self?.speaker.startOver() }
        audio.onMicrophoneLost = { [weak self] error in
            guard let self else { return }
            self.isHandsFree = false
            self.stopTurns()
            self.endSentence()
            self.problem = Problem(text: error.localizedDescription, pane: "microphone")
            self.changed()
        }
        speaker.onChange = { [weak self] in self?.changed() }
        local.onChange = { [weak self] in
            self?.chooseVoice()
            self?.onVoices?()
            self?.changed()
        }
        local.onProblem = { [weak self] in self?.show($0) }
        client.onLost = { [weak self] in self?.show(Problem(text: "That did not reach the core.", pane: nil)) }
        NotificationCenter.default.addObserver(
            forName: AVSpeechSynthesizer.availableVoicesDidChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            self?.appleOut.readVoices()
            self?.chooseVoice()
            self?.onVoices?()
            self?.changed()
        }
        chooseVoice()
    }

    // MARK: For the page and the menu

    var isListening: Bool { isKeyDown || current != nil }
    var isSpeaking: Bool { speaker.isSpeaking }

    /// The `native` event without `key`, see BRIDGE.md.
    var state: [String: Any] {
        let voice = speaker.voice
        var shown: Any = NSNull()
        if let problem { shown = ["text": problem.text, "pane": problem.pane.map { $0 as Any } ?? NSNull()] as [String: Any] }
        return [
            "type": "native",
            "listening": isListening,
            "handsFree": isHandsFree,
            "speaking": isSpeaking,
            "voice": voice?.id ?? "",
            "voiceName": voice?.name ?? "",
            "quality": voice?.qualityName ?? "default",
            "rate": speaker.speed,
            "canChangeRate": speaker.out.canChangeSpeed,
            "engines": ["speechIn": input.name, "speechOut": speaker.out.name],
            "models": local.states,
            "permission": ["microphone": microphonePermission, "speech": speechPermission],
            "problem": shown,
        ]
    }

    var voiceList: [String: Any] {
        let voices = speaker.out.voices
        let list: [[String: Any]] = voices.map {
            ["id": $0.id, "name": $0.name, "language": $0.language, "quality": $0.qualityName, "best": $0 == voices.first]
        }
        return ["type": "voices", "list": list]
    }

    func getModels() { local.get() }

    func setVoice(id: String?, rate: Double?, sample: String?) {
        if let id { UserDefaults.standard.set(id, forKey: "voice." + speaker.out.settingsName) }
        if let rate {
            speaker.speed = min(2, max(0.5, rate))
            UserDefaults.standard.set(speaker.speed, forKey: "rate")
        }
        chooseVoice()
        if let sample {
            interrupt()
            speaker.expectAnswer()
            speaker.say(sample, end: true)
        }
        changed()
    }

    /// Our own voice when it is there, else the Mac's; in it the one the user has chosen, else the best.
    private func chooseVoice() {
        let out = local.output ?? appleOut
        speaker.fallback = appleOut
        let chosen = UserDefaults.standard.string(forKey: "voice." + out.settingsName) ?? ""
        speaker.voice = out.voices.first { $0.id == chosen } ?? out.voices.first
        if out !== speaker.out { speaker.out = out }
    }

    private var input: SpeechIn { local.input ?? appleIn }

    private func changed() {
        tellCore()
        keepTicking()
        onChange?()
    }

    private func show(_ problem: Problem) {
        self.problem = problem
        changed()
    }

    /// The core may want to know who speaks and who listens.
    private func tellCore() {
        let engines = ["speechIn": input.name, "speechOut": speaker.out.name]
        let line = "\(engines["speechIn"]!) \(engines["speechOut"]!)"
        if line == told || client.address == nil { return }
        told = line
        client.post("/voice", engines)
    }

    // MARK: From the core

    func event(_ event: [String: Any]) {
        switch event["type"] as? String {
        case "say":
            // After a lost connection old sentences come again. Nobody wants to hear them late.
            if let at = event["at"] as? Double, Date().timeIntervalSince1970 - at > 30 { return }
            if (event["n"] as? Int ?? 2) <= 1 { speaker.expectAnswer() }
            speaker.say(event["text"] as? String ?? "", end: event["end"] as? Bool ?? false)
        case "hush":
            speaker.hush()
        case "memory":
            memory(event["level"] as? String)
        case "hello":
            told = ""
            tellCore()
            memory((event["memory"] as? [String: Any])?["level"] as? String)
            if let settings = event["settings"] as? [String: Any], settings["voice"] as? Bool == false { speaker.hush() }
        default:
            break
        }
    }

    private func memory(_ level: String?) {
        guard let level else { return }
        local.memory(level)
        // Not in the middle of an answer: it would change its voice.
        if !speaker.isSpeaking && !speaker.isAnswerOpen { chooseVoice() }
        changed()
    }

    func coreIsGone() { speaker.hush() }

    /// The user wants silence, by menu.
    func stopSpeaking() {
        speaker.interrupt()
        client.post("/stop")
    }

    // MARK: The key and the ball

    /// The key goes down, or the ball is pressed.
    func press() {
        guard key.press(at: now) else { return }
        // Pressed again before the last words were sent.
        if let last = lettingGo {
            last.perform()
            last.cancel()
        }
        guard mayListen() else {
            _ = key.release(at: now)
            return
        }
        isKeyDown = true
        presses += 1
        let press = presses
        speaker.hold()
        detector.reset()
        if let current { current.isDoubtful = false } else { beginSentence(isDoubtful: false) }
        if !audio.isMicrophoneOpen && !openMicrophone(handsFree: false) {
            _ = key.release(at: now)
            isKeyDown = false
            endSentence()
            return
        }
        // Only a real hold ends what Jarvis is saying, a tap doesn't.
        DispatchQueue.main.asyncAfter(deadline: .now() + HoldOrTap.shortest) { [weak self] in
            if let self, self.isKeyDown, self.presses == press { self.interrupt() }
        }
        // The release got lost, or somebody put a book on the key.
        DispatchQueue.main.asyncAfter(deadline: .now() + 180) { [weak self] in
            if let self, self.isKeyDown, self.presses == press { self.letGo(tapToggles: false) }
        }
        changed()
    }

    /// `tapToggles`: a short press switches hands-free. The page does that itself for the ball.
    func letGo(tapToggles: Bool) {
        guard let release = key.release(at: now), isKeyDown else { return }
        if release == .tap {
            isKeyDown = false
            endSentence()
            if tapToggles { setHandsFree(!isHandsFree) } else { closeMicrophoneIfUnused() }
            changed()
            return
        }
        // People let go with the last syllable.
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.lettingGo != nil else { return }
            self.lettingGo = nil
            self.isKeyDown = false
            self.detector.reset()
            self.finishSentence()
            self.releaseSpeaker()
            self.closeMicrophoneIfUnused()
            self.changed()
        }
        lettingGo = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2, execute: work)
    }

    func setHandsFree(_ on: Bool) {
        if on == isHandsFree { return changed() }
        endSentence()
        stopTurns()
        detector = TurnDetector()
        before = []
        if on {
            isHandsFree = mayListen() && openMicrophone(handsFree: true)
            if isHandsFree { startTurns() }
        } else {
            isHandsFree = false
            closeMicrophoneIfUnused()
        }
        changed()
    }

    private func startTurns() {
        turns = local.turnSense
        detector.asks = turns != nil
        turns?.onVoice = { [weak self] sure in
            guard let self else { return }
            self.detector.voice(sure, at: self.now)
        }
        turns?.start()
    }

    private func stopTurns() {
        turns?.stop()
        turns = nil
    }

    private func openMicrophone(handsFree: Bool) -> Bool {
        resampler = Resampler(to: Self.format)
        do {
            try audio.openMicrophone(handsFree: handsFree)
            return true
        } catch {
            show(Problem(text: error.localizedDescription, pane: "microphone"))
            return false
        }
    }

    private func closeMicrophoneIfUnused() {
        if !isHandsFree && !isKeyDown { audio.closeMicrophone() }
    }

    // MARK: Permissions

    private var microphonePermission: String {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: return "granted"
        case .notDetermined: return "unknown"
        default: return "denied"
        }
    }

    /// Only the Mac's own recognition asks for one. Our model needs none.
    private var speechPermission: String {
        if input !== appleIn { return "granted" }
        if !appleIn.isAvailable { return "unavailable" }
        switch SFSpeechRecognizer.authorizationStatus() {
        case .authorized: return "granted"
        case .notDetermined: return "unknown"
        default: return "denied"
        }
    }

    /// Asks for what is missing. After the user's answer the key has to be pressed again.
    private func mayListen() -> Bool {
        switch microphonePermission {
        case "granted": break
        case "unknown":
            AVCaptureDevice.requestAccess(for: .audio) { [weak self] isAllowed in
                DispatchQueue.main.async { [weak self] in
                    guard let self else { return }
                    // Go on at once, so that it is one round of questions.
                    if isAllowed && self.speechPermission == "unknown" { self.askForSpeech() }
                    self.changed()
                }
            }
            return false
        default:
            show(Problem(text: "The microphone is not allowed.", pane: "microphone"))
            return false
        }
        switch speechPermission {
        case "granted": break
        case "unknown":
            askForSpeech()
            return false
        case "unavailable":
            show(Problem(text: "Get the speech models in the settings, or switch on Dictation in the keyboard settings.", pane: "dictation"))
            return false
        default:
            show(Problem(text: "Speech recognition is not allowed.", pane: "speech"))
            return false
        }
        problem = nil
        return true
    }

    private func askForSpeech() {
        SFSpeechRecognizer.requestAuthorization { [weak self] _ in
            DispatchQueue.main.async { [weak self] in self?.changed() }
        }
    }

    // MARK: Sound

    private var now: Double { ProcessInfo.processInfo.systemUptime }

    private func played(_ decibels: Double) {
        gate.output(decibels, at: now)
        jarvisLevel.add(decibels)
        if decibels > -50 { lastAudible = now }
    }

    private func hear(_ sound: Sound) {
        guard let buffer = resampler.convert(sound), let sound = Sound(buffer) else { return }
        // The system decides how much comes at once; look at it in pieces of 20 ms.
        let piece = 320, count = sound.samples.count, end = now
        for start in stride(from: 0, to: count, by: piece) {
            let stop = min(start + piece, count)
            hear(Array(sound.samples[start..<stop]), at: end - Double(count - stop) / 16000)
        }
    }

    private func hear(_ samples: [Float], at time: Double) {
        let decibels = Loudness.decibels(samples)
        if isKeyDown {
            userLevel.add(decibels)
            give(samples)
            return
        }
        guard isHandsFree else { return }
        // Without echo cancellation the microphone hears Jarvis; then that part is silence for everybody.
        let passes = audio.cancelsEcho || gate.passes(decibels, at: time)
        turns?.hear(passes ? samples : [Float](repeating: 0, count: samples.count))
        if passes {
            if current != nil {
                userLevel.add(decibels)
                give(samples)
            } else {
                before += samples
                if before.count > 12800 { before.removeFirst(before.count - 12800) }
            }
        }
        let over = speaker.isSpeaking && current == nil
        let action = detector.hear(
            passes ? decibels : Loudness.silence, seconds: Double(samples.count) / 16000, at: time, overSpeech: over)
        switch action {
        case .begin:
            beginSentence(isDoubtful: time - lastAudible < (audio.cancelsEcho ? 0.3 : 1))
            speaker.hold()
            give(before)
            before = []
            changed()
        case .pause:
            ask()
        case .end:
            finishSentence()
            changed()
        case .abandon:
            endSentence()
            changed()
        case nil:
            break
        }
    }

    private func give(_ samples: [Float]) {
        guard let current else { return }
        current.recognizer.feed(Sound(samples: samples, rate: 16000))
        current.sound += samples
        // Only now and then, because it moves everything.
        if current.sound.count > 256_000 { current.sound.removeFirst(current.sound.count - 128_000) }
    }

    /// A short silence: finished, or only thinking?
    private func ask() {
        guard let turns, let sentence = current else { return }
        turns.isFinished(sentence.sound) { [weak self, weak sentence] isFinished in
            guard let self, let isFinished, let sentence, sentence === self.current else { return }
            self.detector.judged(finished: isFinished)
        }
    }

    // MARK: Sentences

    private func beginSentence(isDoubtful: Bool) {
        guard let recognizer = input.recognizer() else {
            show(Problem(text: "Speech recognition does not start.", pane: "dictation"))
            return
        }
        let sentence = Sentence(recognizer, isDoubtful: isDoubtful)
        current = sentence
        open.append(sentence)
        recognizer.onText = { [weak self, weak sentence] text, isFinal in
            guard let self, let sentence else { return }
            if isFinal { self.whole(text, of: sentence) } else { self.partial(text, of: sentence) }
        }
        recognizer.onProblem = { [weak self] in self?.show($0) }
        recognizer.start()
    }

    private func partial(_ text: String, of sentence: Sentence) {
        if text.isEmpty || text == sentence.text { return }
        sentence.text = text
        if sentence.isDoubtful {
            switch Echo.judge(text, spoken: speaker.recentText) {
            case .jarvis: return // More words may still show a person.
            case .unclear:
                if sentence === current { detector.words(at: now) }
                return
            case .person: sentence.isDoubtful = false
            }
        }
        if sentence === current { detector.words(at: now) }
        // A short press may still turn out to be a tap.
        if !isKeyDown { interrupt() }
        client.post("/heard", ["text": text, "final": false])
    }

    private func whole(_ text: String, of sentence: Sentence) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let isEcho = sentence.isDoubtful && Echo.judge(text, spoken: speaker.recentText) == .jarvis
        let hasWords = !Transcript.words(text).isEmpty
        if hasWords && !isEcho {
            interrupt()
            client.post("/heard", ["text": text, "final": true])
            client.post("/say", ["text": text]) { [weak self] in self?.speaker.expectAnswer() }
        }
        remove(sentence)
        changed()
    }

    /// The user goes on speaking: Jarvis stops, and so does the model if it is still writing that answer.
    private func interrupt() {
        let isWriting = speaker.isAnswerOpen
        guard speaker.isSpeaking || isWriting else { return }
        speaker.interrupt()
        if isWriting { client.post("/stop") }
    }

    /// No more sound for it; its text will be sent.
    private func finishSentence() {
        guard let sentence = current else { return }
        current = nil
        sentence.recognizer.finish()
    }

    /// It was nothing.
    private func endSentence() {
        if let sentence = current {
            sentence.recognizer.cancel()
            remove(sentence)
        }
        releaseSpeaker()
    }

    private func remove(_ sentence: Sentence) {
        open.removeAll { $0 === sentence }
        if current === sentence {
            // The recogniser gave up by itself.
            current = nil
            detector.reset()
        }
        releaseSpeaker()
    }

    /// Jarvis may go on once nobody is speaking.
    private func releaseSpeaker() {
        if open.isEmpty && !isKeyDown { speaker.release() }
    }

    // MARK: Loudness

    /// Twenty times a second, only while somebody can be heard.
    private func keepTicking() {
        guard ticker == nil, isListening || isSpeaking else { return }
        quietTicks = 0
        let timer = Timer(timeInterval: 0.05, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(timer, forMode: .common)
        ticker = timer
    }

    private func tick() {
        let user = userLevel.tick(), jarvis = jarvisLevel.tick()
        if let user { client.level("user", user) } else if let jarvis { client.level("jarvis", jarvis) }
        quietTicks = isListening || isSpeaking || user != nil || jarvis != nil ? 0 : quietTicks + 1
        if quietTicks > 10 {
            ticker?.invalidate()
            ticker = nil
        }
    }
}
