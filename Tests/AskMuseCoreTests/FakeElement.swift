import Foundation
@testable import AskMuseCore

final class FakeElement: Element {
    var role: String, subrole: String, label: String, value: String, level: Int?, url: URL?, classes: [String]
    var enabled = true, focused = false, kids: [FakeElement]
    var ownText: String?
    var onPress: () -> Void = {}, onSet: (String) -> Void = { _ in }, onFocus: () -> Void = {}
    init(_ role: String, _ subrole: String = "", label: String = "", value: String = "", level: Int? = nil, url: String? = nil,
         classes: [String] = [], text: String? = nil, _ kids: [FakeElement] = []) {
        self.role = role; self.subrole = subrole; self.label = label; self.value = value; self.level = level
        self.url = url.flatMap(URL.init(string:)); self.classes = classes; self.ownText = text; self.kids = kids
    }
    convenience init(_ role: String, _ kids: [FakeElement]) { self.init(role, "", kids) }
    var children: [Element] { kids }
    var text: String { ownText ?? (role == "AXStaticText" ? value : kids.filter { !$0.isButton }.map(\.text).joined(separator: "\n")) }
    func press() -> Bool { onPress(); return true }
    func set(_ v: String) -> Bool { value = v; onSet(v); return true }
    func focus() -> Bool { focused = true; onFocus(); return true }
}

func T(_ s: String) -> FakeElement { FakeElement("AXStaticText", value: s) }
func G(_ kids: FakeElement..., classes: [String] = [], text: String? = nil) -> FakeElement { FakeElement("AXGroup", classes: classes, text: text, kids) }
func B(_ label: String) -> FakeElement { FakeElement("AXButton", label: label) }
func user(_ s: String) -> FakeElement { G(T("Ty:"), G(T(s)), classes: ["hatch-chat-groupable-bubble"]) }
func assistant(_ blocks: FakeElement...) -> FakeElement {
    let tools = G(B("Odpowiedz"), classes: ["contents"])
    return G(G(FakeElement("AXGroup", classes: ["contents"], blocks + [tools]), classes: ["contents"]), classes: ["flex", "flex-col"])
}
func code(_ language: String, _ body: String) -> [FakeElement] {
    [T(language), B("Kopiuj kod"), B("Pobierz kod"),
     FakeElement("AXGroup", "AXPreformattedStyleGroup", [FakeElement("AXGroup", "AXCodeStyleGroup", text: body, [T(body.replacingOccurrences(of: "    ", with: ""))])])]
}
func window(path: String, log: [FakeElement] = [], extra: [FakeElement] = []) -> FakeElement {
    let l = FakeElement("AXGroup", "AXApplicationLog", label: "Wiadomości czatu", log)
    return FakeElement("AXWindow", [FakeElement("AXWebArea", url: "https://muse.ai\(path)", [FakeElement("AXLink", label: "Czat"), l] + extra)])
}
