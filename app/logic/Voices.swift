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

/// The voices that come with Phonon. Why these, with the measurements: docs/VOICE.md.
enum HouseVoices {
    /// Calm British men, for the character in docs/PERSONALITY.md. The first one speaks when nothing was chosen.
    static let chosen = ["Spencer", "Reuben", "Edwin", "Hugh"]
    private static let british: Set = [
        "Alfie", "Bryony", "Edwin", "Elodie-Rose", "Freya", "Hugh", "Imogen", "Lottie", "Maeve", "Pippa", "Reuben", "Spencer", "Teddy", "Tilly", "Toby",
    ]
    /// The people, the chosen ones first. Twelve more play a part, like the ogre and the snow queen.
    static func list(_ names: [String]) -> [VoiceInfo] {
        let people = names.filter { !$0.contains(" ") && $0 != "Azgorath" && $0 != "default" }
        let first = chosen.filter(people.contains)
        return (first + people.filter { !first.contains($0) }.sorted()).map {
            VoiceInfo(id: "phonon." + $0, name: $0, language: british.contains($0) ? "en-GB" : "en-US", quality: .premium)
        }
    }

    /// How fast the sound is played, 1 being as it was made. A little less makes a voice deeper and calmer at once, and costs
    /// nothing: 0.96 is 0.7 of a semitone and 4 % slower. Far below that it sounds like a tape running down.
    static func tape(_ name: String?) -> Double {
        switch name {
        case "Spencer", "Edwin", "Hugh": return 0.96
        case "Reuben": return 0.98
        default: return 1
        }
    }
}
