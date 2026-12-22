import Foundation

private func ensure(_ directory: URL) throws {
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
}

/// Remembers chats started here. Holds IDs and titles only, never message text.
public struct ChatStore {
    public struct Chat: Codable, Equatable { public var id: String; public var title: String?; public var updated: Date }
    private let directory: URL
    private var file: URL { directory.appendingPathComponent("chats.json") }
    public init(directory: URL) { self.directory = directory }

    /// Newest first.
    public var chats: [Chat] {
        guard let data = try? Data(contentsOf: file) else { return [] }
        return ((try? JSONDecoder().decode([Chat].self, from: data)) ?? []).sorted { $0.updated > $1.updated }
    }
    /// The chat meant by an ID or by part of its title. Never guesses between several.
    public func find(_ query: String) throws -> String {
        let all = chats, wanted = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if UUID(uuidString: wanted) != nil || all.contains(where: { $0.id == wanted }) { return wanted }
        guard !wanted.isEmpty else { throw MuseError(.usage, "podaj ID albo fragment tytułu czatu") }
        // "ł" is a letter of its own, not an "l" with a mark, so folding leaves it alone.
        func plain(_ s: String) -> String { s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil).replacingOccurrences(of: "ł", with: "l") }
        let text = plain(wanted), titled = all.map { ($0, plain($0.title ?? "")) }
        let whole = titled.filter { $0.1 == text }
        let found = (whole.isEmpty ? titled.filter { $0.1.contains(text) } : whole).map(\.0)
        if found.count == 1 { return found[0].id }
        if found.isEmpty { throw MuseError(.usage, "żaden czat założony przez ask-muse nie ma w tytule: \(wanted) (lista: ask-muse chats)") }
        let list = found.prefix(10).map { "\n  \($0.id)  \($0.title ?? "")" }.joined() + (found.count > 10 ? "\n  i \(found.count - 10) więcej" : "")
        throw MuseError(.usage, "kilka czatów pasuje do „\(wanted)”, podaj ID:\(list)")
    }
    public func record(id: String, title: String?, at date: Date = Date()) throws {
        try ensure(directory)
        let guardFD = open(directory.appendingPathComponent("chats.lock").path, O_RDWR | O_CREAT | O_CLOEXEC, 0o600) // calls run in parallel
        defer { if guardFD >= 0 { close(guardFD) } }
        if guardFD >= 0 { while flock(guardFD, LOCK_EX) != 0 && errno == EINTR {} }
        var all = chats
        let old = all.firstIndex { $0.id == id }.map { all.remove(at: $0) }
        all.insert(Chat(id: id, title: title ?? old?.title, updated: date), at: 0)
        try JSONEncoder().encode(all).write(to: file, options: .atomic)
    }
}

/// The window takes one conversation at a time; over the network, each chat has its own lock. The kernel drops the lock when the process dies.
public final class RunLock {
    private var fd: Int32
    private let removable: String?
    private init(fd: Int32, removable: String? = nil) { self.fd = fd; self.removable = removable }
    deinit { release() }

    public static func tryAcquire(directory: URL) throws -> RunLock? {
        try ensure(directory)
        let fd = open(directory.appendingPathComponent("lock").path, O_RDWR | O_CREAT | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw MuseError(.failure, "nie można utworzyć blokady w \(directory.path)") }
        guard flock(fd, LOCK_EX | LOCK_NB) == 0 else { close(fd); return nil }
        let pid = Array("\(getpid())\n".utf8)
        ftruncate(fd, 0); _ = pwrite(fd, pid, pid.count, 0)
        return RunLock(fd: fd)
    }
    /// Lock of one chat; its file goes away on release.
    public static func tryAcquire(directory: URL, chat id: String) throws -> RunLock? {
        guard !id.isEmpty, id.count <= 100, id.unicodeScalars.allSatisfy({ $0.isASCII && ($0.properties.isAlphabetic || $0.properties.numericType != nil || $0 == "-") }) else {
            throw MuseError(.usage, "niepoprawne ID czatu: \(id)")
        }
        let running = directory.appendingPathComponent("running")
        try ensure(running)
        let path = running.appendingPathComponent(id).path
        let fd = open(path, O_RDWR | O_CREAT | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw MuseError(.failure, "nie można utworzyć blokady w \(running.path)") }
        var mine = stat(), current = stat()
        // The previous holder may have removed the file between our open and flock.
        guard flock(fd, LOCK_EX | LOCK_NB) == 0, fstat(fd, &mine) == 0, stat(path, &current) == 0, mine.st_ino == current.st_ino else { close(fd); return nil }
        let pid = Array("\(getpid())\n".utf8)
        ftruncate(fd, 0); _ = pwrite(fd, pid, pid.count, 0)
        return RunLock(fd: fd, removable: path)
    }
    /// Every process now talking to Muse, by either engine.
    public static func owners(directory: URL) -> Set<pid_t> {
        let running = directory.appendingPathComponent("running")
        let files = (try? FileManager.default.contentsOfDirectory(at: running, includingPropertiesForKeys: nil)) ?? []
        return Set((files.map(\.path) + [directory.appendingPathComponent("lock").path]).compactMap(owner(path:)))
    }
    /// The process holding the window lock, if any.
    public static func owner(directory: URL) -> pid_t? { owner(path: directory.appendingPathComponent("lock").path) }
    private static func owner(path: String) -> pid_t? {
        let fd = open(path, O_RDWR | O_CLOEXEC)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        if flock(fd, LOCK_EX | LOCK_NB) == 0 { flock(fd, LOCK_UN); return nil }
        return (try? String(contentsOfFile: path, encoding: .utf8)).flatMap { pid_t($0.trimmingCharacters(in: .whitespacesAndNewlines)) }
    }
    public func release() {
        guard fd >= 0 else { return }
        if let removable { unlink(removable) }
        close(fd); fd = -1
    }
}

/// IDs for sidebar titles. The sidebar has no IDs, so anything but an exact, unique title stays unknown.
public func chatIDs(for titles: [String], known: [ChatStore.Chat]) -> [String?] {
    let plain = titles.map { t in Labels.unread.first(where: t.hasSuffix).map { String(t.dropLast($0.count)) } ?? t }
    return plain.map { t in
        let matches = known.filter { $0.title == t }
        return matches.count == 1 && plain.filter { $0 == t }.count == 1 ? matches[0].id : nil
    }
}
