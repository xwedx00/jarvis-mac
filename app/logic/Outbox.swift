import Foundation

/// What goes to the core, in order. One at a time, except that an opened microphone overtakes everything: the work has to stop
/// before anything else happens.
struct Outbox {
    struct Post {
        let path: String
        let body: [String: Any]
        /// Called once the core has taken it.
        var then: (() -> Void)?
        var tries = 0

        init(_ path: String, _ body: [String: Any] = [:], then: (() -> Void)? = nil) {
            self.path = path
            self.body = body
            self.then = then
        }

        fileprivate var isPartial: Bool { path == "/heard" && body["final"] as? Bool == false }
        fileprivate var opens: Bool { path == "/mic" && body["open"] as? Bool == true }
        fileprivate var closes: Bool { path == "/mic" && body["open"] as? Bool == false }
    }

    private(set) var waiting: [Post] = []
    private(set) var sending: Post?

    /// Returns what has to be sent now, beside the one that is on its way.
    mutating func add(_ post: Post) -> Post? {
        if post.opens {
            // A close that hasn't left yet is out of date. One on its way has to arrive first.
            waiting.removeAll { $0.closes }
            if sending?.closes != true { return post }
            waiting.insert(post, at: 0)
            return nil
        }
        // Of the words still being spoken only the newest matter.
        if post.path == "/heard", waiting.last?.isPartial == true { waiting.removeLast() }
        waiting.append(post)
        return nil
    }

    /// The next one to send, when none is on its way.
    mutating func next() -> Post? {
        if sending != nil || waiting.isEmpty { return nil }
        sending = waiting.removeFirst()
        return sending
    }

    mutating func finished() { sending = nil }

    /// It didn't get through, try it again before all others.
    mutating func again() {
        guard var post = sending else { return }
        post.tries += 1
        sending = nil
        waiting.insert(post, at: 0)
    }
}
