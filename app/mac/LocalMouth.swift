import Foundation
import PhononTTS

/// Speech out: Phonon, 31 million parameters, English. The sound arrives while it is still being made, 80 ms at a time.
/// Runs on the Neural Engine; where that fails on the processor, which is a little slower.
final class LocalMouth: SpeechOut {
    var name: String { UserDefaults.standard.bool(forKey: Self.processorKey) ? "phonon-cpu" : "phonon" }
    let settingsName = "phonon"
    let patience = 40.0
    let canChangeSpeed = false
    private(set) var voices: [VoiceInfo]
    private(set) var isLoaded = false
    /// It has failed without the Neural Engine too. The Mac's voice speaks until the next start.
    private(set) var isBroken = false
    var onBroken: (() -> Void)?

    private let model: Keeper<Phonon>
    private let idle = Idle()
    private var task: Task<Void, Never>?
    private var round = 0
    /// To be unloaded after the sentence.
    private var isUnwanted = false

    private var failures = FailureCount()

    /// Set once the Neural Engine has refused the model, as it does on some Macs. Another version of Jarvis or macOS gets
    /// another chance.
    private static let processorKey: String = {
        let app = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
        let system = ProcessInfo.processInfo.operatingSystemVersion
        return "phonon.processor.\(app).\(system.majorVersion).\(system.minorVersion)"
    }()
    private static let voicesKey = "phonon.voices"
    private static let folder = Download.folder.appendingPathComponent("phonon-31m-en-0.10.2", isDirectory: true)

    init() {
        model = Keeper { progress in
            try await Self.fetch(progress)
            let settings = UserDefaults.standard
            if !settings.bool(forKey: Self.processorKey) {
                do {
                    return try await Phonon.load(models: Self.folder, language: .english, computeUnit: .neuralEngine)
                } catch {
                    NSLog("Phonon does not run on the Neural Engine: %@", String(describing: error))
                }
            }
            let phonon = try await Phonon.load(models: Self.folder, language: .english, computeUnit: .cpu)
            settings.set(true, forKey: Self.processorKey)
            return phonon
        }
        voices = HouseVoices.list(UserDefaults.standard.stringArray(forKey: Self.voicesKey) ?? [])
        idle.onIdle = { [weak self] in self?.unload() }
    }

    static var isHere: Bool { PhononModels.isInstalled(at: folder) }

    /// For the self-test: the whole sound at 24 kHz, and the seconds until its first piece was there.
    func sound(_ text: String) async throws -> (samples: [Float], first: Double) {
        let phonon = try await model.get(), start = ProcessInfo.processInfo.systemUptime
        var samples: [Float] = [], first: Double?
        for try await piece in phonon.stream(text) {
            first = first ?? ProcessInfo.processInfo.systemUptime - start
            samples += piece
        }
        return (samples, first ?? 0)
    }

    private static func fetch(_ progress: @escaping @Sendable (Double) -> Void) async throws {
        if PhononModels.isInstalled(at: folder) { return progress(1) }
        let files = FileManager.default
        let archive = Download.folder.appendingPathComponent("phonon.zip")
        let unpacked = Download.folder.appendingPathComponent("phonon.unpacked", isDirectory: true)
        defer {
            try? files.removeItem(at: archive)
            try? files.removeItem(at: unpacked)
        }
        try await Download.file(
            "https://github.com/gradium-ai/xn-ptts/releases/download/v0.10.2/phonon-31m-en-coreml.zip",
            sha256: "4019f3cda8e9922872243e5fdbcf33b359ff47f09b66050d7715f993450a4d14", to: archive, progress: progress)
        try? files.removeItem(at: unpacked)
        let unzip = Process()
        unzip.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        unzip.arguments = ["-x", "-k", archive.path, unpacked.path]
        try unzip.run()
        unzip.waitUntilExit()
        let source = unpacked.appendingPathComponent("phonon-31m-en", isDirectory: true)
        guard unzip.terminationStatus == 0, PhononModels.isInstalled(at: source) else {
            throw Download.Failure(errorDescription: "The archive of the voice could not be unpacked.")
        }
        try PhononModels.install(bundled: source, to: folder)
    }

    func load(_ progress: @escaping @Sendable (Double) -> Void) async throws {
        let names = try await model.get(progress).voices
        DispatchQueue.main.async { [weak self] in
            UserDefaults.standard.set(names, forKey: Self.voicesKey)
            self?.voices = HouseVoices.list(names)
            self?.isLoaded = true
            self?.idle.used()
        }
    }

    func speak(_ text: String, voice: VoiceInfo?, speed: Double, onSound: @escaping (Sound) -> Void, onEnd: @escaping (Bool) -> Void) {
        stop()
        isUnwanted = false
        idle.used()
        let round = self.round, voice = voice?.name, model = self.model
        let sounds = Callback(onSound), ends = Callback(onEnd)
        task = Task(priority: .userInitiated) { [weak self] in
            var ok = false, failed = false
            do {
                let phonon = try await model.get()
                // Changing the voice takes half a second, so only when it is another one.
                if let voice, voice != phonon.voice { try await phonon.setVoice(voice) }
                try Task.checkCancellation()
                let rate = (Phonon.sampleRate * HouseVoices.tape(voice)).rounded()
                let trim = Trim()
                let play: @Sendable ([Float]?) -> Void = { [weak self] samples in
                    DispatchQueue.main.async { [weak self] in
                        let sound = samples.map { trim.breath.add($0) } ?? trim.breath.end()
                        if let self, self.round == round, !sound.isEmpty { sounds.call(Sound(samples: sound, rate: rate)) }
                    }
                }
                try await phonon.speak(text) { play($0) }
                play(nil)
                ok = true
            } catch is CancellationError {
            } catch {
                NSLog("Phonon failed: %@", String(describing: error))
                failed = true
            }
            let isDone = ok, hasFailed = failed
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                if isDone {
                    self.isLoaded = true
                    self.failures.succeeded()
                }
                if hasFailed && self.failures.failed() { self.moveOn() }
                guard self.round == round else { return }
                self.task = nil
                self.idle.used()
                ends.call(isDone)
                if self.isBroken { self.onBroken?() }
                // Unless the next sentence has begun.
                if self.isUnwanted { self.unload() }
            }
        }
    }

    /// From the Neural Engine to the processor, from there to the Mac's voice.
    private func moveOn() {
        isBroken = UserDefaults.standard.bool(forKey: Self.processorKey)
        UserDefaults.standard.set(true, forKey: Self.processorKey)
        isLoaded = false
        let model = self.model
        Task { await model.drop() }
    }

    /// It stops at the next 80 ms; the next sentence waits for that by itself.
    func stop() {
        round += 1
        task?.cancel()
        task = nil
    }

    func unload() {
        isUnwanted = task != nil
        if isUnwanted || !isLoaded { return }
        isLoaded = false
        let model = self.model
        Task { await model.drop() }
    }
}

/// The pauses of one sentence. Used on the main thread only.
private final class Trim: @unchecked Sendable {
    var breath = Breath(rate: Phonon.sampleRate)
}
