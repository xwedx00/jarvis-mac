import AVFoundation

/// What the program does without a window, for the installer and for GitHub's Macs. Needs no microphone.
///
///     Jarvis.app/Contents/MacOS/Jarvis --get-models    downloads and prepares the speech models
///     Jarvis.app/Contents/MacOS/Jarvis --self-test     lets them speak to each other
enum Tool {
    /// Returns when there is nothing to do here; otherwise ends the program.
    static func runIfAsked() {
        let words = CommandLine.arguments.dropFirst()
        if words.contains("--get-models") { getModels() }
        if words.contains("--self-test") { selfTest() }
    }

    private static func say(_ line: String) {
        print(line)
        // Whoever reads this through a pipe wants it now.
        fflush(stdout)
    }

    // MARK: --get-models

    private static func getModels() -> Never {
        let local = LocalSpeech()
        let parts = [("speech out", local.mouthPart), ("speech in", local.earPart)]
        var told: [String: String] = [:]
        var hasFailed = false
        func look() {
            for (name, part) in parts {
                let line: String
                switch part.state {
                case .missing: continue
                case .ready: line = "\(name) ready"
                case .loading: line = part.done < 1 ? "\(name) \(Int(part.done * 100)) %" : "\(name) 100 %, preparing it for this Mac"
                }
                if told[name] != line { say(line) }
                told[name] = line
            }
            if parts.contains(where: { $0.1.state == .loading }) { return }
            // The marks have to be on the disk before the program ends.
            UserDefaults.standard.synchronize()
            exit(!hasFailed && parts.allSatisfy { $0.1.state == .ready } ? 0 : 1)
        }
        local.onProblem = { problem in
            hasFailed = true
            say("FAILED: \(problem.text) Start this again, it goes on where it stopped.")
        }
        local.onChange = look
        DispatchQueue.main.async {
            local.get()
            look()
        }
        dispatchMain()
    }

    // MARK: --self-test

    private static func selfTest() -> Never {
        DispatchQueue.main.asyncAfter(deadline: .now() + 900) {
            say("FAIL  self-test: no end after 15 minutes")
            exit(1)
        }
        Task {
            let isFine = await test()
            say(isFine ? "All parts work." : "Something does not work.")
            exit(isFine ? 0 : 1)
        }
        dispatchMain()
    }

    private static let sentence = "Jarvis is ready."

    private static func test() async -> Bool {
        var isFine = true
        func part(_ name: String, _ work: () async throws -> (Bool, String)) async {
            let start = ProcessInfo.processInfo.systemUptime
            var result: (Bool, String)
            do { result = try await work() } catch { result = (false, String(describing: error)) }
            let took = Int((ProcessInfo.processInfo.systemUptime - start) * 1000)
            if !result.0 { isFine = false }
            let label = name.padding(toLength: 20, withPad: " ", startingAt: 0)
            say("\(result.0 ? "ok  " : "FAIL")  \(label) \(took) ms, \(footprint()) MB in use  \(result.1)")
        }
        let missing = "not downloaded, run --get-models first"
        let mouth = LocalMouth(), ear = LocalEar(), turns = LocalTurns()
        var spoken: [Float] = []

        await part("load speech out") {
            guard LocalMouth.isHere else { return (false, missing) }
            try await mouth.load { _ in }
            return (true, mouth.name)
        }
        await part("speak") {
            guard LocalMouth.isHere else { return (false, missing) }
            let (samples, first) = try await mouth.sound(sentence)
            let loudness = Loudness.decibels(samples), seconds = Double(samples.count) / 24000
            guard let sound = resample(samples) else { return (false, "no sound") }
            spoken = sound
            return (loudness > -45 && seconds > 0.4 && seconds < 5,
                    String(format: "%.1f s of sound at %.0f dB, the first after %.0f ms", seconds, loudness, first * 1000))
        }
        await part("load speech in") {
            guard LocalEar.isHere else { return (false, missing) }
            try await ear.load { _ in }
            return (true, ear.name)
        }
        for name in ["understand, first", "understand, again"] {
            await part(name) {
                guard LocalEar.isHere, !spoken.isEmpty else { return (false, "nothing to listen to") }
                let heard = try await ear.words(spoken)
                let wanted = Transcript.words(sentence), got = Transcript.words(heard)
                // A name may be written in several ways, the rest may not.
                return (got.count == wanted.count && got.dropFirst() == wanted.dropFirst(), "\"\(heard)\"")
            }
        }
        await part("load turn detection") {
            guard LocalTurns.isHere else { return (false, missing) }
            try await turns.load { _ in }
            return (true, "")
        }
        await part("voice and turn") {
            guard LocalTurns.isHere, !spoken.isEmpty else { return (false, "nothing to listen to") }
            let (voice, silence, finished) = try await turns.test(spoken)
            return (voice > 0.5 && silence < 0.5 && (0...1).contains(finished),
                    String(format: "voice %.2f, silence %.2f, finished %.2f", voice, silence, finished))
        }
        return isFine
    }

    private static func resample(_ samples: [Float]) -> [Float]? {
        guard let format = AVAudioFormat(standardFormatWithSampleRate: 16000, channels: 1),
              let buffer = Resampler(to: format).convert(Sound(samples: samples, rate: 24000)) else { return nil }
        return Sound(buffer)?.samples
    }

    /// What the activity monitor shows for this program. The Neural Engine's own memory isn't in it.
    private static func footprint() -> Int {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let status = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return status == KERN_SUCCESS ? Int(info.phys_footprint / 1_048_576) : 0
    }
}
