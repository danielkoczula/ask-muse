import Foundation

public protocol MuseApp: AnyObject {
    func windows() -> [Element]
    /// Opens the Muse window when the app has none.
    func openWindow() throws
    /// Sends Return to Muse only, and only while `element` has the focus.
    func pressReturn(on element: Element)
    func pressEscape()
    /// Picks `file` in the dialog opened by `button`; throws without attaching when unsure.
    func attach(_ file: URL, using button: Element) throws
    func now() -> Double
    /// Throws `.interrupted` when the user pressed Ctrl+C.
    func sleep(_ seconds: Double) throws
}

public struct Turn: Equatable {
    public var chatID: String, title: String?, text: String
    /// Quick replies Muse offers as buttons; answer by sending the text of one.
    public var options: [String]
    /// Images, files and links shown beside the text: kind, title, text (one line for the terminal), and url or mime.
    public var cards: [[String: String]]
    public var textWithCards: String { ([text] + cards.compactMap { $0["text"] }).filter { !$0.isEmpty }.joined(separator: "\n\n") }
    public init(chatID: String, title: String?, text: String, options: [String] = [], cards: [[String: String]] = []) { self.chatID = chatID; self.title = title; self.text = text; self.options = options; self.cards = cards }
}

/// Drives one turn at a time. Every step re-reads the window, because the user may be using it too.
public final class Conversation {
    private let app: MuseApp, titles: (String) -> String?, onStart: (String) -> Void
    private var deadline = 0.0
    /// The view to return to; follows the user when they switch chats themselves.
    private var origin = Route.main
    private var switches = 0
    private var title: String?

    private struct Draft {
        enum Delivery { case none, pressed, accepted }
        var text = "", typed = false, files = 0, delivery = Delivery.none
    }
    /// What this turn has put into the composer.
    private var draft = Draft()

    public init(app: MuseApp, titles: @escaping (String) -> String? = { _ in nil }, onStart: @escaping (String) -> Void = { _ in }) {
        self.app = app; self.titles = titles; self.onStart = onStart
    }

    /// `write` stores a text file and returns where; it is called only for the variant that is sent.
    public func ask(_ variants: [PromptVariant], attachments: [URL] = [], write: (TextFile) throws -> URL, resume: String? = nil, deadline: Double) throws -> Turn {
        try begin(deadline)
        draft = Draft()
        var chatID = resume
        let target = resume.map(Route.thread) ?? .new
        do {
            let before = try type(variants, attachments, write, into: target)
            let id = try resume ?? identifyNewChat(draft.text)
            chatID = id
            onStart(id)
            let text = try awaitReply(to: draft.text, in: id, usersBefore: before)
            let title = screen()?.chatTitle
            restore()
            return Turn(chatID: id, title: title, text: text)
        } catch var error as MuseError {
            let cancelled = error.code == .timeout || error.code == .interrupted
            if draft.delivery == .pressed {
                self.deadline = app.now() + 3
                draft.delivery = (try? wait(3, for: { accepted(in: target) })) == true ? .accepted : .none
            }
            if draft.delivery == .accepted {
                if chatID == nil, cancelled { // the message is out, so find its chat to stop it and to report it
                    self.deadline = app.now() + 10
                    chatID = try? identifyNewChat(draft.text)
                    if let chatID { onStart(chatID) }
                }
                if let chatID, cancelled { stop(chatID) }
                if error.code == .usage { error = MuseError(.unrecognized, "wiadomość wysłana, ale nie udało się wrócić do jej czatu") }
                error.chatID = chatID
            } else {
                error.chatID = resume
                if draft.typed { clearDraft(in: target) }
            }
            if error.code != .approval { restore() }
            throw error
        }
    }

    public func read(_ id: String, deadline: Double) throws -> [Message] {
        try begin(deadline)
        defer { restore() }
        if screen()?.route == .thread(id) { try go(.new) } // a covered window shows cut replies until the chat is reopened
        try open(id)
        var last: [Message] = [], since = app.now()
        while true { // the history loads after the route changes
            let now = screen()?.messages ?? []
            if now != last { last = now; since = app.now() }
            if app.now() - since >= (last.isEmpty ? 5 : 1) { return last }
            try tick()
        }
    }

