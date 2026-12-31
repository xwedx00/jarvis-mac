import AVFoundation
import Speech

/// Something to tell the user, and the pane of the system settings that solves it, see BRIDGE.md.
struct Problem {
    var text: String
    var pane: String?
}

/// Makes recognisers. Two implementations: our own model (LocalEar.swift) and, until that is downloaded, the Mac's dictation.
/// Both work on this Mac only; sound never goes to a server. Main thread only.
protocol SpeechIn: AnyObject {
    /// For the page and the core: who is listening.
    var name: String { get }
    /// For one spoken sentence. Nil when it can't listen now.
    func recognizer() -> Recognizer?
    /// Give the memory back; the next sentence loads it again.
    func unload()
}

/// Turns one spoken sentence into words. Main thread only.
class Recognizer {
    /// The whole text so far. The last call has `final`, nothing comes after it.
    var onText: ((_ text: String, _ final: Bool) -> Void)?
    /// It can't go on; the final text follows.
    var onProblem: ((Problem) -> Void)?

    var transcript = Transcript()
    /// So long the last words may take after the end of the sound.
    var patience: Double { 4 }
    private var isOver = false

    // For the implementations.
    func start() {}
    /// 16 kHz.
    func feed(_ sound: Sound) {}
    func endSound() {}
    func drop() {}

    /// No more sound; the final text comes soon.
    final func finish() {
        endSound()
        DispatchQueue.main.asyncAfter(deadline: .now() + patience) { [self] in close() }
    }

    /// Forget it, no text comes any more.
    final func cancel() {
        if isOver { return }
        isOver = true
        onText = nil
        drop()
    }

    final func heard() {
        if !isOver { onText?(transcript.text, false) }
    }

    final func close() {
        if isOver { return }
        isOver = true
        onText?(transcript.text, true)
        onText = nil
        drop()
    }
}

/// Carries a callback of the main thread through other threads. It is only ever called on the main thread.
struct Callback<Value>: @unchecked Sendable {
    let call: (Value) -> Void
    init(_ call: @escaping (Value) -> Void) { self.call = call }
}

// MARK: The Mac's dictation

final class AppleSpeechIn: SpeechIn {
    let name = "apple"
    private let system: SFSpeechRecognizer?

    init(language: String) { system = SFSpeechRecognizer(locale: Locale(identifier: language)) }

    /// False until the Mac has its files for dictation.
    var isAvailable: Bool { system?.supportsOnDeviceRecognition == true }

    func recognizer() -> Recognizer? {
        guard let system, isAvailable else { return nil }
        return AppleRecognizer(system)
    }

    func unload() {}
}

private final class AppleRecognizer: Recognizer {
    private let recognizer: SFSpeechRecognizer
    private let request = SFSpeechAudioBufferRecognitionRequest()
    private var task: SFSpeechRecognitionTask?

    init(_ recognizer: SFSpeechRecognizer) {
        self.recognizer = recognizer
        super.init()
        request.requiresOnDeviceRecognition = true
        request.shouldReportPartialResults = true
        request.addsPunctuation = true
        request.taskHint = .dictation
        request.contextualStrings = ["Jarvis"]
    }

    override func start() {
        task = recognizer.recognitionTask(with: request) { [weak self] result, error in
            let text = result?.bestTranscription.formattedString
            let isFinal = result?.isFinal ?? false
            let code = (error as NSError?)?.code
            DispatchQueue.main.async { [weak self] in self?.got(text, isFinal: isFinal, error: code) }
        }
    }

    private func got(_ text: String?, isFinal: Bool, error: Int?) {
        if let text {
            transcript.whole(text)
            if !isFinal { heard() }
        }
        // 201: Siri and Dictation are switched off. Others mean that nobody spoke or that it was cancelled.
        if error == 201 { onProblem?(Problem(text: "Dictation is switched off in the keyboard settings.", pane: "dictation")) }
        if isFinal || error != nil { close() }
    }

    override func feed(_ sound: Sound) {
        if let buffer = sound.buffer { request.append(buffer) }
    }

    override func endSound() { request.endAudio() }

    override func drop() {
        task?.cancel()
        task = nil
    }
}
