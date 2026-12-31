import CoreML
import FluidAudio
import Foundation

/// Speech in: Parakeet TDT 0.6B v2, English with punctuation. It reads whole sentences, so while somebody speaks it simply
/// reads again from the beginning; that takes a tenth of a second.
final class LocalEar: SpeechIn {
    let name = "parakeet"
    private(set) var isLoaded = false
    /// Loaded now and as long as this holds, and warm: the first sentence is as fast as the others.
    var isKept = false {
        didSet { if isKept && !isLoaded { loadAndWarm() } }
    }
    private let model: Keeper<AsrManager>
    private let idle = Idle()
    private var working = 0
    /// To be unloaded when the last words are read.
    private var isUnwanted = false

    init() {
        model = Keeper { progress in
            // By itself it chooses the Neural Engine and the processor, never the graphics chip.
            let models = try await AsrModels.downloadAndLoad(version: .v2, progressHandler: { progress($0.fractionCompleted) })
            return AsrManager(config: .default, models: models)
        }
        idle.onIdle = { [weak self] in
            if self?.isKept == false { self?.unload() }
        }
    }

    static var isHere: Bool { AsrModels.modelsExist(at: AsrModels.defaultCacheDirectory(for: .v2), version: .v2) }

    private func loadAndWarm() {
        if working > 0 { return }
        Step.load.begin()
        // A second of silence takes the same way as a sentence.
        read([Float](repeating: 0, count: 16000)) { text in
            if text == nil { Step.load.cancel() } else { Step.load.end() }
        }
    }

    func load(_ progress: @escaping @Sendable (Double) -> Void) async throws {
        _ = try await model.get(progress)
        DispatchQueue.main.async { [weak self] in
            self?.isLoaded = true
            self?.idle.used()
        }
    }

    func recognizer() -> Recognizer? {
        isUnwanted = false
        idle.used()
        // Starts loading now; the sentence is kept until it is there.
        let model = self.model
        if !isLoaded { Task { _ = try? await model.get() } }
        return LocalRecognizer(self)
    }

    /// The words of a sentence at 16 kHz. Nil when the model has failed.
    fileprivate func read(_ samples: [Float], _ done: @escaping (String?) -> Void) {
        working += 1
        let answer = Callback(done)
        Task(priority: .userInitiated) { [weak self] in
            var text: String?
            do {
                text = try await self?.words(samples)
            } catch {
                NSLog("Speech recognition failed: %@", String(describing: error))
            }
            let words = text
            DispatchQueue.main.async { [weak self] in
                self?.working -= 1
                self?.isLoaded = words != nil
                self?.idle.used()
                answer.call(words)
                if self?.isUnwanted == true { self?.unload() }
            }
        }
    }

    func words(_ samples: [Float]) async throws -> String {
        // It refuses less than 0.3 s, and a little silence behind the last word helps it.
        let sound = samples + [Float](repeating: 0, count: max(4800, 16000 - samples.count))
        let manager = try await model.get()
        var state = TdtDecoderState.make(decoderLayers: await manager.decoderLayerCount)
        return try await manager.transcribe(sound, decoderState: &state).text
    }

    func unload() {
        isUnwanted = working > 0
        if isUnwanted || !isLoaded { return }
        isLoaded = false
        let model = self.model
        Task { await model.drop() }
    }
}

private final class LocalRecognizer: Recognizer {
    private let ear: LocalEar
    private var samples: [Float] = []
    /// How much of it has been read already.
    private var read = 0
    private var isReading = false
    private var isEnding = false
    private var isDropped = false

    /// The model may have to come from the disk first.
    override var patience: Double { 30 }

    init(_ ear: LocalEar) { self.ear = ear }

    override func start() { again() }

    /// Live words: every 0.7 s, and never two at a time.
    private func again() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) { [weak self] in
            guard let self, !self.isEnding, !self.isDropped else { return }
            if !self.isReading && self.samples.count - self.read > 4800 { self.look() }
            self.again()
        }
    }

    private func look() {
        isReading = true
        read = samples.count
        ear.read(samples) { [weak self] text in
            guard let self, !self.isDropped else { return }
            self.isReading = false
            if self.isEnding {
                self.last()
            } else if let text, !text.isEmpty {
                self.transcript.piece(text, isFinal: false)
                self.heard()
            }
        }
    }

    private func last() {
        ear.read(samples) { [self] text in
            if isDropped { return }
            if let text { transcript.piece(text, isFinal: false) } else {
                onProblem?(Problem(text: "The speech model has failed.", pane: nil))
            }
            close()
        }
    }

    override func feed(_ sound: Sound) { samples += sound.samples }

    override func endSound() {
        isEnding = true
        if !isReading { last() }
    }

    override func drop() {
        isDropped = true
        samples = []
    }
}

/// Hears whether somebody speaks (Silero VAD) and whether they have finished (Smart Turn). Together 18 MB. Main thread only.
final class LocalTurns {
    /// How sure it is that somebody speaks, about four times a second.
    var onVoice: ((Double) -> Void)?

    private struct Models: Sendable {
        let voice: VadManager
        let turn: MLModel
    }

    private let models: Keeper<Models>
    private let idle = Idle()
    private var waiting: [Float] = []
    private var pieces: AsyncStream<[Float]>.Continuation?