    /// Titles as shown in the sidebar, newest first.
    public func list(deadline: Double) throws -> [String] {
        try begin(deadline)
        return screen()?.chatRows.map(\.label) ?? []
    }

    /// Reads the weekly limit from Settings, then closes the dialog.
    public func usage(deadline: Double) throws -> Usage {
        try begin(deadline)
        guard let button = screen()?.settingsButton else { throw MuseError(.unrecognized, "nie widzę przycisku ustawień") }
        button.focus()
        guard try wait(2, for: { button.focused }) else { throw MuseError(.unrecognized, "nie mogę otworzyć ustawień") }
        app.pressReturn(on: button)
        defer {
            self.deadline = app.now() + 6
            for _ in 0..<3 where screen()?.composer == nil || screen()?.dialogTexts.isEmpty == false || screen()?.menuItem(Labels.settings) != nil {
                app.pressEscape(); try? tick(0.6)
            }
        }
        guard try wait(4, for: { screen()?.menuItem(Labels.settings) != nil }) else { throw MuseError(.unrecognized, "menu ustawień się nie otworzyło") }
        screen()?.menuItem(Labels.settings)?.press()
        var found: Usage?
        _ = try wait(8) { found = parseUsage(screen()?.dialogTexts ?? []); return found != nil }
        guard let found else { throw MuseError(.unrecognized, "nie znalazłem sekcji „Użycie”") }
        return found
    }

    // MARK: steps

    private func screen() -> MuseScreen? { MuseScreen(windows: app.windows()) }

    private func tick(_ seconds: Double = 0.3) throws {
        if app.now() >= deadline { throw MuseError(.timeout, "przekroczono limit czasu") }
        try app.sleep(seconds)
    }
    private func wait(_ seconds: Double, for ready: () throws -> Bool) throws -> Bool {
        let end = app.now() + seconds
        while true {
            if try ready() { return true }
            if app.now() >= end { return false }
            try tick(0.15)
        }
    }

    private func begin(_ deadline: Double) throws {
        self.deadline = deadline; switches = 0; title = nil
        if screen() == nil {
            try app.openWindow()
            guard try wait(15, for: { screen()?.newChatButton != nil }) else { throw MuseError(.unavailable, "nie udało się otworzyć okna Muse") }
        }
        guard try wait(5, for: { screen()?.newChatButton != nil }) else {
            throw MuseError(.unrecognized, "nie rozpoznaję okna Muse (niezalogowane, otwarte ustawienia albo nowa wersja aplikacji)")
        }
        while let s = screen(), s.isRunning {
            if s.needsApproval {
                var id: String?
                if case .thread(let open) = s.route { id = open }
                throw MuseError(.approval, "otwarty czat czeka na zgodę; zdecyduj w aplikacji", chatID: id)
            }
            try tick(0.5)
        }
        origin = screen()?.route ?? .main
    }

    private func go(_ target: Route) throws {
        if case .thread(let id) = target { return try open(id) }
        if screen()?.route != .new {
            guard let button = screen()?.newChatButton else { throw MuseError(.unrecognized, "nie widzę przycisku nowego czatu") }
            button.press()
        }
        guard try wait(8, for: { screen()?.route == .new && screen()?.composer != nil }) else { throw MuseError(.unrecognized, "nowy czat się nie otworzył") }
    }

    /// Rows do not expose IDs, so open candidates (known title first) and check the address.
    private func open(_ id: String) throws {
        let ready = { [self] in screen()?.route == .thread(id) && screen()?.composer != nil }
        if screen()?.route == .thread(id), try wait(5, for: ready) { return }
        let labels = screen()?.chatRows.map(\.label) ?? []
        let known = title ?? titles(id)
        let order = labels.indices.filter { known != nil && labels[$0].hasPrefix(known!) } + labels.indices.filter { known == nil || !labels[$0].hasPrefix(known!) }
        for i in order {
            guard let rows = screen()?.chatRows, i < rows.count else { continue }
            let from = screen()?.route
            rows[i].focus()
            guard try wait(1, for: { rows[i].focused }) else { continue }
            app.pressReturn(on: rows[i])
            _ = try wait(2.5, for: { screen()?.route != from })
            if try wait(screen()?.route == .thread(id) ? 5 : 0, for: ready) { return }
        }
        throw MuseError(.usage, "nie znaleziono czatu \(id)", chatID: id)
    }

