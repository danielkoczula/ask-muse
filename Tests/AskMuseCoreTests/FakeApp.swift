import Foundation
@testable import AskMuseCore

/// A small simulation of Muse: chats, drafts, a reply that takes time, and a user who may interfere.
final class FakeApp: MuseApp {
    struct Chat { var id: String; var title: String; var log: [FakeElement]; var busyUntil: Double?; var reply: String? }
    var clock = 0.0
    var path = "/thread/user" { didSet { if path != oldValue { reopen() } } }
    var open = true, chats: [Chat] = [], drafts: [String: String] = [:]
    var replyDelay = 3.0, reply = "odpowiedź", stops = 0, sent: [(path: String, text: String)] = [], attached: [String] = []
    var approval = false, limit = false, events: [(at: Double, run: () -> Void)] = [], focusedRow: String?, cancelAt: Double?
    var onSet: (() -> Void)?, onReturn: (() -> Void)?, pressedApproval = false, flickerAfterSend = false, flickerUntil = 0.0
    var smartQuotes = false, chips: [String: [String]] = [:], attachFails = false, sendDisabled = false, sendIgnored = false, sentFiles: [[String]] = [], coveredWindow = false
    var routeDelay: Double?, approvalIdle = false, rowsHidden = false

    /// A covered window stops revealing the reply until the chat is opened again.
    var partial = "", hidden: [String: FakeElement] = [:]
    func reopen() { if let i = index, let full = hidden.removeValue(forKey: chats[i].id) { chats[i].log[chats[i].log.count - 1] = full } }

    init() { chats = [Chat(id: "user", title: "Czat użytkownika", log: [], busyUntil: nil, reply: nil)] }
    func now() -> Double { clock }
    func sleep(_ s: Double) throws {
        clock += s
        let due = events.filter { $0.at <= clock }; events.removeAll { $0.at <= clock }; due.forEach { $0.run() }
        for i in chats.indices where chats[i].busyUntil.map({ $0 <= clock }) == true {
            chats[i].busyUntil = nil; if let r = chats[i].reply { let full = assistant(G(T(r))); chats[i].log.append(coveredWindow ? assistant(G(T(partial))) : full); if coveredWindow { hidden[chats[i].id] = full } }
        }
        if let c = cancelAt, clock >= c { cancelAt = nil; throw MuseError(.interrupted, "przerwano") }
    }
    func openWindow() throws { open = true }
    func attach(_ file: URL, using button: Element) throws { attached.append(file.lastPathComponent); if !attachFails { chips[path, default: []].append(file.lastPathComponent) } }
    func pressEscape() {}
    func pressReturn(on element: Element) { onReturn?(); if let r = focusedRow { path = "/thread/\(r)"; focusedRow = nil } }
    var index: Int? { chats.firstIndex { path == "/thread/\($0.id)" } }

    func windows() -> [Element] {
        guard open else { return [] }
        var extra: [FakeElement] = []
        let here = path, new = B("Nowy czat poboczny"); new.onPress = { self.path = "/thread/new" }
        extra.append(new)
        for c in chats where !rowsHidden { let r = FakeElement("AXButton", label: c.title, classes: ["group/nav-row"]); r.onFocus = { self.focusedRow = c.id }; extra.append(r) }
        let field = FakeElement("AXTextArea", label: index.map { "Message in " + chats[$0].title } ?? "Wiadomość", value: drafts[here] ?? "")
        field.onSet = { self.drafts[here] = self.smartQuotes ? $0.replacingOccurrences(of: "\"", with: "”") : $0; self.onSet?() }
        extra += [field, B("Załącz plik")]
        for _ in chips[here] ?? [] { let x = B("Usuń załącznik"); x.onPress = { self.chips[here]!.removeLast() }; extra.append(x) }
        let busy = index.map { chats[$0].busyUntil != nil } ?? false
        if busy && clock >= flickerUntil { let s = B("Zatrzymaj"); s.onPress = { self.stops += 1; self.chats[self.index!].busyUntil = nil }; extra.append(s) }
        else if !(drafts[here] ?? "").isEmpty { let s = B("Wyślij"); s.onPress = { self.send() }; s.enabled = !sendDisabled; extra.append(s) }
        if approval && busy || approvalIdle && index != nil { let a = B("Zezwól raz"); a.onPress = { self.pressedApproval = true }; extra.append(a) }
        if limit { extra.append(T("Wykorzystano limit.")) }
        let w = window(path: here, log: index.map { chats[$0].log } ?? [], extra: extra)
        w.kids[0].kids[0].onPress = { self.path = "/" }
        return [w]
    }
    func send() {
        if sendIgnored { return }
        let text = drafts[path] ?? ""; drafts[path] = ""; sentFiles.append(chips.removeValue(forKey: path) ?? []); sent.append((path, text))
        if path == "/thread/new" { let id = "new\(chats.count)"; chats.append(Chat(id: id, title: "Tytuł \(id)", log: [], busyUntil: nil, reply: nil))
            if let d = routeDelay {
                let i = chats.count - 1
                chats[i].log.append(user(text)); chats[i].busyUntil = clock + d + replyDelay; chats[i].reply = reply
                events.append((clock + d, { self.path = "/thread/\(id)" })); return
            }
            path = "/thread/\(id)" }
        guard let i = index, !limit else { return }
        chats[i].log.append(user(text)); chats[i].busyUntil = clock + replyDelay; chats[i].reply = reply
        if flickerAfterSend { flickerUntil = clock + 1 }
    }
}
