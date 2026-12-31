import CryptoKit
import Foundation

/// Our own models for speech, on the Neural Engine and the processor: the graphics chip belongs to the language model.
/// docs/VOICE.md says why these. They are downloaded only when the user says so, loaded at the first use, and unloaded when
/// nobody has spoken for ten minutes or when memory gets short. Main thread only.
final class LocalSpeech {
    /// The state or the progress of the download has changed.
    var onChange: (() -> Void)?
    /// A model couldn't be downloaded or loaded.
    var onProblem: ((Problem) -> Void)?

    private let ear = LocalEar()
    private let mouth = LocalMouth()
    private let turns = LocalTurns()
    /// The parts by name, for the command line.
    let earPart: LocalPart
    let mouthPart: LocalPart
    private var rule = MemoryRule()
    /// Somebody may speak at any moment.
    private var isEarWanted = false

    init() {
        let ear = self.ear, mouth = self.mouth, turns = self.turns
        earPart = LocalPart(id: "parakeet-v2+silero-6+smart-turn-3.2", isHere: LocalEar.isHere && LocalTurns.isHere) { progress in
            // The two small ones first: they are 4 % of it.
            try await turns.load { progress($0 * 0.04) }
            try await ear.load { progress(0.04 + $0 * 0.96) }
        }
        mouthPart = LocalPart(id: "phonon-31m-en-0.10.2", isHere: LocalMouth.isHere) { try await mouth.load($0) }
        mouth.onBroken = { [weak self] in self?.onChange?() }
        for part in [earPart, mouthPart] {
            part.onChange = { [weak self] in
                self?.keepEar()
                self?.onChange?()
            }
            part.onProblem = { [weak self] in self?.onProblem?($0) }
        }
    }

    /// Nil: use the Mac's own for now. Not when memory is short: the core frees some when the microphone opens, and the Mac's
    /// recognition may never have been allowed.
    var input: SpeechIn? { earPart.state == .ready ? ear : nil }
    var output: SpeechOut? { mouthPart.state == .ready && !mouth.isBroken ? mouth : nil }
    /// Hears whether somebody speaks and whether they have finished.
    var turnSense: LocalTurns? { earPart.state == .ready ? turns : nil }

    /// The `models` field of the `native` event.
    var states: [String: Any] {
        var progress: Any = NSNull()
        if earPart.state == .loading || mouthPart.state == .loading {
            // By their share of the bytes.
            progress = ((earPart.done * 0.83 + mouthPart.done * 0.17) * 100).rounded() / 100
        }
        return ["speechIn": earPart.state.rawValue, "speechOut": mouthPart.state.rawValue, "progress": progress]
    }

    /// One after the other: preparing them takes memory. The voice first, it is small.
    func get() {
        let first = mouthPart.get(after: nil)
        earPart.get(after: first)
    }

    /// The level of the core's `memory` event.
    func memory(_ level: String) {
        rule.level(level, at: now)
        // The voice is back within half a second.
        if rule.isShort { mouth.unload() }
        keepEar()
        if level == "parked" {
            DispatchQueue.main.asyncAfter(deadline: .now() + MemoryRule.patience + 1) { [weak self] in self?.keepEar() }
        }
    }

    private var now: Double { ProcessInfo.processInfo.systemUptime }

    /// While the window is open recognition stays loaded, so that nobody waits for it.
    func wantEar(_ isWanted: Bool) {
        isEarWanted = isWanted
        keepEar()
    }

    private func keepEar() {
        let hasRoom = rule.keepsRecognition(at: now)
        if !hasRoom { ear.unload() }
        let isKept = isEarWanted && hasRoom && earPart.state == .ready
        if isKept == ear.isKept { return }
        ear.isKept = isKept
        if isKept { turns.warm() }
    }
}

/// Remembers whether models are on this Mac, and downloads them once.
final class LocalPart {
    enum State: String {
        /// Not on this Mac.
        case missing
        /// Being downloaded and prepared.
        case loading
        /// On this Mac; loads by itself when it is needed.
        case ready
    }

    typealias Load = @Sendable (_ progress: @escaping @Sendable (Double) -> Void) async throws -> Void

    private(set) var state: State
    /// 0...1, how much of it is here.
    private(set) var done: Double
    var onChange: (() -> Void)?
    var onProblem: ((Problem) -> Void)?
    private let key: String
    private let load: Load

    /// `id` names exactly these models, so that another choice is downloaded again.
    /// `isHere`: its files are where they should be.
    init(id: String, isHere: Bool, load: @escaping Load) {
        key = "models." + id
        self.load = load
        state = isHere && UserDefaults.standard.bool(forKey: key) ? .ready : .missing
        done = state == .ready ? 1 : 0
    }