    private func noteSwitch() throws {
        switches += 1
        if let r = screen()?.route { origin = r }
        if switches > 1 { throw MuseError(.unrecognized, "czat został przełączony w trakcie pracy") }
    }

    private func accepted(in target: Route) -> Bool {
        screen().map { $0.route != target || $0.composer?.value != draft.text } ?? false
    }

    /// Types and sends the first variant that survives typing; returns how many user messages the chat had before.
    private func type(_ variants: [PromptVariant], _ attachments: [URL], _ write: (TextFile) throws -> URL, into target: Route) throws -> Int {
        var remaining = variants[...], attached = false
        while true {
            guard let variant = remaining.first else { throw MuseError(.unrecognized, "Muse zmienia wpisany tekst, nic nie wysłano") }
            try go(target)
            if screen()?.needsApproval == true { throw MuseError(.approval, "Muse prosi o zgodę w tym czacie; zdecyduj w aplikacji, nic nie wysłano") }
            guard let field = screen()?.composer, field.value.isEmpty || (draft.typed && resembles(field.value, draft.text)) else {
                throw MuseError(.unrecognized, "w polu wiadomości jest już czyjś szkic, nic nie wysłano")
            }
            guard draft.typed || screen()?.removeAttachmentButtons.isEmpty == true else { throw MuseError(.unrecognized, "w nowej wiadomości czeka już czyjś załącznik, nic nie wysłano") }
            guard screen()?.route == target else { try noteSwitch(); continue }
            draft.text = variant.text; draft.typed = true
            field.set(variant.text)
            try tick(0.6) // autocorrect runs shortly after the text lands
            guard screen()?.route == target, let now = screen()?.composer else { try noteSwitch(); continue }
            if now.value != variant.text { // macOS turned "x" into „x”, which would corrupt code
                guard now.value.isEmpty || resembles(now.value, variant.text) else { throw MuseError(.unrecognized, "ktoś pisze w tym samym polu, nic nie wysłano") }
                now.set("")
                remaining.removeFirst()
                continue
            }
            if !attached {
                for (i, file) in try (attachments + variant.files.map(write)).enumerated() {
                    guard screen()?.route == target, let button = screen()?.attachButton else { throw MuseError(.unrecognized, "nie widzę przycisku załącznika") }
                    draft.files = i + 1
                    try app.attach(file, using: button)
                    guard try wait(20, for: { screen()?.removeAttachmentButtons.count == i + 1 }) else { throw MuseError(.unrecognized, "Muse nie pokazało załącznika \(file.lastPathComponent)") }
                }
                attached = true
            }
            let files = draft.files
            func intact(_ s: MuseScreen) -> Bool { s.composer?.value == variant.text && s.removeAttachmentButtons.count == files }
            let ready = try wait(files == 0 ? 15 : 90, for: {
                guard let s = screen() else { return false }
                return s.route != target || s.removeAttachmentButtons.count > files || (intact(s) && s.sendButton?.enabled == true)
            })
            guard ready else { throw MuseError(.unrecognized, "nie mogę wysłać wiadomości") }
            let before = target == .new ? 0 : screen()?.messages.filter { $0.role == .user }.count ?? 0
            guard let s = screen(), s.route == target else { try noteSwitch(); continue }
            if s.needsApproval { throw MuseError(.approval, "Muse prosi o zgodę w tym czacie; zdecyduj w aplikacji, nic nie wysłano") }
            guard intact(s), let send = s.sendButton else { throw MuseError(.unrecognized, "treść lub załączniki zmieniły się tuż przed wysłaniem, nic nie wysłano") }
            draft.delivery = .pressed
            send.press() // its result is unreliable; the emptied composer is the proof
            guard try wait(10, for: { accepted(in: target) }) else {
                draft.delivery = .none
                throw MuseError(.unrecognized, "Muse nie przyjęło wiadomości, nic nie wysłano")
            }
            draft.delivery = .accepted
            return before
        }
    }

