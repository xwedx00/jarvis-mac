// Tests of ../logic, without a test framework, so that they run on Linux too: app/tests/run.sh
import Foundation

var failures = 0

func check(_ ok: Bool, _ what: String, line: Int = #line) {
    if !ok { failures += 1; print("FAILED line \(line): \(what)") }
}

func same<T: Equatable>(_ got: T, _ wanted: T, _ what: String, line: Int = #line) {
    check(got == wanted, "\(what): got \(got), wanted \(wanted)", line: line)
}

// MARK: Events

do {
    typealias Event = EventStreamParser.Event
    let stream = "retry: 100\n: hello\n\nid: 7\ndata: {\"a\":\"ü€\"}\n\nid:8\r\ndata:one\r\ndata: two\r\n\r\ndata: lost"
    let wanted = [Event(id: "7", data: "{\"a\":\"ü€\"}"), Event(id: "8", data: "one\ntwo")]
    var whole = EventStreamParser()
    same(whole.feed(Array(stream.utf8)), wanted, "one chunk")
    for size in 1...5 {
        var parser = EventStreamParser()
        var got: [Event] = []
        let bytes = Array(stream.utf8)
        for start in stride(from: 0, to: bytes.count, by: size) {
            got += parser.feed(bytes[start..<min(start + size, bytes.count)])
        }
        same(got, wanted, "chunks of \(size)")
    }
}

// MARK: Loudness

do {
    same(Loudness.decibels([Float]()), Loudness.silence, "no samples")
    check(abs(Loudness.decibels([Float](repeating: 0.1, count: 64)) + 20) < 0.01, "0.1 is -20 dB")
    var smoother = LevelSmoother()
    check(smoother.tick() == nil, "silence sends nothing")
    var last = 0.0
    for _ in 0..<5 { smoother.add(-15); last = smoother.tick() ?? 0 }
    check(last > 0.7 && last <= 1, "a voice moves the ball, got \(last)")
    var sent: [Double] = []
    for _ in 0..<60 { if let value = smoother.tick() { sent.append(value) } }
    check(sent.count < 20, "silence ends it soon")
    same(sent.last, 0, "one last zero")
    same(sent.filter { $0 == 0 }.count, 1, "only one")

    var gate = EchoGate()
    check(gate.passes(-40, at: 0), "nothing plays")
    gate.output(-20, at: 1)
    check(!gate.passes(-30, at: 1.1), "quieter than the speaker")
    check(gate.passes(-15, at: 1.1), "louder than the speaker")
    check(gate.passes(-30, at: 1.5), "over after a moment")
}

// MARK: Turns

struct Room {
    var detector = TurnDetector()
    var time = 0.0
    var actions: [(TurnDetector.Action, Double)] = []
    /// There is a model for voices, and one that gives this answer to every pause.
    var voices = false
    var finished: Bool?

    /// Words arrive every 0.3 s while `talking`, the last ones 0.4 s after the sound.
    mutating func play(_ decibels: Double, for seconds: Double, talking: Bool = false, voice: Bool = false, over: Bool = false) {
        let step = 0.02, end = time + seconds
        var nextWords = time + 0.4, nextVoice = time + 0.26
        while time < end - 0.001 {
            time += step
            if talking && time >= nextWords { detector.words(at: time); nextWords += 0.3 }
            if voices && time >= nextVoice { detector.voice(voice ? 0.9 : 0.1, at: time); nextVoice += 0.26 }
            if let action = detector.hear(decibels, seconds: step, at: time, overSpeech: over) { actions.append((action, time))
                if action == .pause, let finished { detector.judged(finished: finished) }
            }
        }
    }
}