    init() {
        models = Keeper { progress in
            let voice = try await VadManager(config: VadConfig(defaultThreshold: 0.5), progressHandler: { progress($0.fractionCompleted * 0.1) })
            let folder = try await Self.fetchTurn { progress(0.1 + $0 * 0.9) }
            let configuration = MLModelConfiguration()
            configuration.computeUnits = .cpuAndNeuralEngine
            return Models(voice: voice, turn: try await MLModel.load(contentsOf: folder, configuration: configuration))
        }
        idle.onIdle = { [weak self] in
            // Hands-free uses it all the time.
            guard let self, self.pieces == nil else { return }
            let models = self.models
            Task { await models.drop() }
        }
    }

    private static func fetchTurn(_ progress: @escaping @Sendable (Double) -> Void) async throws -> URL {
        let source = "https://huggingface.co/aufklarer/Smart-Turn-v3.2-CoreML/resolve/75f069717f500947195fa1945c46ddb472559cff/smart_turn.mlmodelc/"
        let small = [
            ("analytics/coremldata.bin", "1646746d0029e78d26be065e62602d4f89e51013ec238b653adf7d7d21057f89"),
            ("coremldata.bin", "9245ac99889c9d738cba6c89da9e851fd16488bf8effbc15a109d06b401c9383"),
            ("model.mil", "41a6d9ac0f7d01d738e56ecdf4435e55f139591541b7cf1a4dba6b9ce2f1c9ef"),
        ]
        for (file, hash) in small {
            try await Download.file(source + file, sha256: hash, to: folder.appendingPathComponent(file))
        }
        try await Download.file(
            source + "weights/weight.bin", sha256: "b6295316741a0149e1fcab7cdf030e1b9bfb0eef778207accee91a2a9703a39c",
            to: folder.appendingPathComponent("weights/weight.bin"), progress: progress)
        return folder
    }

    private static let folder = Download.folder.appendingPathComponent("smart_turn.mlmodelc", isDirectory: true)
    static var isHere: Bool { FileManager.default.fileExists(atPath: folder.appendingPathComponent("weights/weight.bin").path) }

    func load(_ progress: @escaping @Sendable (Double) -> Void) async throws { _ = try await models.get(progress) }

    /// Loads them before they are needed.
    func warm() {
        idle.used()
        let models = self.models
        Task { _ = try? await Self.ask(models.get().turn, [Float](repeating: 0, count: 16000)) }
    }

    /// For the self-test: how sure it is of a voice in this sound and in silence, and that the sentence is finished.
    func test(_ samples: [Float]) async throws -> (voice: Double, silence: Double, finished: Double) {
        let models = try await self.models.get()
        func loudest(_ sound: [Float]) async throws -> Double {
            Double(try await models.voice.process(sound).map(\.probability).max() ?? 0)
        }
        let voice = try await loudest(samples)
        let silence = try await loudest([Float](repeating: 0, count: 16000))
        return (voice, silence, Double(try await Self.ask(models.turn, Array(samples.suffix(128_000)))))
    }

    /// From now on `hear` leads to `onVoice`.
    func start() {
        stop()
        let (stream, pieces) = AsyncStream<[Float]>.makeStream(bufferingPolicy: .bufferingNewest(8))
        self.pieces = pieces
        let models = self.models
        Task(priority: .userInitiated) { [weak self] in
            guard let voice = try? await models.get().voice else { return }
            var state = await voice.makeStreamState()
            for await piece in stream {
                guard let result = try? await voice.processStreamingChunk(piece, state: state) else { continue }
                state = result.state
                let sure = Double(result.probability)
                DispatchQueue.main.async { [weak self] in self?.onVoice?(sure) }
            }
        }
    }

    func stop() {
        pieces?.finish()
        pieces = nil
        waiting = []
        idle.used()
    }

    /// Sound at 16 kHz, all of it, in order.
    func hear(_ samples: [Float]) {
        guard let pieces else { return }
        waiting += samples
        while waiting.count >= VadManager.chunkSize {
            pieces.yield(Array(waiting.prefix(VadManager.chunkSize)))
            waiting.removeFirst(VadManager.chunkSize)
        }
    }

    /// Has the user finished? Nil when it can't tell. `turn` is everything they have said, at 16 kHz.
    func isFinished(_ turn: [Float], _ done: @escaping (Bool?) -> Void) {
        let last = Array(turn.suffix(128_000)), models = self.models, answer = Callback(done)
        Task(priority: .userInitiated) {
            let result = try? await Self.ask(models.get().turn, last)
            DispatchQueue.main.async { answer.call(result.map { $0 > 0.5 }) }
        }
    }

    /// The model wants 8 s: silence in front, the newest sound last.
    private static func ask(_ model: MLModel, _ samples: [Float]) async throws -> Float {
        let window = try MLMultiArray(shape: [1, 128_000], dataType: .float32)
        window.withUnsafeMutableBufferPointer(ofType: Float.self) { target, _ in
            target.update(repeating: 0)
            let start = target.count - samples.count
            for (index, sample) in samples.enumerated() { target[start + index] = sample }
        }
        let input = try MLDictionaryFeatureProvider(dictionary: ["audio": MLFeatureValue(multiArray: window)])
        let output = try await model.prediction(from: input)
        guard let value = output.featureValue(for: "probability")?.multiArrayValue else {
            throw Download.Failure(errorDescription: "Smart Turn gave no answer.")
        }
        return value[0].floatValue
    }
}
