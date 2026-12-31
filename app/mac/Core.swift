import Foundation

/// Where the core listens and what it wants to see.
struct CoreAddress: Equatable {
    static let home = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".jarvis", isDirectory: true)

    var port: Int
    var token: String

    /// Nil until the core has written its token.
    static func read() -> CoreAddress? {
        func text(_ name: String) -> String? {
            let text = try? String(contentsOf: home.appendingPathComponent(name), encoding: .utf8)
            return text?.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        guard let token = text("token"), !token.isEmpty else { return nil }
        let port = text("port") ?? ProcessInfo.processInfo.environment["JARVIS_PORT"] ?? ""
        return CoreAddress(port: Int(port) ?? 4747, token: token)
    }

    func url(_ path: String, query: [String: String] = [:]) -> URL {
        var parts = URLComponents()
        parts.scheme = "http"
        parts.host = "127.0.0.1"
        parts.port = port
        parts.path = path
        if !query.isEmpty { parts.queryItems = query.map { URLQueryItem(name: $0.key, value: $0.value) } }
        return parts.url!
    }

    func request(_ path: String) -> URLRequest {
        var request = URLRequest(url: url(path))
        request.setValue(token, forHTTPHeaderField: "X-Jarvis-Token")
        return request
    }
}

/// Sends to the core. Everything but the loudness arrives in the order it was sent. Main thread only.
final class CoreClient {
    var address: CoreAddress?
    /// Words of the user that did not arrive.
    var onLost: (() -> Void)?

    private struct Post {
        let path: String
        let body: [String: Any]
        var then: (() -> Void)?
        var tries = 0
        var isPartial: Bool { path == "/heard" && body["final"] as? Bool == false }
    }

    private let session: URLSession
    private var waiting: [Post] = []
    private var isSending = false
    private var isSendingLevel = false

    init() {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 10
        session = URLSession(configuration: configuration, delegate: nil, delegateQueue: .main)
    }

    /// `then` is called once the core has taken it.
    func post(_ path: String, _ body: [String: Any] = [:], then: (() -> Void)? = nil) {
        let post = Post(path: path, body: body, then: then)
        // Of the words still being spoken only the newest matter.
        if let last = waiting.last, last.isPartial, path == "/heard" { waiting.removeLast() }
        waiting.append(post)
        sendNext()
    }

    /// Dropped when the one before is still on its way.
    func level(_ who: String, _ value: Double) {
        guard !isSendingLevel, let request = request("/level", ["who": who, "v": value]) else { return }
        isSendingLevel = true
        session.dataTask(with: request) { [weak self] _, _, _ in self?.isSendingLevel = false }.resume()
    }

    private func request(_ path: String, _ body: [String: Any]) -> URLRequest? {
        guard let address, let data = try? JSONSerialization.data(withJSONObject: body) else { return nil }
        var request = address.request(path)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = data
        return request
    }

    private func sendNext() {
        guard !isSending, !waiting.isEmpty else { return }
        var post = waiting.removeFirst()
        guard let request = request(post.path, post.body) else {
            finished(post, arrived: false)
            return
        }
        isSending = true
        session.dataTask(with: request) { [weak self] _, response, error in
            guard let self else { return }
            // Only a refused connection is sure not to have reached the core.
            if let error = error as? URLError, error.code == .cannotConnectToHost, post.tries < 5, post.path == "/say" {
                post.tries += 1
                let again = post
                DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                    self.isSending = false
                    self.waiting.insert(again, at: 0)
                    self.sendNext()
                }
                return
            }
            self.isSending = false
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            self.finished(post, arrived: (200..<300).contains(status))
        }.resume()
    }

    private func finished(_ post: Post, arrived: Bool) {
        if arrived { post.then?() } else if post.path == "/say" { onLost?() }
        sendNext()
    }
}

/// Reads `/events` for as long as the core lives. Main thread only.
final class EventReader: NSObject, URLSessionDataDelegate {
    /// One event as the core wrote it.
    var onEvent: (([String: Any]) -> Void)?
    /// The connection is gone.
    var onEnd: (() -> Void)?

    private var session: URLSession?
    private var parser = EventStreamParser()
    private var last: String?

    /// `fresh`: a new core counts its events from the beginning again.
    func start(_ address: CoreAddress, fresh: Bool) {
        stop()
        if fresh { last = nil }
        parser = EventStreamParser()
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 7 * 24 * 3600
        configuration.timeoutIntervalForResource = 365 * 24 * 3600
        let session = URLSession(configuration: configuration, delegate: self, delegateQueue: .main)
        self.session = session
        var query = ["t": address.token]
        if let last { query["since"] = last }
        var request = URLRequest(url: address.url("/events", query: query))
        request.setValue(address.token, forHTTPHeaderField: "X-Jarvis-Token")
        request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        session.dataTask(with: request).resume()
    }

    func stop() {
        session?.invalidateAndCancel()
        session = nil
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        guard session === self.session, (dataTask.response as? HTTPURLResponse)?.statusCode == 200 else { return }
        for event in parser.feed(data) {
            if let id = event.id { last = id }
            guard let object = try? JSONSerialization.jsonObject(with: Data(event.data.utf8)) as? [String: Any] else { continue }
            if object["type"] as? String == "hello", let seq = object["seq"] as? Int { last = String(seq) }
            onEvent?(object)
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard session === self.session else { return }
        stop()
        onEnd?()
    }
}

/// Starts the core when none is running, waits for it, ends it politely. Main thread only.
final class CoreKeeper {
    enum State: Equatable {
        case starting
        case ready(CoreAddress)
        case failed(String)
        case stopping
    }

