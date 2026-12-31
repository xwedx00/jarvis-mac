import Foundation

/// The pause between two sentences. Phonon puts about 0.15 s of silence before a sentence and 0.65 s after it; together with the
/// next one that is a hole, and the 0.15 s only make the answer later. This cuts both to a natural length while the sound is
/// still arriving. Pauses inside a sentence stay as they are.
struct Breath {
    /// Seconds of silence that stay before and after a sentence.
    var before = 0.04
    var after = 0.5
    let rate: Double
    /// Below this a hundredth of a second counts as silence: about 48 dB under the loudest possible sound.
    private let silence: Float = 0.004
    private var hasBegun = false
    /// Silence that is only passed on when something follows it.
    private var held: [Float] = []
    private var rest: [Float] = []
    private var quiet = 0

    init(rate: Double) { self.rate = rate }

    mutating func add(_ samples: [Float]) -> [Float] {
        rest += samples
        let step = Int(rate / 100)
        var out: [Float] = [], start = 0
        while start + step <= rest.count {
            let block = rest[start..<start + step]
            start += step
            let power = block.reduce(0) { $0 + $1 * $1 } / Float(step)
            if power >= silence * silence {
                if !hasBegun { held = Array(held.suffix(Int(before * rate))) }
                hasBegun = true
                out += held
                out += block
                held = []
                quiet = 0
            } else if hasBegun && quiet < Int(after * rate) {
                quiet += step
                out += block
            } else {
                held += block
            }
        }
        rest.removeFirst(start)
        return out
    }

    /// The last hundredth of a second. What is still held back is dropped.
    mutating func end() -> [Float] {
        defer { rest = []; held = [] }
        return hasBegun && quiet < Int(after * rate) ? rest : []
    }
}