do {
    var room = Room()
    room.play(-62, for: 3)
    check(room.actions.isEmpty, "a quiet room")
    room.play(-25, for: 1.5, talking: true)
    same(room.actions.map(\.0), [.begin], "speech begins")
    check(room.actions[0].1 - 3 <= 0.13, "noticed within 0.13 s, got \(room.actions[0].1 - 3)")
    room.play(-62, for: 0.6)
    same(room.actions.count, 1, "a short pause ends nothing")
    room.play(-25, for: 1, talking: true)
    let silent = room.time
    room.play(-62, for: 2)
    same(room.actions.map(\.0), [.begin, .end], "a pause ends the sentence")
    check(abs(room.actions[1].1 - silent - 0.9) < 0.05, "after 0.9 s, got \(room.actions[1].1 - silent)")

    var knock = Room()
    knock.play(-60, for: 1)
    knock.play(-20, for: 0.05)
    knock.play(-60, for: 1)
    check(knock.actions.isEmpty, "a knock is no speech")
    knock.play(-20, for: 0.4)
    knock.play(-60, for: 2)
    same(knock.actions.map(\.0), [.begin, .abandon], "a noise without words")

    var fan = Room()
    fan.play(-60, for: 1)
    fan.play(-35, for: 30)
    same(fan.actions.map(\.0), [.begin, .abandon], "a fan is learned after one mistake")
    fan.play(-18, for: 1, talking: true)
    fan.play(-35, for: 2)
    same(fan.actions.map(\.0), [.begin, .abandon, .begin, .end], "speech over the fan")

    var party = Room()
    party.play(-60, for: 1)
    party.play(-25, for: 2, talking: true)
    party.play(-26, for: 4)
    same(party.actions.map(\.0).prefix(2), [.begin, .end], "words end it in a loud room")

    var rest = Room()
    rest.play(-60, for: 2)
    rest.play(-46, for: 1, over: true)
    check(rest.actions.isEmpty, "a rest of the echo doesn't interrupt")
    rest.play(-25, for: 0.3, over: true)
    same(rest.actions.map(\.0), [.begin], "a voice does")

    // With the two models: voices known from noises, and finished sentences from thinking pauses.
    func smart(finished: Bool) -> Room {
        var room = Room()
        room.detector.asks = true
        room.voices = true
        room.finished = finished
        return room
    }
    var clear = smart(finished: true)
    clear.play(-60, for: 1)
    clear.play(-25, for: 1, voice: true)
    let ended = clear.time
    clear.play(-60, for: 2)
    same(clear.actions.map(\.0), [.begin, .pause, .end], "a finished sentence needs no words")
    check(clear.actions[2].1 - ended < 0.5, "and ends fast, got \(clear.actions[2].1 - ended)")

    var thinking = smart(finished: false)
    thinking.play(-60, for: 1)
    thinking.play(-25, for: 1, voice: true)
    thinking.play(-60, for: 1.5)
    same(thinking.actions.map(\.0), [.begin, .pause], "a pause to think")
    thinking.play(-25, for: 1, voice: true)
    thinking.play(-60, for: 1)
    same(thinking.actions.map(\.0), [.begin, .pause, .pause], "asked again after more words")
    thinking.play(-60, for: 1.5)
    same(thinking.actions.last?.0, .end, "but not for ever")

    var dog = smart(finished: true)
    dog.play(-60, for: 1)
    dog.play(-20, for: 3)
    same(dog.actions.first.map(\.0), .begin, "a loud noise")
    same(dog.actions.dropFirst().first.map(\.0), .abandon, "isn't a voice")
    check(dog.actions[1].1 < 2.2, "found out within a second")

    var traffic = smart(finished: true)
    traffic.play(-60, for: 1)
    traffic.play(-25, for: 1, voice: true)
    traffic.play(-32, for: 1)
    same(traffic.actions.map(\.0), [.begin, .pause, .end], "speech ends although the room stays loud")

    var key = HoldOrTap()
    check(key.press(at: 1) && !key.press(at: 1.1), "pressed once")
    same(key.release(at: 1.2), .tap, "short")
    check(key.release(at: 1.3) == nil, "not pressed")
    _ = key.press(at: 2)
    same(key.release(at: 3), .hold, "long")
}

// MARK: Sentences

do {
    var queue = SpeechQueue()
    queue.ahead = 2
    for text in ["One.", "**Two**.", "`---`", "Three."] { queue.add(text, end: false) }
    same(queue.sentences.map(\.text), ["One.", "Two.", "Three."], "only what can be spoken")
    let one = queue.startMaking()
    same(one?.text, "One.", "in order")
    check(queue.startMaking() == nil, "one at a time")
    queue.made(one!.id)
    let two = queue.startMaking()
    same(two?.text, "Two.", "the next while the first plays")
    queue.made(two!.id)
    check(queue.startMaking() == nil, "not too far ahead")
    queue.heard(one!.id)
    same(queue.startMaking()?.text, "Three.", "room again")
    queue.startOver()
    same(queue.startMaking()?.text, "Two.", "unheard sentences come again")

    queue.interrupt()
    check(queue.isEmpty, "interrupted")
    queue.add("Four.", end: false)
    check(queue.isEmpty, "the rest of the old answer is dropped")
    check(!queue.isAnswerOpen, "stopped once is enough")
    queue.expectAnswer()
    queue.add("Early.", end: false)
    same(queue.sentences.map(\.text), ["Early."], "a new answer without the end of the old one")
    queue.interrupt()
    queue.add("", end: true)
    queue.add("New.", end: true)
    same(queue.sentences.map(\.text), ["New."], "the next answer is spoken")
    queue.interrupt()
    queue.add("Newer.", end: false)
    same(queue.sentences.map(\.text), ["Newer."], "nothing to drop after a complete answer")
    queue.interrupt()
    queue.hush()
    queue.add("Newest.", end: true)
    same(queue.sentences.map(\.text), ["Newest."], "hush ends the dropping")

    same(SpokenText.clean("  ## A *bold*\n\nline_up, _really_ "), "A bold line_up, really_", "signs for the eye")
    same(SpokenText.synthesizerRate(1), 0.5, "normal speed")
    check(SpokenText.synthesizerRate(9) == SpokenText.synthesizerRate(2), "speed has an end")
}

