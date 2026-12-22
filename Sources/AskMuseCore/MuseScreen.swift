import Foundation

public enum Route: Equatable { case main, new, thread(String), other }
public struct Message: Equatable {
    public enum Role: String { case user, assistant }
    public var role: Role
    public var text: String
}

/// Polish labels seen live; English ones come from the app's translation file and are untested.
enum Labels {
    static let send: Set = ["Wyślij", "Send"]
    static let stop: Set = ["Zatrzymaj", "Stop"]
    static let newChat: Set = ["Nowy czat poboczny", "New side chat"]
    static let attach: Set = ["Załącz plik", "Attach file"]
    static let removeAttachment: Set = ["Usuń załącznik", "Remove attachment"]
    static let mainLink: Set = ["Czat", "Chat"]
    static let settings: Set = ["Ustawienia", "Settings"]
    static let you: Set = ["Ty:", "You:"]
    static let mainRow = ["Główny czat", "Main chat"]
    static let approval = ["Zezwól", "Zawsze zezwalaj", "Zatwierdź", "Allow", "Always allow", "Approve"]
    static let unread = [" Nieprzeczytane aktualizacje", " Unread updates"]
    static let limit = ["Wykorzystano limit", "No remaining usage"]
    static let titlePrefix = "Message in "
}

/// A reading of the Muse window. Queries are live; nil means "not recognised", never a guess.
public struct MuseScreen {
    let web: Element

    public init?(windows: [Element]) {
        for w in windows { if let web = w.first(where: { $0.role == "AXWebArea" }) { self.web = web; return } }
        return nil
    }

    public var route: Route {
        guard let path = web.url?.path else { return .other }
        if path == "/" || path.isEmpty { return .main }
        let parts = path.split(separator: "/")
        guard parts.count == 2, parts[0] == "thread" else { return .other }
        return parts[1] == "new" ? .new : .thread(String(parts[1]))
    }

    private var log: Element? { web.first { $0.subrole == "AXApplicationLog" } }

    private static func isRow(_ e: Element) -> Bool { e.classes.contains("group/nav-row") }

    /// Elements outside the conversation and the chat list, so neither messages nor chat titles can look like a control.
    private func chrome(rows: Bool = false, log: Bool = false, _ match: (Element) -> Bool) -> [Element] {
        var out: [Element] = [], stack: [Element] = [web]
        while let e = stack.popLast() {
            if !log && e.subrole == "AXApplicationLog" || !rows && Self.isRow(e) { continue }
            if match(e) { out.append(e) }
            stack.append(contentsOf: e.children.reversed())
        }
        return out
    }
    private func only(_ list: [Element]) -> Element? { list.count == 1 ? list[0] : nil }
    private func button(_ labels: Set<String>) -> Element? { only(chrome { $0.isButton && labels.contains($0.label) }) }

    public var composer: Element? { only(chrome { $0.role == "AXTextArea" }) }
    public var chatTitle: String? {
        guard let l = composer?.label, l.hasPrefix(Labels.titlePrefix) else { return nil }
        return String(l.dropFirst(Labels.titlePrefix.count))
    }
    public var sendButton: Element? { button(Labels.send) }
    public var stopButton: Element? { button(Labels.stop) }
    public var isRunning: Bool { stopButton != nil }
    public var newChatButton: Element? { button(Labels.newChat) }
    public var attachButton: Element? { button(Labels.attach) }
    public var settingsButton: Element? { button(Labels.settings) }
    public var mainLink: Element? { only(chrome { $0.role == "AXLink" && Labels.mainLink.contains($0.label) }) }

    /// One per file waiting in the composer. Muse keeps these in the draft, just like text.
    var removeAttachmentButtons: [Element] { chrome { $0.isButton && Labels.removeAttachment.contains($0.label) } }
    var dialogTexts: [String] {
        web.first { $0.subrole == "AXApplicationDialog" }?.all { $0.role == "AXStaticText" }.map(\.value) ?? []
    }
    func menuItem(_ labels: Set<String>) -> Element? {
        web.first { e in e.role == "AXMenuItem" && labels.contains { e.label.hasPrefix($0) } }
    }

    public var chatRows: [Element] {
        chrome(rows: true) { e in
            e.role == "AXButton" && Self.isRow(e) && !Labels.mainRow.contains { e.label.hasPrefix($0) }
        }
    }

    public var messages: [Message] {
        var out: [Message] = []
        for e in log?.children ?? [] {
            if e.classes.contains("hatch-chat-groupable-bubble"),
               let you = e.first(where: { $0.role == "AXStaticText" }), Labels.you.contains(you.value) {
                let body = e.children.filter { !($0.role == "AXStaticText" && $0.value == you.value) }.map(\.text).joined(separator: "\n")
                out.append(Message(role: .user, text: body))
            } else if e.classes.contains("flex-col") {
                let text = markdown(e)
                if text.isEmpty { continue }
                if out.last?.role == .assistant { out[out.count - 1].text += "\n\n" + text } else { out.append(Message(role: .assistant, text: text)) }
            }
        }
        return out
    }

    /// The last reply exists but shows no text yet.
    var hasUnrevealedReply: Bool {
        guard let e = log?.children.last(where: { $0.classes.contains("flex-col") || $0.classes.contains("hatch-chat-groupable-bubble") }) else { return false }
        return e.classes.contains("flex-col") && markdown(e).isEmpty
    }

