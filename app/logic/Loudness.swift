import Foundation

enum Loudness {
    static let silence = -120.0

    /// Root mean square of samples between -1 and 1, in decibels below full scale.
    static func decibels<Samples: Collection>(_ samples: Samples) -> Double where Samples.Element == Float {
        if samples.isEmpty { return silence }
        var sum = 0.0
        for sample in samples { sum += Double(sample) * Double(sample) }
        return decibels(rms: (sum / Double(samples.count)).squareRoot())
    }

    static func decibels(rms: Double) -> Double {
        rms > 0.000_001 ? 20 * log10(rms) : silence
    }
}

/// Turns loudness into the 0...1 that moves the ball: up at once, down softly.
struct LevelSmoother {
    private var value = 0.0
    private var peak = Loudness.silence
    private var quiet = true

    mutating func add(_ decibels: Double) { peak = max(peak, decibels) }

    /// Call about 20 times a second. Nil: nothing to send. After sound there is one last 0.
    mutating func tick() -> Double? {
        let wanted = min(1, max(0, (peak + 52) / 44))
        peak = Loudness.silence
        value = wanted > value ? value + (wanted - value) * 0.7 : value + (wanted - value) * 0.3
        if value < 0.03 {
            value = 0
            defer { quiet = true }
            return quiet ? nil : 0
        }
        quiet = false
        return (value * 100).rounded() / 100
    }
}

/// Without echo cancellation the microphone hears Jarvis. Then only what is louder than the speaker counts.
struct EchoGate {
    private var outputs: [(at: Double, decibels: Double)] = []

    mutating func output(_ decibels: Double, at time: Double) {
        outputs.append((time, decibels))
        outputs.removeAll { time - $0.at > 0.3 }
    }

    func passes(_ decibels: Double, at time: Double) -> Bool {
        let loudest = outputs.filter { time - $0.at <= 0.3 }.map(\.decibels).max() ?? Loudness.silence
        return loudest < -50 || decibels > loudest
    }
}
