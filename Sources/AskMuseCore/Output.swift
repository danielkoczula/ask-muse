import Foundation

public struct Reply {
    public var turn: Turn, structured: Any?, duration: Double, appVersion: String?, engine: Engine
    public init(turn: Turn, structured: Any?, duration: Double, appVersion: String?, engine: Engine = .app) {
        self.turn = turn; self.structured = structured; self.duration = duration; self.appVersion = appVersion; self.engine = engine
    }
}

public func jsonLine(_ object: Any) -> String {
    let data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes, .fragmentsAllowed])
    return String(decoding: data ?? Data("null".utf8), as: UTF8.self)
}

public func replyObject(_ r: Reply) -> [String: Any] {
    ["chat_id": r.turn.chatID, "text": r.turn.text, "structured": r.structured ?? NSNull(), "duration_ms": Int((r.duration * 1000).rounded()),
     "app_version": r.appVersion ?? NSNull(), "model": NSNull(), "engine": r.engine.rawValue, "options": r.turn.options, "cards": r.turn.cards,
     "context_isolated": false] // Muse can recall other chats
}

/// Safe to paste into a shell, whatever Muse wrote.
public func shellQuoted(_ s: String) -> String { "'" + s.replacingOccurrences(of: "'", with: #"'\''"#) + "'" }

public func failureObject(_ e: MuseError) -> [String: Any] {
    ["type": "turn.failed", "error": e.message, "exit_code": Int(e.code.rawValue), "chat_id": e.chatID ?? NSNull()]
}

/// Asks, validates locally, and retries twice in the same chat with the validation errors.
public func askStructured(schema: JSONSchema, ask: (_ correction: String?, _ resume: String?) throws -> Turn) throws -> (Turn, Any) {
    var turn = try ask(nil, nil), problems: [String] = []
    for attempt in 0...2 {
        if let value = extractJSON(turn.text) {
            problems = schema.validate(value)
            if problems.isEmpty { return (turn, value) }
        } else {
            problems = ["odpowiedź nie zawiera dokładnie jednego poprawnego dokumentu JSON"]
        }
        if attempt < 2 {
            turn = try ask("Odpowiedź nie spełnia schematu:\n- " + problems.prefix(20).joined(separator: "\n- ") + "\nZwróć wyłącznie poprawiony, kompletny JSON w bloku ```json.", turn.chatID)
        }
    }
    throw MuseError(.invalidOutput, "odpowiedź niezgodna ze schematem: " + problems.prefix(5).joined(separator: "; "), chatID: turn.chatID)
}

public struct Usage: Equatable { public var plan: String?; public var reset: String?; public var usedPercent: Int }

nonisolated(unsafe) private let percentage = #/(\d+)(?:[.,]\d+)?\s?%/#

/// Reads the "Usage" section from the settings dialog texts.
public func parseUsage(_ texts: [String]) -> Usage? {
    guard let start = texts.lastIndex(where: { ["Użycie", "Usage"].contains($0) }) else { return nil }
    let section = texts[(start + 1)...].prefix(5)
    guard let i = section.firstIndex(where: { $0.contains(percentage) }),
          let match = section[i].firstMatch(of: percentage), let percent = Int(match.1) else { return nil }
    let before = Array(section[..<i])
    return Usage(plan: before.first, reset: before.dropFirst().first, usedPercent: percent)
}
