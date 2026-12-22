import AskMuseCore
import Foundation

let version = "0.4.0"
let help = """
ask-muse \(version): rozmowa z Muse (Meta) z terminala

  ask-muse [exec] [PROMPT | -] [opcje]   nowy czat, odpowiedź na stdout
    -r, --resume <id|tytuł|--last> kontynuuj czat; wystarczy fragment tytułu
    -f, --file <ścieżka>           dołącz plik (tekst, obraz, PDF), powtarzalne
        --prompt-file <ścieżka>    prompt z pliku
    -o, --output-format <format>   text (domyślnie), json, stream-json
        --json-schema <plik|json>  wymuś odpowiedź zgodną ze schematem
        --output-last-message <p>  zapisz odpowiedź także do pliku
        --timeout <s>              domyślnie 600, razem z czekaniem w kolejce
        --diff                     wynikiem ma być unified diff
        --apply                    nałóż diff na pliki z -f (wymaga repo git)
    -C, --cd <katalog>             katalog dla ścieżek i --apply
        --engine <net|app>         net (domyślnie): przez sieć, bez okna i aplikacji
                                   app: steruje oknem Muse, zabiera fokus

        --wake                     gdy Muse śpi, otwórz na chwilę aplikację (może mignąć na wierzchu);
                                   działa też z show i doctor

  ask-muse chats [--json]          czaty założone przez ask-muse (z --engine app: lista z okna)
  ask-muse show <id> [--json]      treść czatu
  ask-muse stop                    przerwij trwające wywołania ask-muse
  ask-muse usage --engine app      tygodniowy limit (widać go tylko w oknie)
  ask-muse doctor                  sprawdź, czy wszystko działa

Kody: 0 ok, 1 błąd, 2 złe użycie, 3 brak dostępu do Muse, 4 nierozpoznane okno,
5 Muse prosi o zgodę, 6 limit, 7 zły JSON lub diff, 124 timeout, 130 przerwano.
Uwaga: Muse pamięta inne czaty, więc nowy czat nie jest czystym kontekstem.
"""

nonisolated(unsafe) var signals: sig_atomic_t = 0
for s in [SIGINT, SIGTERM] { signal(s) { _ in signals += 1; if signals > 1 { _exit(130) } } }
signal(SIGPIPE, SIG_IGN)

func note(_ s: String) { FileHandle.standardError.write(Data("ask-muse: \(s)\n".utf8)) }
func out(_ s: String) { FileHandle.standardOutput.write(Data((s.hasSuffix("\n") ? s : s + "\n").utf8)) }

let home = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".ask-muse")
let store = ChatStore(directory: home)
nonisolated(unsafe) var net = NetMuse(helper: NetMuse.defaultHelper, interrupted: { signals > 0 })
let app = LiveMuse(interrupted: { signals > 0 })

/// Opens Muse to wake its machine. Leaves the app alone when another call is already using it.
func wakeMuse() throws -> () -> Void {
    guard let lock = try RunLock.tryAcquire(directory: home) else { return {} }
    note("Muse śpi, otwieram na chwilę aplikację")
    let close = try app.openBriefly()
    return { close(); lock.release() }
}

func requireAccess() throws {
    guard LiveMuse.installed != nil else { throw MuseError(.unavailable, "aplikacja Muse nie jest zainstalowana") }
    guard LiveMuse.trusted else {
        throw MuseError(.unavailable, "brak uprawnienia Dostępność dla aplikacji, z której uruchamiasz ask-muse (Ustawienia systemowe → Prywatność i ochrona → Dostępność)")
    }
}
func queue(chat: String? = nil, until deadline: Double) throws -> RunLock {
    var told = false
    while true {
        if let lock = try chat.map({ try RunLock.tryAcquire(directory: home, chat: $0) }) ?? RunLock.tryAcquire(directory: home) { return lock }
        if !told { note("czekam, aż skończy się inne wywołanie"); told = true }
        if app.now() >= deadline { throw MuseError(.timeout, "przekroczono limit czasu w kolejce") }
        try app.sleep(0.3)
    }
}
func readStdin(needed: Bool, until deadline: Double) throws -> String? {
    if isatty(0) == 1 {
        if needed { note("wpisz prompt i zakończ Ctrl+D") } else { return nil }
    }
    let start = app.now()
    var told = isatty(0) == 1
    let data = try readAll(0) {
        if signals > 0 { throw MuseError(.interrupted, "przerwano") }
        if app.now() >= deadline { throw MuseError(.timeout, "przekroczono limit czasu przy czytaniu stdin") }
        if !told, app.now() - start > 1 { note("czekam na koniec stdin (użyj </dev/null, jeśli nic nie przekazujesz)"); told = true }
    }
    return String(decoding: data, as: UTF8.self)
}