    /// Downloads what is missing and loads it once. The first time takes minutes: the Mac translates the models for its
    /// Neural Engine, and nobody should have to wait for that in a conversation.
    @discardableResult
    func get(after other: Task<Void, Never>?) -> Task<Void, Never>? {
        guard state == .missing else { return nil }
        state = .loading
        done = 0
        onChange?()
        let load = self.load
        return Task { [weak self] in
            await other?.value
            var failure: String?
            do {
                try await load { [weak self] done in
                    DispatchQueue.main.async { [weak self] in self?.reached(done) }
                }
            } catch {
                failure = "\((error as? LocalizedError)?.errorDescription ?? String(describing: error))"
            }
            let problem = failure
            DispatchQueue.main.async { [weak self] in self?.ended(problem) }
        }
    }

    private func reached(_ share: Double) {
        guard state == .loading, share >= done + 0.01 else { return }
        done = min(1, share)
        onChange?()
    }

    private func ended(_ failure: String?) {
        done = failure == nil ? 1 : 0
        state = failure == nil ? .ready : .missing
        if let failure {
            onProblem?(Problem(text: "The speech models could not be set up: \(failure)", pane: nil))
        } else {
            UserDefaults.standard.set(true, forKey: key)
        }
        onChange?()
    }
}

/// Calls back when something wasn't used for ten minutes. Main thread only.
final class Idle {
    var onIdle: (() -> Void)?
    private var last = 0.0
    private var isWaiting = false
    private let limit = 600.0

    func used() {
        last = ProcessInfo.processInfo.systemUptime
        if !isWaiting { wait(limit) }
    }

    private func wait(_ seconds: Double) {
        isWaiting = true
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { [weak self] in
            guard let self else { return }
            let left = self.last + self.limit - ProcessInfo.processInfo.systemUptime
            if left > 1 { return self.wait(left) }
            self.isWaiting = false
            self.onIdle?()
        }
    }
}

/// Loads a model at the first use, once, also when two ask at the same time. Who is working with it keeps it alive.
actor Keeper<Model: Sendable> {
    typealias Make = @Sendable (_ progress: @escaping @Sendable (Double) -> Void) async throws -> Model

    private let make: Make
    private var loading: Task<Model, Error>?

    init(_ make: @escaping Make) { self.make = make }

    func get(_ progress: @escaping @Sendable (Double) -> Void = { _ in }) async throws -> Model {
        let make = self.make
        let task = loading ?? Task { try await make(progress) }
        loading = task
        do {
            return try await task.value
        } catch {
            if loading == task { loading = nil }
            throw error
        }
    }

    func drop() { loading = nil }
}

/// A file from the web that must be exactly the one we know.
enum Download {
    struct Failure: LocalizedError {
        let errorDescription: String?
    }

    /// Where the app keeps the models it fetches itself.
    static var folder: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Jarvis/models", isDirectory: true)
    }

    static func file(_ address: String, sha256: String, to target: URL, progress: @escaping @Sendable (Double) -> Void = { _ in }) async throws {
        let files = FileManager.default
        if files.fileExists(atPath: target.path), try hash(target) == sha256 { return progress(1) }
        guard let url = URL(string: address) else { throw Failure(errorDescription: "A wrong address: \(address)") }
        try files.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        let (temporary, response) = try await fetch(url, rest: target.appendingPathExtension("rest"), watcher: Watcher(progress))
        defer { try? files.removeItem(at: temporary) }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 || status == 206 else { throw Failure(errorDescription: "\(url.lastPathComponent) was refused (\(status)).") }
        guard try hash(temporary) == sha256 else { throw Failure(errorDescription: "\(url.lastPathComponent) is not the file it should be.") }
        try? files.removeItem(at: target)
        try files.moveItem(at: temporary, to: target)
    }

    /// Goes on where it was interrupted; what is needed for that lies in the file `rest`, also for the next start.
    private static func fetch(_ url: URL, rest: URL, watcher: Watcher) async throws -> (URL, URLResponse) {
        var tries = 0
        while true {
            tries += 1
            do {
                let old = try? Data(contentsOf: rest)
                try? FileManager.default.removeItem(at: rest)
                if let old { return try await URLSession.shared.download(resumeFrom: old, delegate: watcher) }
                return try await URLSession.shared.download(from: url, delegate: watcher)
            } catch {
                if let left = (error as NSError).userInfo[NSURLSessionDownloadTaskResumeData] as? Data { try? left.write(to: rest) }
                if tries == 5 || error is CancellationError { throw error }
                try await Task.sleep(nanoseconds: 3_000_000_000)
            }
        }
    }

    private static func hash(_ file: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        var hash = SHA256()
        while let part = try handle.read(upToCount: 4 << 20), !part.isEmpty { hash.update(data: part) }
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }

    /// The calls about written bytes don't come for a download that is awaited, but its task has a progress.
    private final class Watcher: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
        private let progress: @Sendable (Double) -> Void
        private var observation: NSKeyValueObservation?
        init(_ progress: @escaping @Sendable (Double) -> Void) { self.progress = progress }

        func urlSession(_ session: URLSession, didCreateTask task: URLSessionTask) {
            let progress = self.progress
            observation = task.progress.observe(\.fractionCompleted) { now, _ in progress(now.fractionCompleted) }
        }
    }
}
