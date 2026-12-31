import Foundation

/// The sentences Jarvis still has to say: which one to synthesize next, which are over, which to drop.
struct SpeechQueue {
    struct Sentence: Equatable {
        let id: Int
        let text: String
        fileprivate(set) var state = State.waiting
    }

    enum State { case waiting, making, made }

    /// So many sentences may be ready before they are heard.
    var ahead = 3
    private(set) var sentences: [Sentence] = []
    private var isEndMissing = false
    private var isDropping = false
    private var nextID = 1

    var isEmpty: Bool { sentences.isEmpty }
    /// More sentences of what is being said will come.
    var isAnswerOpen: Bool { isEndMissing && !isDropping }

    /// A `say` event.
    mutating func add(_ text: String, end: Bool) {
        isEndMissing = !end
        if isDropping {
            if end { isDropping = false }
            return
        }
        let spoken = SpokenText.clean(text)
        if spoken.isEmpty { return }
        sentences.append(Sentence(id: nextID, text: spoken))
        nextID += 1
    }

    /// The next sentence to synthesize; one at a time, in order.
    mutating func startMaking() -> Sentence? {
        if sentences.contains(where: { $0.state == .making }) { return nil }
        guard let index = sentences.firstIndex(where: { $0.state == .waiting }), index < ahead else { return nil }
        sentences[index].state = .making
        return sentences[index]
    }

    mutating func made(_ id: Int) {
        guard let index = sentences.firstIndex(where: { $0.id == id }) else { return }
        sentences[index].state = .made
    }

    /// It was heard to its end, and so was everything before it.
    mutating func heard(_ id: Int) {
        sentences.removeAll { $0.id <= id }
    }

    /// A `hush` event: this answer is over.
    mutating func hush() {
        sentences = []
        isEndMissing = false
        isDropping = false
    }

    /// What comes now belongs to a new answer.
    mutating func expectAnswer() { isDropping = false }

    /// The user speaks: forget the answer, also what still arrives of it.
    mutating func interrupt() {
        sentences = []
        isDropping = isEndMissing
    }

    /// The loudspeaker has changed: say again what wasn't heard to its end.
    mutating func startOver() {
        for index in sentences.indices { sentences[index].state = .waiting }
    }
}

enum SpokenText {
    /// Takes out signs that are for the eye only.
    static func clean(_ text: String) -> String {
        var out = ""
        var previous: Character = "\n"
        for character in text {
            switch character {
            case "*", "`", "#", "|", "~": continue
            case "_" where !(previous.isLetter || previous.isNumber): continue
            default: break
            }
            let next: Character = character.isWhitespace ? " " : character
            if next == " " && (previous == " " || out.isEmpty) { continue }
            out.append(next)
            previous = next
        }
        let trimmed = out.trimmingCharacters(in: .whitespaces)
        return trimmed.contains(where: { $0.isLetter || $0.isNumber }) ? trimmed : ""
    }

    /// 1 is normal, 2 about twice as fast. The synthesizer's own scale is 0...1 with 0.5 as normal and not linear.
    static func synthesizerRate(_ speed: Double) -> Float {
        let speed = min(2, max(0.5, speed))
        return Float(speed >= 1 ? 0.5 + (speed - 1) * 0.15 : 0.5 - (1 - speed) * 0.4)
    }
}