// MARK: What goes to the core

do {
    typealias Post = Outbox.Post
    var box = Outbox()
    func paths() -> [String] { box.waiting.map(\.path) }
    check(box.add(Post("/heard", ["text": "a", "final": false])) == nil, "in order")
    _ = box.add(Post("/heard", ["text": "a b", "final": false]))
    same(box.waiting.count, 1, "only the newest words")
    _ = box.add(Post("/heard", ["text": "a b.", "final": true]))
    _ = box.add(Post("/say", ["text": "a b."]))
    _ = box.add(Post("/mic", ["open": false]))
    same(paths(), ["/heard", "/say", "/mic"], "said first, then the work goes on")
    same(box.next()?.path, "/heard", "the first")
    check(box.next() == nil, "one at a time")
    same(box.add(Post("/mic", ["open": true]))?.path, "/mic", "opening overtakes")
    same(paths(), ["/say"], "and makes the waiting close void")
    box.opened()
    box.finished()
    _ = box.next()
    box.again()
    same(box.next()?.tries, 1, "tried again")
    box.finished()
    _ = box.add(Post("/mic", ["open": false]))
    _ = box.next()
    check(box.add(Post("/mic", ["open": true])) == nil, "a close on its way has to arrive first")
    box.finished()
    same(box.next()?.body["open"] as? Bool, true, "then it opens")
    box.finished()

    check(box.add(Post("/mic", ["open": true])) != nil, "opened again")
    _ = box.add(Post("/say", ["text": "x"]))
    _ = box.add(Post("/mic", ["open": false]))
    same(box.next()?.path, "/say", "words needn't wait")
    box.finished()
    check(box.next() == nil, "a close waits for the answer to its open")
    box.opened()
    same(box.next()?.body["open"] as? Bool, false, "then it goes")
}

// MARK: The microphone

do {
    var wishes = MicrophoneWishes()
    same(wishes.need(isAllowed: true), .nothing, "nobody wants it")
    wishes.isHandsFree = true
    same(wishes.need(isAllowed: true), .listenAndSpeak, "hands-free")
    wishes.mute()
    same(wishes.need(isAllowed: true), .nothing, "muted")
    wishes.isTurn = true
    same(wishes.need(isAllowed: true), .listen, "muted, but asked for")
    wishes.isTurn = false
    wishes.isMuted = false
    same(wishes.need(isAllowed: true), .listenAndSpeak, "hands-free is back")
    wishes.press(fromPage: false)
    check(!wishes.isHeldByLostPage(), "the global key does not depend on the page")
    wishes.press(fromPage: true)
    check(wishes.isHeldByLostPage(), "the page held it")
    check(wishes.failed(), "somebody waited for it")
    check(!wishes.isUsersTurn && wishes.need(isAllowed: true) == .nothing, "after a failure nobody holds anything")
    wishes.isStandby = true
    check(!wishes.failed(), "nobody has to be told")
    same(wishes.need(isAllowed: false), .nothing, "standby never asks for permission")

    var rule = MemoryRule()
    rule.level("tight", at: 0)
    check(rule.isShort && rule.keepsRecognition(at: 1000), "tight never costs recognition")
    rule.level("parked", at: 1000)
    rule.level("parked", at: 1100)
    check(rule.keepsRecognition(at: 1110) && !rule.keepsRecognition(at: 1121), "parked does after two minutes")
    rule.level("free", at: 1200)
    check(!rule.isShort && rule.keepsRecognition(at: 1200), "and then it's over")

    var count = FailureCount()
    check(!count.failed() && !count.failed(), "twice is chance")
    count.succeeded()
    check(!count.failed() && !count.failed() && count.failed(), "three in a row are not")
}

