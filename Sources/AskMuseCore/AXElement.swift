import ApplicationServices
import Foundation

struct AXElement: Element {
    let ref: AXUIElement

    func attribute(_ name: String) -> AnyObject? {
        var v: AnyObject?
        return AXUIElementCopyAttributeValue(ref, name as CFString, &v) == .success ? v : nil
    }
    private func string(_ name: String) -> String { attribute(name) as? String ?? "" }

    var role: String { string("AXRole") }
    var subrole: String { string("AXSubrole") }
    var identifier: String { string("AXIdentifier") }
    var label: String { let d = string("AXDescription"); return d.isEmpty ? string("AXTitle") : d }
    var value: String { string("AXValue") }
    var level: Int? { (attribute("AXValue") as? NSNumber)?.intValue }
    var url: URL? { attribute("AXURL") as? URL }
    var classes: [String] { attribute("AXDOMClassList") as? [String] ?? [] }
    var enabled: Bool { attribute("AXEnabled") as? Bool ?? false }
    var focused: Bool { attribute("AXFocused") as? Bool ?? false }
    var children: [Element] { (attribute("AXChildren") as? [AXUIElement] ?? []).map(AXElement.init) }

    /// Text marker ranges keep indentation and blank lines; AXValue of child nodes does not.
    var text: String {
        var range: AnyObject?, out: AnyObject?
        AXUIElementCopyParameterizedAttributeValue(ref, "AXTextMarkerRangeForUIElement" as CFString, ref, &range)
        if let range { AXUIElementCopyParameterizedAttributeValue(ref, "AXStringForTextMarkerRange" as CFString, range, &out) }
        return out as? String ?? value
    }
    @discardableResult func press() -> Bool { AXUIElementPerformAction(ref, "AXPress" as CFString) == .success }
    @discardableResult func set(_ v: String) -> Bool { AXUIElementSetAttributeValue(ref, "AXValue" as CFString, v as CFString) == .success }
    @discardableResult func focus() -> Bool { AXUIElementSetAttributeValue(ref, "AXFocused" as CFString, kCFBooleanTrue) == .success }
}
