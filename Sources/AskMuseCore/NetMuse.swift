import Foundation

/// Talks to Muse over the network through the ask-muse-net helper. Needs no app and no window.
public final class NetMuse {
    private let helper: URL
    private let interrupted: () -> Bool
    private let wake: (() throws -> () -> Void)?
    /// `wake` opens the Muse app when Muse is asleep and returns how to close it. Without it a sleeping Muse is an error.
    public init(helper: URL, wake: (() throws -> () -> Void)? = nil, interrupted: @escaping () -> Bool = { false }) {
        self.helper = helper; self.wake = wake; self.interrupted = interrupted
    }

    /// Installed at ../libexec/ask-muse next to the binary's folder; ASK_MUSE_NET overrides it.
    public static var defaultHelper: URL {
        if let path = ProcessInfo.processInfo.environment["ASK_MUSE_NET"], !path.isEmpty { return URL(fileURLWithPath: path) }
        let binary = (Bundle.main.executableURL ?? URL(fileURLWithPath: CommandLine.arguments[0])).resolvingSymlinksInPath()
        return binary.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("libexec/ask-muse/ask-muse-net")
    }
    public func now() -> Double { ProcessInfo.processInfo.systemUptime }

    public func ask(_ text: String, files: [URL], chatID: String, resume: Bool, deadline: Double,
                    onSent: () -> Void = {}, onStatus: (String) -> Void = { _ in }, onTitle: (String) -> Void = { _ in }, onExtras: (_ options: [String], _ cards: [[String: String]]) -> Void = { _, _ in }) throws -> String {
        var reply: String?
        try call(["op": "ask", "chat_id": chatID, "resume": resume, "text": text, "files": files.map(\.path), "timeout_s": max(1, deadline - now())],
                 chatID: chatID, deadline: deadline) { type, line in
            let text = line["text"] as? String ?? ""
            switch type {
            case "sent": onSent()
            case "status": onStatus(text)
            case "title": onTitle(text)
            case "reply": reply = text; onExtras(line["options"] as? [String] ?? [], line["cards"] as? [[String: String]] ?? [])
            default: break
            }
        }
        guard let reply else { throw MuseError(.failure, "moduł sieciowy skończył bez odpowiedzi", chatID: chatID) }
        return reply
    }
    public func show(_ id: String, deadline: Double) throws -> [Message] {
        var found: [Message] = []
        try call(["op": "show", "chat_id": id], chatID: id, deadline: deadline) { type, line in
            guard type == "messages" else { return }
            found = (line["messages"] as? [[String: String]] ?? []).compactMap { m in
                Message.Role(rawValue: m["role"] ?? "").map { Message(role: $0, text: m["text"] ?? "") }
            }
        }
        return found
    }
    public func check(deadline: Double) throws { try call(["op": "check"], chatID: "", deadline: deadline) { _, _ in } }

    private static let codes: [String: ExitCode] = ["usage": .usage, "unavailable": .unavailable, "approval": .approval, "limit": .limit, "timeout": .timeout]

    private func call(_ request: [String: Any], chatID: String, deadline: Double, onLine: (String, [String: Any]) -> Void) throws {
        guard FileManager.default.isExecutableFile(atPath: helper.path) else {
            throw MuseError(.unavailable, "brak modułu sieciowego \(helper.path) (uruchom install.sh) albo użyj --engine app")
        }
        let process = Process(), input = Pipe(), output = Pipe()
        process.executableURL = helper
        process.standardInput = input; process.standardOutput = output; process.standardError = FileHandle.nullDevice
        let writer = input.fileHandleForWriting
        _ = fcntl(writer.fileDescriptor, F_SETNOSIGPIPE, 1)
        try process.run()
        let body = try JSONSerialization.data(withJSONObject: request.merging(["wake": wake != nil]) { a, _ in a })
        DispatchQueue.global().async { try? writer.write(contentsOf: body); try? writer.close() } // may block on a full pipe
        defer {
            if process.isRunning { kill(process.processIdentifier, SIGKILL) } // holds no state worth saving
            process.waitUntilExit()
        }

        var closeApp: (() -> Void)?
        defer { closeApp?() }
        var sent = false, finished = false, pending = Data()
        func handle(_ raw: Data) throws {
            guard let line = (try? JSONSerialization.jsonObject(with: raw)) as? [String: Any], let type = line["type"] as? String else { return }
            if type == "asleep", closeApp == nil { closeApp = try wake?() }
            if type == "awake" { closeApp?(); closeApp = nil }
            if type == "sent" { sent = true }
            if type == "error" {
                throw MuseError(Self.codes[line["code"] as? String ?? ""] ?? .failure, line["message"] as? String ?? "nieznany błąd",
                                chatID: sent || line["sent"] as? Bool == true ? chatID : nil)
            }
            if ["reply", "messages", "ok"].contains(type) { finished = true }
            onLine(type, line)
        }
        let fd = output.fileHandleForReading.fileDescriptor
        var buffer = [UInt8](repeating: 0, count: 65_536)
        while !finished {
            if interrupted() { throw MuseError(.interrupted, "przerwano", chatID: sent ? chatID : nil) }
            if now() >= deadline { throw MuseError(.timeout, "przekroczono limit czasu", chatID: sent ? chatID : nil) }
            var p = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
            if poll(&p, 1, 200) <= 0 { continue }
            let n = read(fd, &buffer, buffer.count)
            if n < 0 { if errno == EINTR || errno == EAGAIN { continue }; break }
            if n == 0 { break }
            pending.append(contentsOf: buffer[..<n])
            while let end = pending.firstIndex(of: 10) {
                let raw = Data(pending[..<end])
                pending = Data(pending[(end + 1)...])
                try handle(raw)
            }
        }
        if finished { return }
        if interrupted() { throw MuseError(.interrupted, "przerwano", chatID: sent ? chatID : nil) } // Ctrl+C reaches the helper too
        throw MuseError(.failure, "moduł sieciowy zakończył się nieoczekiwanie", chatID: sent ? chatID : nil)
    }
}
