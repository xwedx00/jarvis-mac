import Foundation

/// Everything that can want the microphone, and what follows from it.
struct MicrophoneWishes: Equatable {
    enum Need { case nothing, listen, listenAndSpeak }

    /// Open all the time, unless muted.
    var isHandsFree = false
    var isMuted = false
    /// The user wants it to run always, so that nothing can be missed.
    var isStandby = false
    /// It may be wanted in a moment.
    var isAwake = false
    /// Opened for one sentence, by pressing Space twice.
    var isTurn = false
    /// The key, or the ball in the page, is held.
    private(set) var isKeyDown = false
    private var isFromPage = false

    /// It is the user's turn: everybody else is quiet.
    var isUsersTurn: Bool { isKeyDown || isTurn }

    func need(isAllowed: Bool) -> Need {
        if isHandsFree && !isMuted { return .listenAndSpeak }
        return isKeyDown || isTurn || isAwake || (isStandby && !isMuted && isAllowed) ? .listen : .nothing
    }

    mutating func press(fromPage: Bool) {
        isKeyDown = true
        isFromPage = fromPage
    }

    mutating func release() { isKeyDown = false }

    /// The page is gone or can't see the keyboard any more, so a release will never come. True when it held the microphone.
    func isHeldByLostPage() -> Bool { isKeyDown && isFromPage }

    mutating func mute() {
        isMuted = true
        isTurn = false
        isAwake = false
        isKeyDown = false
    }

    /// There is no microphone to be had. True when somebody was waiting for it and should be told.
    mutating func failed() -> Bool {
        let wasWanted = isUsersTurn || isHandsFree
        isHandsFree = false
        isTurn = false
        isAwake = false
        isKeyDown = false
        return wasWanted
    }
}

/// When the speech models have to make room for others. Speaking comes first, and the core frees memory when the microphone
/// opens, so recognition goes only when the language model itself has been away for long.
struct MemoryRule {
    static let patience = 120.0
    private var parkedSince: Double?
    private(set) var isShort = false

    /// The level of the core's `memory` event.
    mutating func level(_ level: String, at time: Double) {
        isShort = level == "tight" || level == "parked"
        parkedSince = level == "parked" ? parkedSince ?? time : nil
    }

    func keepsRecognition(at time: Double) -> Bool { parkedSince.map { time - $0 < Self.patience } ?? true }
}

/// A model that fails now and then stays where it runs; only when it fails three times in a row something has to change.
struct FailureCount {
    private var count = 0

    mutating func succeeded() { count = 0 }

    mutating func failed() -> Bool {
        count += 1
        if count < 3 { return false }
        count = 0
        return true
    }
}
