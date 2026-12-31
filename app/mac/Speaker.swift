import AVFoundation

/// Says sentences one after the other. Synthesis runs ahead of the sound, so there are no gaps. Main thread only.
final class Speaker {
    /// Speaking has begun or ended.
    var onChange: (() -> Void)?
    /// Who speaks now, and who does when that one fails.
    var out: SpeechOut {
        didSet { if out !== oldValue { startOver() } }
    }
    var fallback: SpeechOut
    var voice: VoiceInfo?
    var speed = 1.0

    /// One sentence being synthesized.
    private final class Job {
        let sentence: SpeechQueue.Sentence
        let out: SpeechOut
        var lastSign: Double
        var hasSound = false
        init(_ sentence: SpeechQueue.Sentence, out: SpeechOut, at time: Double) {
            self.sentence = sentence
            self.out = out
            lastSign = time
        }
    }

    private let audio: Audio
    private var queue = SpeechQueue()
    private var job: Job?
    private var resampler = Resampler(to: Audio.format)
    /// Counts up when the player is emptied; what was scheduled before doesn't count any more.
    private var round = 0
    private var isHeld = false
    private var wasSpeaking = false
    /// When everything scheduled will have been heard, unless it is held.
    private var soundEnds = 0.0
    private var heldSince = 0.0
    /// Sound that waits for the player to start.
    private var stock = 0.0
    private var spokenLately: [(text: String, at: Double)] = []
    private var watch: Timer?
    private var idleSince = 0.0

    init(audio: Audio, out: SpeechOut) {
        self.audio = audio
        self.out = out
        fallback = out
    }

    /// Sentences are playing or about to.
    var isSpeaking: Bool { !queue.isEmpty }
    /// The model is still writing what is being said.
    var isAnswerOpen: Bool { queue.isAnswerOpen }
    /// What the microphone may have caught of it.
    var recentText: String {
        let now = self.now
        let past = spokenLately.filter { now - $0.at < 6 }.map(\.text)
        return (past + queue.sentences.filter { $0.state != .waiting }.map(\.text)).joined(separator: " ")
    }

    private var now: Double { ProcessInfo.processInfo.systemUptime }

    // MARK: Orders

    func say(_ text: String, end: Bool) {
        if queue.isEmpty { Step.voice.begin() }
        queue.add(text, end: end)
        work()
    }

    /// What comes now belongs to a new answer, also when the end of the old one was never seen.
    func expectAnswer() { queue.expectAnswer() }

    /// The core says that this answer is over.
    func hush() {
        queue.hush()
        silence()
    }

    /// The user has taken over: drop this answer and what still arrives of it.
    func interrupt() {
        queue.interrupt()
        silence()
    }

    /// Be quiet for a moment, somebody may be speaking.
    func hold() {
        if isHeld { return }
        isHeld = true
        heldSince = now
        Step.voice.cancel()
        guard isSpeaking else { return }
        Step.hush.begin()
        audio.currentPlayer?.pause()
        Step.hush.end()
    }

    func release() {
        if !isHeld { return }
        isHeld = false
        soundEnds += now - heldSince
        if isSpeaking, let player = audio.currentPlayer, !player.isPlaying { _ = audio.play(player) }
        work()
    }

    /// The loudspeaker or the voice is another one now: what wasn't heard to its end comes again.
    func startOver() {
        empty()
        queue.startOver()
        // The new one may not be ready yet.
        DispatchQueue.main.async { [weak self] in self?.work() }
    }

    private func silence() {
        empty()
        work()
    }

    private func empty() {
        round += 1
        soundEnds = 0
        stock = 0
        dropJob()
        audio.currentPlayer?.stop()
    }

    private func dropJob() {
        job?.out.stop()
        job = nil
    }

    // MARK: Work

    private func work() {
        if job == nil, let sentence = queue.startMaking() { make(sentence, with: out) }
        if isSpeaking != wasSpeaking {
            wasSpeaking = isSpeaking
            idleSince = now
            onChange?()
        }
        if watch == nil && isSpeaking {
            let timer = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in self?.look() }
            RunLoop.main.add(timer, forMode: .common)
            watch = timer
        }
    }

    private func make(_ sentence: SpeechQueue.Sentence, with out: SpeechOut) {
        let job = Job(sentence, out: out, at: now)
        self.job = job
        resampler = Resampler(to: Audio.format)
        let voice = out === self.out ? self.voice : out.voices.first
        out.speak(sentence.text, voice: voice, speed: speed, onSound: { [weak self, weak job] sound in
            guard let self, let job, job === self.job else { return }
            job.lastSign = self.now
            job.hasSound = true
            self.play(sound)
        }, onEnd: { [weak self, weak job] ok in
            guard let self, let job, job === self.job else { return }
            self.ended(job, ok: ok)
        })
    }

    private func ended(_ job: Job, ok: Bool) {
        if !ok && !job.hasSound && job.out !== fallback {
            make(job.sentence, with: fallback)
        } else {
            finish(job)
        }
    }

    private func play(_ sound: Sound) {
        guard let buffer = resampler.convert(sound) else { return }
        schedule(buffer, isLast: false) { player, buffer in player.scheduleBuffer(buffer, completionHandler: nil) }
    }

    /// All of the sentence is there. A last bit of silence tells when it has been heard.
    private func finish(_ job: Job) {
        self.job = nil
        let id = job.sentence.id, round = self.round
        queue.made(id)
        guard let silence = Sound(samples: [Float](repeating: 0, count: 480), rate: Audio.format.sampleRate).buffer else { return }
        schedule(silence, isLast: true) { [weak self] player, buffer in
            player.scheduleBuffer(buffer, completionCallbackType: .dataPlayedBack) { [weak self] _ in
                DispatchQueue.main.async { [weak self] in
                    if let self, self.round == round { self.heard(id) }
                }
            }
        }
        work()
    }

    private func schedule(_ buffer: AVAudioPCMBuffer, isLast: Bool, _ add: (AVAudioPlayerNode, AVAudioPCMBuffer) -> Void) {
        // Counted without a loudspeaker too, so that the sentences pass and nothing waits for ever.
        let length = Double(buffer.frameLength) / buffer.format.sampleRate
        soundEnds = max(soundEnds, isHeld ? heldSince : now) + length
        guard let player = audio.player() else { return }
        add(player, buffer)
        if player.isPlaying { return }
        stock += length
        // A quarter of a second in stock, so that a busy Mac doesn't make it stutter at the start.
        if !isHeld && (isLast || stock >= 0.25) {
            stock = 0
            if audio.play(player) { Step.voice.end() }
        }
    }

    private func heard(_ id: Int) {
        for sentence in queue.sentences where sentence.id <= id { spokenLately.append((sentence.text, now)) }
        spokenLately.removeAll { now - $0.at > 6 }
        queue.heard(id)
        work()
    }

    /// Twice a second while there is something to say: nothing may get stuck.
    private func look() {
        let now = self.now
        if let job, now - job.lastSign > job.out.patience {
            job.out.stop()
            ended(job, ok: false)
        }
        if !isHeld, job == nil, soundEnds > 0, now > soundEnds + 3, let last = queue.sentences.last(where: { $0.state == .made }) {
            heard(last.id)
        }
        if !isSpeaking && now - idleSince > 8 {
            watch?.invalidate()
            watch = nil
            audio.restSpeaker()
        }
    }
}