    /// Any approval button, wherever it is drawn. Reply text is not a button, so it cannot trigger this.
    public var needsApproval: Bool {
        !chrome(log: true) { e in e.isButton && Labels.approval.contains { e.label.hasPrefix($0) } }.isEmpty
    }
    public var limitReached: Bool {
        !chrome { e in e.role == "AXStaticText" && Labels.limit.contains { e.value.hasPrefix($0) } }.isEmpty
    }
}

// MARK: - Markdown

private let blockRoles: Set = ["AXHeading", "AXList", "AXTable"]
private func isList(_ e: Element) -> Bool { e.classes.contains("list-inside") }
private func isBlock(_ e: Element) -> Bool { blockRoles.contains(e.role) || isList(e) || e.subrole == "AXPreformattedStyleGroup" }

/// Rebuilds Markdown from the rendered reply. Bold and italics are not exposed by the app and are lost.
func markdown(_ root: Element) -> String { blocks(root).joined(separator: "\n\n") }

private func blocks(_ e: Element) -> [String] {
    var out: [String] = []
    let kids = e.children
    for (i, k) in kids.enumerated() {
        if k.isButton { continue }
        if k.role == "AXStaticText" {
            // A language label is followed by the code toolbar, not by prose.
            let next = kids[(i + 1)...].first { !$0.isButton }
            let labelsCode = i + 1 < kids.count && (kids[i + 1].isButton || kids[i + 1].subrole == "AXPreformattedStyleGroup") && next?.subrole == "AXPreformattedStyleGroup"
            if !labelsCode { out.append(clean(k.value)) }
        } else if k.subrole == "AXPreformattedStyleGroup" {
            let label = kids[..<i].last { !$0.isButton }
            out.append(fence(k.text, language: label?.role == "AXStaticText" ? label!.value : ""))
        } else if k.role == "AXHeading" {
            out.append(String(repeating: "#", count: min(max(k.level ?? 1, 1), 6)) + " " + clean(k.text))
        } else if isList(k) {
            out.append(list(k, indent: ""))
        } else if k.role == "AXTable" {
            out.append(table(k))
        } else if k.role == "AXLink" {
            let title = k.first { $0.role == "AXStaticText" }?.value ?? k.label
            out.append(k.url.map { "[\(title)](\($0.absoluteString))" } ?? title)
        } else if k.first(where: isBlock) != nil || k.classes.contains("contents") || k.classes.contains("flex-col") {
            out += blocks(k)
        } else {
            out.append(inline(k))
        }
    }
    return out.filter { !$0.isEmpty }
}

private func clean(_ s: String) -> String {
    s.replacingOccurrences(of: "\u{FFFC}", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
}

private func inline(_ e: Element) -> String {
    var text = clean(e.text), from = text.startIndex
    for link in e.all(where: { $0.role == "AXLink" }) {
        let title = clean(link.text)
        guard let url = link.url?.absoluteString, !title.isEmpty, title != url, let r = text.range(of: title, range: from..<text.endIndex) else { continue }
        let replacement = "[\(title)](\(url))", offset = text.distance(from: text.startIndex, to: r.lowerBound) + replacement.count
        text.replaceSubrange(r, with: replacement)
        from = text.index(text.startIndex, offsetBy: offset)
    }
    return text
}

private func fence(_ body: String, language: String) -> String {
    var ticks = "```"
    while body.contains(ticks) { ticks += "`" }
    return ticks + language + "\n" + body + (body.hasSuffix("\n") ? "" : "\n") + ticks
}

private func list(_ e: Element, indent: String) -> String {
    e.children.enumerated().map { i, item in
        let marker = item.first { $0.role == "AXListMarker" }
        let nested = item.children.filter(isList)
        var own = inline(item)
        for n in nested { if let r = own.range(of: clean(n.text), options: .backwards) { own.removeSubrange(r) } }
        own = clean(own)
        let bullet: String
        if let marker {
            let number = marker.value.filter(\.isNumber)
            bullet = number.isEmpty ? "-" : number + "."
            // Only a marker followed by a space, so "1000 zł" and "3.5 kg" keep their digits.
            if let p = [bullet, marker.value].first(where: { !$0.isEmpty && own.hasPrefix($0) && own.dropFirst($0.count).first?.isWhitespace == true }) {
                own = clean(String(own.dropFirst(p.count)))
            }
        } else {
            bullet = e.role == "AXList" ? "\(i + 1)." : "-"
            if own.hasPrefix("•") { own = clean(String(own.dropFirst())) }
        }
        let deeper = indent + String(repeating: " ", count: bullet.count + 1)
        return ([indent + bullet + " " + own.replacingOccurrences(of: "\n", with: "\n" + deeper)] + nested.map { list($0, indent: deeper) }).joined(separator: "\n")
    }.joined(separator: "\n")
}

private func table(_ e: Element) -> String {
    let rows = e.children.filter { $0.role == "AXRow" }.map { row in
        "| " + row.children.map { inline($0).replacingOccurrences(of: "|", with: "\\|").replacingOccurrences(of: "\n", with: " ") }.joined(separator: " | ") + " |"
    }
    guard let head = rows.first, let columns = e.children.first(where: { $0.role == "AXRow" })?.children.count else { return "" }
    return ([head, "| " + Array(repeating: "---", count: columns).joined(separator: " | ") + " |"] + rows.dropFirst()).joined(separator: "\n")
}