    private(set) var state = State.starting {
        didSet { if state != oldValue { onChange?(state) } }
    }
    var onChange: ((State) -> Void)?
    /// Counts up whenever this app has started another core.
    private(set) var starts = 0

    private let session: URLSession
    private var process: Process?
    private var startTimes: [Double] = []
    private var waitingSince = 0.0
    private var isChecking = false

    static var log: URL { CoreAddress.home.appendingPathComponent("core.log") }

    init() {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 5
        session = URLSession(configuration: configuration, delegate: nil, delegateQueue: .main)
    }

    /// Call at the start, when the events end, and when the user wants another try.
    func check(userAsked: Bool = false) {
        if state == .stopping || isChecking { return }
        if userAsked { startTimes = [] }
        isChecking = true
        waitingSince = now()
        state = .starting
        ask()
    }

    private func now() -> Double { ProcessInfo.processInfo.systemUptime }

    private func ask() {
        guard state != .stopping else { return }
        guard let address = CoreAddress.read() else {
            startIfNeeded()
            return later()
        }
        session.dataTask(with: address.request("/state")) { [weak self] _, response, error in
            guard let self, self.state != .stopping else { return }
            if (response as? HTTPURLResponse)?.statusCode == 200 {
                self.isChecking = false
                self.state = .ready(address)
                return
            }
            if (error as? URLError)?.code == .cannotConnectToHost { self.startIfNeeded() }
            self.later()
        }.resume()
    }

    private func later() {
        if case .failed = state {
        } else if now() - waitingSince > 30 {
            state = .failed("The core does not answer. Its log is \(Self.log.path).")
        }
        var pause = 0.4
        if case .failed = state { pause = 3 }
        DispatchQueue.main.asyncAfter(deadline: .now() + pause) { [weak self] in self?.ask() }
    }

    private func startIfNeeded() {
        if let process, process.isRunning { return }
        startTimes.removeAll { now() - $0 > 60 }
        if startTimes.count >= 3 {
            state = .failed("The core stops right after its start. Its log is \(Self.log.path).")
            return
        }
        let places = [
            CoreAddress.home.appendingPathComponent("bin/jarvis-core"),
            Bundle.main.url(forResource: "jarvis-core", withExtension: nil),
        ].compactMap { $0 }
        guard let binary = places.first(where: { FileManager.default.isExecutableFile(atPath: $0.path) }) else {
            state = .failed("The core is missing: neither at ~/.jarvis/bin/jarvis-core nor in the app.")
            return
        }
        startTimes.append(now())
        do {
            let output = try openLog()
            let process = Process()
            process.executableURL = binary
            process.currentDirectoryURL = FileManager.default.homeDirectoryForCurrentUser
            process.environment = environment()
            process.standardInput = FileHandle.nullDevice
            process.standardOutput = output
            process.standardError = output
            try process.run()
            self.process = process
            starts += 1
        } catch {
            state = .failed("The core could not be started: \(error.localizedDescription)")
        }
    }

    /// Apps start with a bare search path; the agents' commands need the user's programs.
    private func environment() -> [String: String] {
        var environment = ProcessInfo.processInfo.environment
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let old = (environment["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin").split(separator: ":").map(String.init)
        let more = ["\(home)/.local/bin", "\(home)/.cargo/bin", "\(home)/.bun/bin",
                    "/opt/homebrew/bin", "/opt/homebrew/sbin", "/usr/local/bin"]
        environment["PATH"] = (more.filter { !old.contains($0) } + old).joined(separator: ":")
        if environment["LANG"] == nil { environment["LANG"] = "en_US.UTF-8" }
        return environment
    }

    private func openLog() throws -> FileHandle {
        let files = FileManager.default
        try files.createDirectory(at: CoreAddress.home, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let path = Self.log.path
        let size = (try? files.attributesOfItem(atPath: path)[.size] as? Int) ?? 0
        if !files.fileExists(atPath: path) || size > 5_000_000 {
            files.createFile(atPath: path, contents: nil, attributes: [.posixPermissions: 0o600])
        }
        let handle = try FileHandle(forWritingTo: Self.log)
        _ = try handle.seekToEnd()
        return handle
    }

    /// SIGTERM, then wait: the engine stores its conversations. Never kills harder than that.
    func stop(then done: @escaping () -> Void) {
        state = .stopping
        guard let pid = runningCore(), kill(pid, SIGTERM) == 0 else { return done() }
        wait(for: pid, until: now() + 45, then: done)
    }

    private func wait(for pid: pid_t, until end: Double, then done: @escaping () -> Void) {
        let isMine = process?.processIdentifier == pid
        let isGone = isMine ? process?.isRunning != true : kill(pid, 0) != 0
        if isGone || now() > end { return done() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [self] in wait(for: pid, until: end, then: done) }
    }

    /// The core this app has started, or the one that listens on its port and is called `jarvis-core`.
    private func runningCore() -> pid_t? {
        if let process, process.isRunning { return process.processIdentifier }
        let port = CoreAddress.read()?.port ?? 4747
        let found = output("/usr/sbin/lsof", ["-nP", "-t", "-iTCP@127.0.0.1:\(port)", "-sTCP:LISTEN"])
        guard let first = found.split(separator: "\n").first, let pid = pid_t(first) else { return nil }
        let name = output("/bin/ps", ["-o", "comm=", "-p", String(pid)]).trimmingCharacters(in: .whitespacesAndNewlines)
        return (name as NSString).lastPathComponent == "jarvis-core" ? pid : nil
    }

    private func output(_ program: String, _ arguments: [String]) -> String {
        let process = Process()
        let pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: program)
        process.arguments = arguments
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return "" }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return String(decoding: data, as: UTF8.self)
    }
}
