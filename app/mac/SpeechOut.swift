import AVFoundation

/// Turns sentences into sound. Two implementations: our own model (LocalMouth.swift) and, until that is downloaded, the voices of
/// the Mac. Main thread only.
protocol SpeechOut: AnyObject {
    /// For the page and the core: who is speaking.
    var name: String { get }
    /// The user's choice of a voice is kept under this.
    var settingsName: String { get }
    var canChangeSpeed: Bool { get }
    /// The best first.
    var voices: [VoiceInfo] { get }
    /// So long it may be silent before its sentence is given up.
    var patience: Double { get }
    /// One sentence at a time. `onEnd` comes once, after the last sound, with false when it failed. After `stop` nothing comes.
    func speak(_ text: String, voice: VoiceInfo?, speed: Double, onSound: @escaping (Sound) -> Void, onEnd: @escaping (Bool) -> Void)
    func stop()
    /// Give the memory back; the next sentence loads it again.
    func unload()
}

// MARK: The voices of the Mac

final class AppleSpeechOut: NSObject, SpeechOut, AVSpeechSynthesizerDelegate {
    let name = "apple"
    let settingsName = "apple"
    let canChangeSpeed = true
    let patience = 12.0
    private(set) var voices: [VoiceInfo] = []
    private let language: String
    private var synthesizer = AVSpeechSynthesizer()
    private var utterance: AVSpeechUtterance?
    private var onEnd: ((Bool) -> Void)?

    init(language: String) {
        self.language = language
        super.init()
        synthesizer.delegate = self
        readVoices()
    }

    func readVoices() {
        let all = AVSpeechSynthesisVoice.speechVoices().map { voice in
            let quality: VoiceInfo.Quality
            switch voice.quality {
            case .premium: quality = .premium
            case .enhanced: quality = .enhanced
            default: quality = .standard
            }
            let isJoke = voice.voiceTraits.contains(.isNoveltyVoice) || voice.voiceTraits.contains(.isPersonalVoice)
            return VoiceInfo(id: voice.identifier, name: voice.name, language: voice.language, quality: quality, isJoke: isJoke)
        }
        voices = VoiceRanking.sorted(all, for: language)
    }

    func speak(_ text: String, voice: VoiceInfo?, speed: Double, onSound: @escaping (Sound) -> Void, onEnd: @escaping (Bool) -> Void) {
        stop()
        let utterance = AVSpeechUtterance(string: text)
        if let voice { utterance.voice = AVSpeechSynthesisVoice(identifier: voice.id) }
        utterance.rate = SpokenText.synthesizerRate(speed)
        self.utterance = utterance
        self.onEnd = onEnd
        synthesizer.write(utterance) { [weak self, weak utterance] buffer in
            // The buffer belongs to the synthesizer: copy it here. An empty one, or one with a single frame, is the end.
            let pcm = buffer as? AVAudioPCMBuffer
            let isEnd = (pcm?.frameLength ?? 0) <= 1
            let sound = isEnd ? nil : pcm.flatMap { Sound($0) }
            DispatchQueue.main.async { [weak self, weak utterance] in
                guard let self, let utterance, utterance === self.utterance else { return }
                if let sound { onSound(sound) }
                if isEnd { self.end() }
            }
        }
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        DispatchQueue.main.async { [weak self] in
            if let self, utterance === self.utterance { self.end() }
        }
    }

    private func end() {
        let done = onEnd
        utterance = nil
        onEnd = nil
        done?(true)
    }

    /// `stopSpeaking` doesn't reliably end a synthesis into buffers, so a busy synthesizer is replaced. It must live on
    /// until it is done with its work.
    func stop() {
        guard utterance != nil else { return }
        utterance = nil
        onEnd = nil
        let old = synthesizer
        old.delegate = nil
        old.stopSpeaking(at: .immediate)
        DispatchQueue.main.asyncAfter(deadline: .now() + 30) { _ = old }
        synthesizer = AVSpeechSynthesizer()
        synthesizer.delegate = self
    }

    func unload() {}
}
