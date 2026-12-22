import Foundation

/// One node of the Muse window. Live nodes come from Accessibility, test nodes from memory.
public protocol Element {
    var role: String { get }
    var subrole: String { get }
    var label: String { get }
    var value: String { get }
    var level: Int? { get }
    var url: URL? { get }
    var classes: [String] { get }
    var enabled: Bool { get }
    var focused: Bool { get }
    var children: [Element] { get }
    /// Visible text with whitespace preserved.
    var text: String { get }
    @discardableResult func press() -> Bool
    @discardableResult func set(_ value: String) -> Bool
    @discardableResult func focus() -> Bool
}

extension Element {
    func all(where match: (Element) -> Bool) -> [Element] {
        var out: [Element] = [], stack: [Element] = [self]
        while let e = stack.popLast() {
            if match(e) { out.append(e) }
            stack.append(contentsOf: e.children.reversed())
        }
        return out
    }
    func first(where match: (Element) -> Bool) -> Element? {
        var stack: [Element] = [self]
        while let e = stack.popLast() {
            if match(e) { return e }
            stack.append(contentsOf: e.children.reversed())
        }
        return nil
    }
    var isButton: Bool { role == "AXButton" || role == "AXPopUpButton" }
}
