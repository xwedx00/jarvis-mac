import Foundation

struct VoiceInfo: Equatable {
    enum Quality: Int { case standard = 1, enhanced = 2, premium = 3 }

    var id: String
    var name: String
    var language: String
    var quality: Quality
    var isJoke = false

    var qualityName: String {
        switch quality {
        case .premium: return "premium"
        case .enhanced: return "enhanced"
        case .standard: return "default"
        }
    }

    /// Small synthetic voices for screen readers, kept in the list but never the best.
    fileprivate var isRobot: Bool {
        id.hasPrefix("com.apple.eloquence.") || id.hasPrefix("com.apple.speech.synthesis.voice.")
    }
}

enum VoiceRanking {
    /// "en" of "en-US" or "en_US".
    static func base(_ language: String) -> String {
        language.split { $0 == "-" || $0 == "_" }.first.map { $0.lowercased() } ?? ""
    }

    /// The voices of a language, best first: quality, then the same region, then the name.
    static func sorted(_ voices: [VoiceInfo], for language: String) -> [VoiceInfo] {
        let region = language.replacingOccurrences(of: "_", with: "-").lowercased()
        func order(_ voice: VoiceInfo) -> (Int, Int, Int) {
            (voice.isRobot ? 1 : 0, -voice.quality.rawValue, voice.language.lowercased() == region ? 0 : 1)
        }
        return voices
            .filter { !$0.isJoke && base($0.language) == base(language) }
            .sorted { a, b in
                let x = order(a), y = order(b)
                return x != y ? x < y : (a.name, a.id) < (b.name, b.id)
            }
    }
}