func exec(_ o: Options, started: Double) throws {
    let deadline = started + o.timeout
    let schema = try o.schema.map { try JSONSchema(data: Data(try schemaText($0, directory: o.directory).utf8)) }
    let base = resolve(".", in: o.directory)
    if o.apply { try requireRepository(base) }
    var resume: String?
    switch o.resume {
    case .id(let query): resume = try store.find(query)
    case .last:
        guard let last = store.chats.first?.id else { throw MuseError(.usage, "nie ma jeszcze czatu do kontynuowania") }
        resume = last
    case nil: break
    }
    let lastMessage = o.lastMessageFile.map { resolve($0, in: o.directory) }
    if let lastMessage, !FileManager.default.isWritableFile(atPath: lastMessage.deletingLastPathComponent().path) {
        throw MuseError(.usage, "nie można zapisać do \(lastMessage.path)")
    }
    let prompt = try buildPrompt(o, stdin: readStdin(needed: (o.prompt == nil && o.promptFile == nil) || o.prompt == "-", until: deadline))
    if o.engine == .app { try requireAccess() }

    var temporary: URL?
    defer { if let temporary { try? FileManager.default.removeItem(at: temporary) } }
    func write(_ f: TextFile) throws -> URL {
        let dir = temporary ?? FileManager.default.temporaryDirectory.appendingPathComponent("ask-muse-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        temporary = dir
        let file = dir.appendingPathComponent(f.name)
        try f.content.write(to: file, atomically: true, encoding: .utf8)
        return file
    }

    let chat = resume ?? UUID().uuidString.lowercased() // over the network we name the new chat ourselves
    let lock = try queue(chat: o.engine == .net ? chat : nil, until: deadline)
    defer { lock.release() }
    let putBack = o.engine == .app ? app.reveal() : {}
    defer { putBack() }
    let stream = o.format == .streamJSON
    var announced = false
    func start(_ id: String) {
        try? store.record(id: id, title: nil)
        if stream, !announced { out(jsonLine(["type": "chat.started", "chat_id": id])); out(jsonLine(["type": "turn.running", "chat_id": id])) }
        announced = true
    }
    let talk = Conversation(app: app, titles: { id in store.chats.first { $0.id == id }?.title }, onStart: start)
    func askNet(_ text: String, _ files: [URL], _ id: String?) throws -> Turn {
        var options: [String] = [], cards: [[String: String]] = []
        let reply = try net.ask(text, files: files, chatID: chat, resume: id != nil, deadline: deadline, onSent: { start(chat) },
                                onStatus: { if stream { out(jsonLine(["type": "turn.progress", "chat_id": chat, "status": $0])) } },
                                onTitle: { try? store.record(id: chat, title: $0) }, onExtras: { options = $0; cards = $1 })
        return Turn(chatID: chat, title: nil, text: reply, options: options, cards: cards)
    }
    func ask(_ variants: [PromptVariant], _ files: [URL], _ id: String?) throws -> Turn {
        let t = try talk.ask(variants, attachments: files, write: write, resume: id, deadline: deadline)
        try? store.record(id: t.chatID, title: t.title) // never lose a reply over bookkeeping
        return t
    }

    var turn: Turn, structured: Any?
    if let schema {
        (turn, structured) = try askStructured(schema: schema) { correction, id in
            if o.engine == .net { return try askNet(correction ?? prompt.full, correction == nil ? prompt.attachments : [], id ?? resume) }
            return try correction.map { try ask(promptVariants($0), [], id) } ?? ask(prompt.variants, prompt.attachments, resume)
        }
    } else {
        turn = o.engine == .net ? try askNet(prompt.full, prompt.attachments, resume) : try ask(prompt.variants, prompt.attachments, resume)
    }
    if o.diff {
        guard let diff = extractDiff(turn.text) else { throw MuseError(.invalidOutput, "odpowiedź nie zawiera diffa", chatID: turn.chatID) }
        turn.text = diff
        if o.apply {
            do { try applyPatch(diff, repo: base, allowed: prompt.textFiles) } catch var e as MuseError { e.chatID = turn.chatID; throw e }
            note("diff nałożony")
        }
    }
    let text = structured.map(jsonLine) ?? (o.diff ? turn.text : turn.textWithCards)
    let reply = replyObject(Reply(turn: turn, structured: structured, duration: app.now() - started, appVersion: o.engine == .app ? LiveMuse.version : nil, engine: o.engine))
    switch o.format {
    case .text:
        out(text); note("czat \(turn.chatID)")
        if !turn.options.isEmpty { note("wybierz, wysyłając treść opcji: ask-muse -r \(turn.chatID) \(shellQuoted(turn.options[0]))") }
    case .json: out(jsonLine(reply))
    case .streamJSON: out(jsonLine(reply.merging(["type": "turn.completed"]) { a, _ in a }))
    }
    if let lastMessage { try text.write(to: lastMessage, atomically: true, encoding: .utf8) }
    if let path = ProcessInfo.processInfo.environment["OM_HARNESS_METADATA_FILE"], !path.isEmpty {
        try jsonLine(["provider": o.engine == .app ? "meta-muse-app" : "meta-muse", "actualModel": NSNull(), "fallbackReason": NSNull()]).write(toFile: path, atomically: true, encoding: .utf8)
    }
}

func doctor() throws {
    func line(_ ok: Bool, _ s: String) { out((ok ? "✅ " : "❌ ") + s) }
    line(LiveMuse.installed != nil, "Muse zainstalowane \(LiveMuse.version.map { "(\($0))" } ?? "")")
    line(LiveMuse.trusted, "uprawnienie Dostępność")
    try requireAccess()
    line(app.isRunning, "Muse uruchomione")
    guard app.isRunning, let s = MuseScreen(windows: app.windows()) else {
        line(false, "okno Muse jest zamknięte (ask-muse otworzy je przy pierwszym pytaniu)"); return
    }
    let parts: [(String, Bool)] = [("nowy czat", s.newChatButton != nil), ("pole wiadomości", s.composer != nil), ("załączniki", s.attachButton != nil),
                                   ("lista czatów", !s.chatRows.isEmpty), ("główny czat", s.mainLink != nil), ("adres czatu", s.route != .other)]
    for (name, ok) in parts { line(ok, "rozpoznaję: \(name)") }
    if parts.contains(where: { !$0.1 }) { throw MuseError(.unrecognized, "część okna jest nierozpoznana (otwarte ustawienia, brak logowania albo nowa wersja Muse)") }
}

func run(_ o: Options) throws {
    let started = app.now()
    let json = o.format != .text
    if o.wake { net = NetMuse(helper: NetMuse.defaultHelper, wake: wakeMuse, interrupted: { signals > 0 }) }
    func session<T>(_ body: (Conversation) throws -> T) throws -> T {
        try requireAccess()
        let lock = try queue(until: started + 60)
        defer { lock.release() }
        let putBack = app.reveal()
        defer { putBack() }
        return try body(Conversation(app: app, titles: { id in store.chats.first { $0.id == id }?.title }))
    }
    switch o.command {
    case .help: out(help)
    case .version: out("ask-muse \(version)")
    case .exec: try exec(o, started: started)
    case .doctor where o.engine == .net:
        do { try net.check(deadline: started + 60) } catch { out("❌ połączenie z Muse przez sieć"); throw error }
        out("✅ połączenie z Muse przez sieć")
    case .doctor: try doctor()
    case .stop:
        let owners = RunLock.owners(directory: home)
        if owners.isEmpty { note("nic nie działa"); return }
        for pid in owners { guard kill(pid, SIGINT) == 0 else { throw MuseError(.failure, "nie można zatrzymać procesu \(pid)") } }
        note("zatrzymuję")
    case .chats where o.engine == .net:
        for c in store.chats { out(json ? jsonLine(["chat_id": c.id, "title": c.title as Any? ?? NSNull()]) : "\(c.id)\t\(c.title ?? "-")") }
    case .chats:
        let titles = try session { try $0.list(deadline: started + 60) }
        for (t, id) in zip(titles, chatIDs(for: titles, known: store.chats)) {
            out(json ? jsonLine(["chat_id": id as Any? ?? NSNull(), "title": t]) : "\(id ?? "-")\t\(t)")
        }
    case .show(let id):
        for m in try o.engine == .net ? net.show(id, deadline: started + 60) : session({ try $0.read(id, deadline: started + 60) }) {
            out(json ? jsonLine(["role": m.role.rawValue, "text": m.text]) : "## \(m.role.rawValue)\n\n\(m.text)\n")
        }
    case .usage where o.engine == .net:
        throw MuseError(.usage, "limit widać tylko w oknie aplikacji: ask-muse usage --engine app")
    case .usage:
        let u = try session { try $0.usage(deadline: started + 60) }
        out(json ? jsonLine(["used_percent": u.usedPercent, "plan": u.plan as Any? ?? NSNull(), "reset": u.reset as Any? ?? NSNull()])
                 : ["wykorzystano \(u.usedPercent)%", u.plan, u.reset].compactMap { $0 }.joined(separator: "\n"))
    }
}

var streaming = false
do {
    let options = try Options.parse(Array(CommandLine.arguments.dropFirst()))
    streaming = options.command == .exec && options.format == .streamJSON
    try run(options)
} catch let e as MuseError {
    if streaming { out(jsonLine(failureObject(e))) }
    note(e.message + (e.chatID.map { " (czat \($0))" } ?? ""))
    exit(e.code.rawValue)
} catch {
    if streaming { out(jsonLine(failureObject(MuseError(.failure, "\(error)")))) }
    note("\(error)")
    exit(ExitCode.failure.rawValue)
}
