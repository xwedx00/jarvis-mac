import Foundation
import os

/// How long the steps of a conversation take. LATENCY.md says what each one covers, what is expected and how to read them.
/// Main thread only.
enum Step: String {
    case open, notice, words, turn, text, voice, hush, mute, load

    /// Milliseconds on the M1 while the language model holds. Estimates until somebody has measured them.
    private var expected: Double {
        switch self {
        case .open: return 120
        case .notice: return 130
        case .words: return 850
        case .turn: return 400
        case .text: return 200
        case .voice: return 150
        case .hush: return 10
        case .mute: return 20
        case .load: return 1500
        }
    }

    private var signpost: StaticString {
        switch self {
        case .open: return "open"
        case .notice: return "notice"
        case .words: return "words"
        case .turn: return "turn"
        case .text: return "text"
        case .voice: return "voice"
        case .hush: return "hush"
        case .mute: return "mute"
        case .load: return "load"
        }
    }

    private static let signposter = OSSignposter(subsystem: "local.jarvis.app", category: "steps")
    private static let log = Logger(subsystem: "local.jarvis.app", category: "steps")
    private static var running: [Step: (start: Double, interval: OSSignpostIntervalState)] = [:]

    /// `ago`: it has really begun so many seconds before.
    func begin(ago: Double = 0) {
        cancel()
        let interval = Self.signposter.beginInterval(signpost)
        Self.running[self] = (ProcessInfo.processInfo.systemUptime - ago, interval)
    }

    /// Does nothing when it hasn't begun, so it can be called wherever the step may end.
    func end() {
        guard let (start, interval) = Self.running.removeValue(forKey: self) else { return }
        Self.signposter.endInterval(signpost, interval)
        let took = (ProcessInfo.processInfo.systemUptime - start) * 1000
        let line = "\(rawValue) \(Int(took)) ms, expected \(Int(expected))" + (took > expected * 1.5 ? ", SLOW" : "")
        Self.log.notice("\(line, privacy: .public)")
    }

    func cancel() {
        guard let (_, interval) = Self.running.removeValue(forKey: self) else { return }
        Self.signposter.endInterval(signpost, interval)
    }
}