// MARK: Words

do {
    var pieces = Transcript()
    pieces.piece("hello wor", isFinal: false)
    same(pieces.text, "hello wor", "still moving")
    pieces.piece("Hello world.", isFinal: true)
    pieces.piece(" how are", isFinal: false)
    same(pieces.text, "Hello world. how are", "settled and moving")

    var whole = Transcript()
    for text in ["open", "open the", "open the door please", "Open the door, please"] { whole.whole(text) }
    same(whole.text, "Open the door, please", "corrections replace")
    whole.whole("and")
    whole.whole("and close it")
    same(whole.text, "Open the door, please and close it", "a restart keeps the beginning")
    whole.whole("")
    same(whole.text, "Open the door, please and close it", "an empty end keeps everything")

    let spoken = "The build is finished, and all nine tests pass."
    same(Echo.judge("the build is finished", spoken: spoken), .jarvis, "its own words")
    same(Echo.judge("the bill is finished and all", spoken: spoken), .jarvis, "misheard own words")
    same(Echo.judge("wait which tests", spoken: spoken), .person, "somebody else")
    same(Echo.judge("stop", spoken: spoken), .person, "one new word")
    same(Echo.judge("the", spoken: spoken), .unclear, "one word it said")
    same(Echo.judge("", spoken: spoken), .unclear, "nothing")
}

// MARK: Voices

do {
    func voice(_ name: String, _ language: String, _ quality: VoiceInfo.Quality, id: String? = nil, joke: Bool = false) -> VoiceInfo {
        VoiceInfo(id: id ?? "com.apple.voice.\(name)", name: name, language: language, quality: quality, isJoke: joke)
    }
    let all = [
        voice("Bells", "en-US", .premium, joke: true),
        voice("Eddy", "en-US", .standard, id: "com.apple.eloquence.en-US.Eddy"),
        voice("Samantha", "en-US", .standard),
        voice("Zoe", "en-US", .enhanced),
        voice("Serena", "en-GB", .premium),
        voice("Ava", "en-US", .premium),
        voice("Anna", "de-DE", .enhanced),
    ]
    same(VoiceRanking.sorted(all, for: "en_US").map(\.name), ["Ava", "Serena", "Zoe", "Samantha", "Eddy"], "best first")
    same(VoiceRanking.sorted(all, for: "en-GB").first?.name, "Serena", "own region")

    let house = HouseVoices.list(["Zoey", "default", "Hugh", "Azgorath", "Easton", "Spencer", "Grub the Ogre", "Reuben", "Edwin", "Alfie"])
    same(house.map(\.name), ["Spencer", "Reuben", "Edwin", "Hugh", "Alfie", "Easton", "Zoey"], "the chosen ones first, no ogres")
    same(house.map(\.language), ["en-GB", "en-GB", "en-GB", "en-GB", "en-GB", "en-US", "en-US"], "accents")
    same(HouseVoices.list(["Zoey", "Easton"]).first?.name, "Easton", "another set of voices")
    same(HouseVoices.tape("Easton"), 1, "the others stay as they are")
}

// MARK: Pauses

do {
    func quiet(_ seconds: Double) -> [Float] { [Float](repeating: 0.001, count: Int(seconds * 24000)) }
    func tone(_ seconds: Double) -> [Float] { (0..<Int(seconds * 24000)).map { 0.2 * sin(Float($0) * 0.05) } }
    let sentence = quiet(0.15) + tone(1) + quiet(0.8) + tone(0.5) + quiet(0.65)
    // In pieces of 80 ms, as they come, and in odd ones.
    for size in [1920, 777, 100_000] {
        var breath = Breath(rate: 24000), out: [Float] = [], at = 0
        while at < sentence.count {
            out += breath.add(Array(sentence[at..<min(at + size, sentence.count)]))
            at += size
        }
        out += breath.end()
        let seconds = Double(out.count) / 24000
        check(abs(seconds - (0.04 + 1 + 0.8 + 0.5 + 0.5)) < 0.021, "the pause inside stays, the ends get shorter: \(seconds)")
        same(out.filter { abs($0) > 0.05 }.count, sentence.filter { abs($0) > 0.05 }.count, "no sound is lost")
    }
    var silent = Breath(rate: 24000)
    same(silent.add(quiet(1)).count + silent.end().count, 0, "only silence")
}

print(failures == 0 ? "ok" : "\(failures) failed")
exit(failures == 0 ? 0 : 1)