    private func identifyNewChat(_ prompt: String) throws -> String {
        var found: String?
        _ = try wait(20) {
            guard let s = screen() else { return false }
            if case .thread(let id) = s.route, s.messages.contains(where: { $0.role == .user && same($0.text, prompt) }) { found = id; return true }
            return s.limitReached
        }
        if let found { return found }
        if screen()?.limitReached == true { throw MuseError(.limit, "wykorzystano limit Muse") }
        throw MuseError(.unrecognized, "wiadomość wysłana, ale nie udało się ustalić ID czatu")
    }

    private func awaitReply(to prompt: String, in id: String, usersBefore: Int) throws -> String {
        var sawRunning = false, reopened = false, last = "", since = app.now()
        while true {
            guard let s = screen() else { try tick(); continue }
            guard s.route == .thread(id) else { try noteSwitch(); try open(id); since = app.now(); continue }
            if s.needsApproval { throw MuseError(.approval, "Muse prosi o zgodę; zdecyduj w aplikacji") }
            let messages = s.messages
            if s.isRunning {
                sawRunning = true; reopened = false; since = app.now()
            } else {
                let started = sawRunning || messages.filter { $0.role == .user }.count > usersBefore
                var text = ""
                if started, let i = messages.lastIndex(where: { $0.role == .user && same($0.text, prompt) }), i + 1 < messages.count, messages[i + 1].role == .assistant {
                    text = messages[i + 1].text
                }
                if text != last { last = text; since = app.now() }
                let quiet = app.now() - since
                if reopened, !text.isEmpty, quiet >= 1.5 { return text }
                if !reopened, started, quiet >= 1.5, !text.isEmpty || s.hasUnrevealedReply {
                    // A covered window stops revealing the reply, so what is visible may be cut. A reopened chat is complete.
                    title = s.chatTitle
                    try go(.new); try open(id)
                    reopened = true; last = ""; since = app.now()
                    continue
                }
                if text.isEmpty, quiet >= 3, s.limitReached { throw MuseError(.limit, "wykorzystano limit Muse") }
                if text.isEmpty, quiet >= 60 { throw MuseError(.failure, "Muse nie odpowiedziało") }
            }
            try tick()
        }
    }

    // MARK: cleanup, best effort within a short grace period

    private func stop(_ id: String) {
        deadline = app.now() + 10
        try? open(id)
        if let s = screen(), s.route == .thread(id) { s.stopButton?.press() }
    }
    private func clearDraft(in target: Route) {
        deadline = app.now() + 10
        try? go(target)
        guard let s = screen(), s.route == target else { return }
        if let c = s.composer, resembles(c.value, draft.text) { c.set("") }
        // The composer had no files when we started. More than we added means one is the user's, so leave them all.
        guard s.removeAttachmentButtons.count <= draft.files else { return }
        for _ in 0..<draft.files { guard let b = screen()?.removeAttachmentButtons.last else { break }; b.press(); try? app.sleep(0.2) }
    }
    private func restore() {
        deadline = app.now() + 10
        guard screen()?.route != origin else { return }
        switch origin {
        case .main: screen()?.mainLink?.press()
        case .new, .thread: try? go(origin)
        case .other: break
        }
    }
}

private func compact(_ s: String) -> [Unicode.Scalar] { s.unicodeScalars.filter { !CharacterSet.whitespacesAndNewlines.contains($0) } }
/// For sent messages only a prefix counts, because Muse may fold long ones.
private func same(_ a: String, _ b: String) -> Bool { compact(a).prefix(300) == compact(b).prefix(300) }
/// Equal apart from what autocorrect changes: quotes, dashes and dots.
private func resembles(_ a: String, _ b: String) -> Bool {
    func plain(_ s: String) -> [Unicode.Scalar] {
        compact(s.replacingOccurrences(of: "…", with: "...")).filter { !"\"'`„”“«»‘’‚-–—".unicodeScalars.contains($0) }
    }
    return a == b || !plain(a).isEmpty && plain(a) == plain(b)
}
