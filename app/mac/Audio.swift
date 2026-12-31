import AVFoundation
import CoreAudio
import SafeSound

/// One channel of samples.
struct Sound {
    var samples: [Float]
    var rate: Double

    init(samples: [Float], rate: Double) {
        self.samples = samples
        self.rate = rate
    }

    /// The first channel of a buffer. With voice processing the microphone has up to nine, all alike.
    init?(_ buffer: AVAudioPCMBuffer) {
        let count = Int(buffer.frameLength), step = buffer.stride
        guard count > 0, buffer.format.sampleRate > 0 else { return nil }
        if let channel = buffer.floatChannelData?[0] {
            samples = (0..<count).map { channel[$0 * step] }
        } else if let channel = buffer.int16ChannelData?[0] {
            samples = (0..<count).map { Float(channel[$0 * step]) / 32768 }
        } else if let channel = buffer.int32ChannelData?[0] {
            samples = (0..<count).map { Float(channel[$0 * step]) / 2_147_483_648 }
        } else {
            return nil
        }
        rate = buffer.format.sampleRate
    }

    var buffer: AVAudioPCMBuffer? {
        guard let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count)),
              let channel = buffer.floatChannelData?[0] else { return nil }
        for (index, sample) in samples.enumerated() { channel[index] = sample }
        buffer.frameLength = AVAudioFrameCount(samples.count)
        return buffer
    }
}

/// Changes the sample rate and format of sounds that follow each other.
final class Resampler {
    let format: AVAudioFormat
    private var converter: AVAudioConverter?

    init(to format: AVAudioFormat) { self.format = format }

    func convert(_ sound: Sound) -> AVAudioPCMBuffer? {
        guard let input = sound.buffer else { return nil }
        if input.format == format { return input }
        if converter == nil || converter?.inputFormat != input.format {
            converter = AVAudioConverter(from: input.format, to: format)
            converter?.primeMethod = .none
        }
        guard let converter else { return nil }
        let frames = (Double(input.frameLength) * format.sampleRate / sound.rate).rounded(.up) + 32
        guard let output = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames)) else { return nil }
        let supply = Supply(input)
        var error: NSError?
        let status = converter.convert(to: output, error: &error) { _, status in
            guard let next = supply.take() else {
                status.pointee = .noDataNow
                return nil
            }
            status.pointee = .haveData
            return next
        }
        return status == .error || output.frameLength == 0 ? nil : output
    }

    private final class Supply {
        private var buffer: AVAudioPCMBuffer?
        init(_ buffer: AVAudioPCMBuffer) { self.buffer = buffer }
        func take() -> AVAudioPCMBuffer? {
            defer { buffer = nil }
            return buffer
        }
    }
}

/// The loudspeaker and the microphone.
///
/// Holding the key needs no echo cancellation, because Jarvis is silent then: a bare microphone, open at once. Hands-free
/// plays and listens through one engine with voice processing, so that Jarvis doesn't hear itself.
/// Main thread only; the taps hand their sound over.
final class Audio {
    enum Failure: LocalizedError {
        case noMicrophone
        case noFormat
        var errorDescription: String? {
            self == .noMicrophone ? "There is no microphone." : "The sound device can't be used."
        }
    }

