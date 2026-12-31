import Foundation

/// Hands-free: decides when somebody starts and ends a sentence. Loudness alone is enough; a model that knows voices from
/// noises and one that hears whether a sentence is finished make it better.
struct TurnDetector {
    enum Action: Equatable {
        case begin
        /// A short silence. Whoever can tell should say with `judged` whether the sentence is finished.
        case pause
        /// A sentence is complete.
        case end
        /// It was a noise.
        case abandon
    }

    /// The silence that ends a sentence when nobody can say more about it.
    var pause = 0.9
    /// Somebody will answer to `.pause`.
    var asks = false
    private(set) var isOpen = false
    /// What the room sounds like when nobody speaks.
    private(set) var floor = -55.0

    private let shortPause = 0.35
    private let longPause = 2.0
    private var loudFor = 0.0
    private var quietFor = 0.0
    private var began = 0.0
    private var lastLoud = 0.0
    private var lastWords: Double?
    private var quietest = 0.0
    private var hasAsked = false
    private var isFinished: Bool?
    /// The last times a voice was looked for and found.
    private var looked: Double?
    private var found: Double?

    /// `overSpeech`: Jarvis is audible, a rest of its voice may be left, so ask for more.
    mutating func hear(_ decibels: Double, seconds: Double, at time: Double, overSpeech: Bool = false) -> Action? {
        let loud = decibels > max(floor + 9, -50) + (overSpeech ? 6 : 0)
        if decibels < floor {
            floor += (max(decibels, -75) - floor) * min(1, seconds * 6)
        } else if !loud {
            floor += min(decibels - floor, seconds * 3)
        }

        if !isOpen {
            if loud {
                loudFor += seconds
                quietFor = 0
            } else {
                quietFor += seconds
                if quietFor > 0.06 { loudFor = 0 }
            }
            if loudFor < 0.1 { return nil }
            open(at: time, decibels: decibels)
            return .begin
        }

        let knowsVoices = looked.map { time - $0 < 1 } ?? false
        let hasVoice = found.map { time - $0 < 0.4 } ?? false
        if loud && (!knowsVoices || hasVoice) {
            lastLoud = time
            hasAsked = false
            isFinished = nil
        }
        quietest = min(quietest, decibels)
        let silence = time - lastLoud

        if lastWords == nil && found == nil {
            let isNoise = knowsVoices && time - began >= 1
            return isNoise || silence >= 1.5 || time - began >= 8 ? close(.abandon) : nil
        }
        if asks && !hasAsked && silence >= shortPause {
            hasAsked = true
            return .pause
        }
        let enough = isFinished.map { $0 ? shortPause : longPause } ?? pause
        // Without a model for voices the words decide too: they lag behind the sound, so they must have settled, and a
        // loud room never falls silent.
        let settled = knowsVoices ? .infinity : lastWords.map { time - $0 } ?? .infinity
        if silence >= enough && settled >= 0.3 { return close(.end) }
        if !knowsVoices && lastWords != nil && settled >= 2.5 { return close(.end) }
        return nil
    }

    /// The recognised words have changed.
    mutating func words(at time: Double) {
        if isOpen { lastWords = time }
    }

    /// How sure the model is that somebody speaks right now, 0...1.
    mutating func voice(_ sure: Double, at time: Double) {
        looked = time
        if isOpen && sure >= 0.5 { found = time }
    }

    /// The answer to `.pause`. Too late once somebody speaks again.
    mutating func judged(finished: Bool) {
        if isOpen && hasAsked { isFinished = finished }
    }

    mutating func reset() {
        isOpen = false
        loudFor = 0
        quietFor = 0
        lastWords = nil
        found = nil
        hasAsked = false
        isFinished = nil
    }

    private mutating func open(at time: Double, decibels: Double) {
        reset()
        isOpen = true
        began = time
        lastLoud = time
        quietest = decibels
    }

    private mutating func close(_ action: Action) -> Action {
        // It never got quieter than this: that is the room, not a voice.
        floor = min(-25, max(floor, quietest))
        reset()
        return action
    }
}

/// One key for two things: hold it to talk, tap it for hands-free.
struct HoldOrTap {
    enum Release { case hold, tap }

    static let shortest = 0.3
    private var pressed: Double?

    /// False when it is down already.
    mutating func press(at time: Double) -> Bool {
        if pressed != nil { return false }
        pressed = time
        return true
    }

    mutating func release(at time: Double) -> Release? {
        guard let pressed else { return nil }
        self.pressed = nil
        return time - pressed < Self.shortest ? .tap : .hold
    }
}
