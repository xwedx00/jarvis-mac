import Foundation

/// Puts the pieces of one spoken sentence together.
struct Transcript {
    private var settled = ""
    private var moving = ""

    var text: String { Self.join(settled, moving) }

    /// A recogniser that says itself which piece is final.
    mutating func piece(_ text: String, isFinal: Bool) {
        if isFinal {
            settled = Self.join(settled, text)
            moving = ""
        } else {
            moving = text
        }
    }

    /// A recogniser that sends the whole text each time. After a pause some versions start again
    /// at nothing; what was there before is kept then.
    mutating func whole(_ text: String) {
        let old = Self.words(moving), new = Self.words(text)
        if old.count >= 3 && new.count * 2 <= old.count && !new.isEmpty && old.first != new.first {
            settled = Self.join(settled, moving)
        }
        if !new.isEmpty || moving.isEmpty { moving = text }
    }

    private static func join(_ a: String, _ b: String) -> String {
        let a = a.trimmingCharacters(in: .whitespacesAndNewlines)
        let b = b.trimmingCharacters(in: .whitespacesAndNewlines)
        return a.isEmpty ? b : b.isEmpty ? a : a + " " + b
    }

    static func words(_ text: String) -> [String] {
        text.lowercased().split { !($0.isLetter || $0.isNumber || $0 == "'") }.map(String.init)
    }
}

/// Did the microphone hear a person or Jarvis itself?
enum Echo: Equatable {
    case person, jarvis, unclear

    static func judge(_ heard: String, spoken: String) -> Echo {
        let heard = Transcript.words(heard), spoken = Transcript.words(spoken)
        if heard.isEmpty { return .unclear }
        if spoken.isEmpty { return .person }
        if heard.count == 1 { return spoken.contains(heard[0]) ? .unclear : .person }
        if spoken.count >= heard.count {
            for start in 0...(spoken.count - heard.count) where Array(spoken[start..<(start + heard.count)]) == heard {
                return .jarvis
            }
        }
        let known = Set(spoken)
        let same = heard.filter(known.contains).count
        return heard.count >= 4 && Double(same) >= 0.8 * Double(heard.count) ? .jarvis : .person
    }
}