    /// Everything that is played has this format.
    static let format = AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 1)!

    /// From the microphone.
    var onSound: ((Sound) -> Void)?
    /// Loudness of what is played.
    var onPlayed: ((Double) -> Void)?
    /// The loudspeaker was replaced and has forgotten what it had to play.
    var onSpeakerLost: (() -> Void)?
    /// The microphone is gone and could not be opened again.
    var onMicrophoneLost: ((Error) -> Void)?

    private final class Machine {
        let engine = AVAudioEngine()
        var player: AVAudioPlayerNode?
        /// Asking an engine for its input node creates one, so remember who has a microphone.
        var listens = false
        /// What the microphone delivered when the tap was made. Another device needs another tap.
        var heard: AVAudioFormat?
        var observer: NSObjectProtocol?
    }

    private var speaker: Machine?
    private var microphone: Machine?
    /// A bare microphone that only has to be started. It hears nothing until then.
    private var prepared: Machine?
    private var isHandsFree = false
    private var repairs: [Double] = []
    private var lastSound = 0.0
    private var watchdog: Timer?

    /// The microphone does not hear what is played here.
    var cancelsEcho: Bool { microphone != nil && microphone === speaker }
    var isMicrophoneOpen: Bool { microphone != nil }
    /// Opened with the wish to play and listen at the same time.
    var isOpenForBoth: Bool { microphone != nil && isHandsFree }

    /// There is a microphone, even if it isn't ready yet.
    static var hasMicrophone: Bool { AVCaptureDevice.default(for: .audio) != nil }

    /// Opening the microphone of wireless headphones takes their good sound away.
    static var isWireless: Bool {
        [kAudioHardwarePropertyDefaultInputDevice, kAudioHardwarePropertyDefaultOutputDevice].contains { selector in
            var device = AudioDeviceID(0), transport = UInt32(0)
            var size = UInt32(MemoryLayout<AudioDeviceID>.size)
            var address = AudioObjectPropertyAddress(
                mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
            guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device) == noErr
            else { return false }
            address.mSelector = kAudioDevicePropertyTransportType
            size = UInt32(MemoryLayout<UInt32>.size)
            guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, &transport) == noErr else { return false }
            return transport == kAudioDeviceTransportTypeBluetooth || transport == kAudioDeviceTransportTypeBluetoothLE
        }
    }

    // MARK: Microphone

    func openMicrophone(handsFree: Bool) throws {
        closeMicrophone()
        lastSound = now
        defer { if microphone != nil { startWatchdog() } }
        isHandsFree = handsFree
        if handsFree { close(&prepared) }
        if handsFree, let both = try? makeBoth() {
            let hadSpeaker = speaker != nil
            close(&speaker)
            speaker = both
            microphone = both
            if hadSpeaker { onSpeakerLost?() }
            return
        }
        // Without voice processing the caller compares the loudness instead.
        if let ready = prepared {
            prepared = nil
            var machine: Machine? = ready
            // The side of the device. The other side keeps its old value when the device changes.
            if ready.engine.inputNode.inputFormat(forBus: 0) == ready.heard, (try? SafeSound.start(ready.engine)) != nil {
                microphone = ready
                return
            }
            close(&machine)
        }
        let machine = try makeMicrophone()
        try start(machine)
        microphone = machine
    }

    /// Does everything that can be done before the microphone is wanted. Only with the user's permission for it.
    func prepareMicrophone() {
        if prepared == nil && microphone == nil { prepared = try? makeMicrophone() }
    }

    /// Deaf at once, while Jarvis goes on speaking through the same engine. macOS still shows its orange dot, so the
    /// microphone should be closed when Jarvis has finished.
    func setDeaf(_ isDeaf: Bool) {
        guard cancelsEcho, let input = microphone?.engine.inputNode, input.isVoiceProcessingInputMuted != isDeaf else { return }
        input.isVoiceProcessingInputMuted = isDeaf
        lastSound = now
    }

    func closeMicrophone() {
        watchdog?.invalidate()
        watchdog = nil
        guard microphone != nil else { return }
        if cancelsEcho {
            microphone = nil
            close(&speaker)
            onSpeakerLost?()
        } else {
            close(&microphone)
        }
    }

    private func makeMicrophone() throws -> Machine {
        let machine = Machine()
        // The tap wants exactly what the device delivers.
        try listen(machine, as: machine.engine.inputNode.inputFormat(forBus: 0))
        watch(machine)
        machine.engine.prepare()
        return machine
    }

    private func makeBoth() throws -> Machine {
        let machine = Machine()
        let engine = machine.engine, input = engine.inputNode
        try input.setVoiceProcessingEnabled(true)
        // Leave the user's music as loud as the system allows.
        input.voiceProcessingOtherAudioDuckingConfiguration =
            AVAudioVoiceProcessingOtherAudioDuckingConfiguration(enableAdvancedDucking: false, duckingLevel: .min)
        // Both sides of the voice processing unit need the same rate, or the engine doesn't start (-10875).
        let rate = input.outputFormat(forBus: 0).sampleRate
        guard rate > 0, let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1) else { throw Failure.noMicrophone }
        try SafeSound.connect(engine.mainMixerNode, to: engine.outputNode, in: engine, format: format)
        try listen(machine, as: input.outputFormat(forBus: 0))
        try addPlayer(machine)
        watch(machine)
        try start(machine)
        return machine
    }

    private func listen(_ machine: Machine, as format: AVAudioFormat) throws {
        let input = machine.engine.inputNode
        guard format.sampleRate > 0, format.channelCount > 0 else { throw Failure.noMicrophone }
        machine.heard = input.inputFormat(forBus: 0)
        try SafeSound.tap(input, frames: 1024, format: format) { [weak self, weak machine] buffer, _ in
            guard let sound = Sound(buffer) else { return }
            DispatchQueue.main.async { [weak self, weak machine] in
                guard let self, let machine, machine === self.microphone else { return }
                self.lastSound = self.now
                self.onSound?(sound)
            }
        }
        machine.listens = true
    }

    // MARK: Loudspeaker

    /// A player in a running engine, or nil when there is nothing to play with.
    func player() -> AVAudioPlayerNode? {
        if let speaker, speaker.engine.isRunning { return speaker.player }
        // The hands-free engine is repaired as a whole, see `changed`.
        if cancelsEcho { return nil }
        close(&speaker)
        let machine = Machine()
        do {
            try addPlayer(machine)
            watch(machine)
            try start(machine)
        } catch {
            var failed: Machine? = machine
            close(&failed)
            return nil
        }
        speaker = machine
        return machine.player
    }

    /// The player if there is one already.
    var currentPlayer: AVAudioPlayerNode? {
        guard let speaker, speaker.engine.isRunning else { return nil }
        return speaker.player
    }

    /// Nothing to say for a while: let the sound device sleep.
    func restSpeaker() {
        if !cancelsEcho { close(&speaker) }
    }

    /// False when the device has gone in this very moment; `onSpeakerLost` follows then.
    func play(_ player: AVAudioPlayerNode) -> Bool { (try? SafeSound.play(player)) != nil }

    private func addPlayer(_ machine: Machine) throws {
        let player = AVAudioPlayerNode()
        machine.player = player
        machine.engine.attach(player)
        let mixer = machine.engine.mainMixerNode
        try SafeSound.connect(player, to: mixer, in: machine.engine, format: Self.format)
        try SafeSound.tap(mixer, frames: 1024, format: nil) { [weak self] buffer, _ in
            guard let sound = Sound(buffer) else { return }
            let decibels = Loudness.decibels(sound.samples)
            DispatchQueue.main.async { [weak self] in self?.onPlayed?(decibels) }
        }
    }

    // MARK: Engines

    private var now: Double { ProcessInfo.processInfo.systemUptime }

    private func start(_ machine: Machine) throws { try SafeSound.start(machine.engine) }

    private func watch(_ machine: Machine) {
        // Without a queue. With the main one the engine would wait for the main thread, and that may be waiting for the engine
        // because it stops it: both for ever.
        machine.observer = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: machine.engine, queue: nil
        ) { [weak self, weak machine] _ in
            // Headphones come and go in several steps.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self, weak machine] in
                if let self, let machine { self.changed(machine) }
            }
        }
    }

    /// After sleep an engine may say that it runs and deliver nothing. The clock used here stands still during sleep.
    private func startWatchdog() {
        watchdog?.invalidate()
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            guard let self, let microphone = self.microphone, self.now - self.lastSound > 2 else { return }
            self.repair(microphone)
        }
        RunLoop.main.add(timer, forMode: .common)
        watchdog = timer
    }

    private func changed(_ machine: Machine) {
        if machine === prepared {
            close(&prepared)
            return prepareMicrophone()
        }
        guard machine === speaker || machine === microphone, !machine.engine.isRunning else { return }
        repair(machine)
    }

    private func repair(_ machine: Machine) {
        let now = self.now
        repairs.removeAll { now - $0 > 20 }
        repairs.append(now)
        if machine === microphone {
            do {
                if repairs.count > 5 { throw Failure.noFormat }
                try openMicrophone(handsFree: isHandsFree)
            } catch {
                closeMicrophone()
                onMicrophoneLost?(error)
            }
        } else {
            close(&speaker)
            if repairs.count <= 5 { onSpeakerLost?() }
        }
    }

    private func close(_ machine: inout Machine?) {
        guard let old = machine else { return }
        machine = nil
        if let observer = old.observer { NotificationCenter.default.removeObserver(observer) }
        if let player = old.player {
            player.stop()
            old.engine.mainMixerNode.removeTap(onBus: 0)
        }
        if old.listens { old.engine.inputNode.removeTap(onBus: 0) }
        old.engine.stop()
        // Its end may take a while, and nobody should wait for that.
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 1) { withExtendedLifetime(old) {} }
    }
}
