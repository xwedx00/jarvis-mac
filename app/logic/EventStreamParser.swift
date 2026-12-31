import Foundation

/// Server-sent events, fed with bytes as they arrive. A chunk may end anywhere, also inside a letter.
struct EventStreamParser {
    struct Event: Equatable {
        var id: String?
        var data: String
    }

    private var line: [UInt8] = []
    private var skipLineFeed = false
    private var id: String?
    private var data: [String] = []

    mutating func feed<Bytes: Sequence>(_ bytes: Bytes) -> [Event] where Bytes.Element == UInt8 {
        var events: [Event] = []
        for byte in bytes {
            if skipLineFeed {
                skipLineFeed = false
                if byte == 10 { continue }
            }
            if byte == 10 || byte == 13 {
                skipLineFeed = byte == 13
                if let event = endLine() { events.append(event) }
            } else {
                line.append(byte)
            }
        }
        return events
    }

    private mutating func endLine() -> Event? {
        let text = String(decoding: line, as: UTF8.self)
        line.removeAll(keepingCapacity: true)
        if text.isEmpty {
            defer { data = []; id = nil }
            return data.isEmpty ? nil : Event(id: id, data: data.joined(separator: "\n"))
        }
        if text.hasPrefix(":") { return nil }
        let colon = text.firstIndex(of: ":") ?? text.endIndex
        var value = colon == text.endIndex ? "" : String(text[text.index(after: colon)...])
        if value.hasPrefix(" ") { value.removeFirst() }
        switch text[..<colon] {
        case "id": id = value
        case "data": data.append(value)
        default: break
        }
        return nil
    }
}
