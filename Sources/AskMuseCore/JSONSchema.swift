import Foundation

/// The subset of JSON Schema used by the course harness. Anything else is refused up front.
public struct JSONSchema {
    private let root: [String: Any]
    private static let types: Set<String> = ["object", "array", "string", "number", "integer", "boolean", "null"]
    private static let keywords: Set<String> = ["type", "enum", "const", "items", "properties", "required", "additionalProperties", "minimum", "maximum"]
    private static let annotations: Set<String> = ["$schema", "$id", "title", "description", "default", "examples"]

    public init(data: Data) throws {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            throw MuseError(.usage, "schemat nie jest obiektem JSON")
        }
        try Self.check(root, "$")
        self.root = root
    }

    private static func check(_ s: [String: Any], _ path: String) throws {
        func bad(_ m: String) -> MuseError { MuseError(.usage, "schemat \(path): \(m)") }
        for (key, value) in s where !annotations.contains(key) {
            guard keywords.contains(key) else { throw bad("nieobsługiwane słowo „\(key)”") }
            switch key {
            case "type":
                let names = (value as? [String]) ?? (value as? String).map { [$0] } ?? []
                if names.isEmpty || !types.isSuperset(of: names) { throw bad("zły „type”") }
            case "enum": if !(value is [Any]) { throw bad("zły „enum”") }
            case "required": if !(value is [String]) { throw bad("zły „required”") }
            case "minimum", "maximum": if kind(value) != "number" && kind(value) != "integer" { throw bad("zły „\(key)”") }
            case "properties":
                guard let p = value as? [String: [String: Any]] else { throw bad("zły „properties”") }
                for (name, sub) in p { try check(sub, "\(path).\(name)") }
            case "items":
                guard let sub = value as? [String: Any] else { throw bad("zły „items”") }
                try check(sub, "\(path)[]")
            case "additionalProperties":
                if let sub = value as? [String: Any] { try check(sub, "\(path).*") } else if kind(value) != "boolean" { throw bad("złe „additionalProperties”") }
            default: break
            }
        }
    }

    private static func kind(_ v: Any) -> String {
        if v is NSNull { return "null" }
        if let n = v as? NSNumber {
            if CFGetTypeID(n) == CFBooleanGetTypeID() { return "boolean" }
            return n.doubleValue.rounded() == n.doubleValue ? "integer" : "number"
        }
        if v is String { return "string" }
        return v is [Any] ? "array" : "object"
    }
    private static func equal(_ a: Any, _ b: Any) -> Bool {
        (kind(a) == "boolean") == (kind(b) == "boolean") && (a as AnyObject).isEqual(b)
    }

    public func validate(_ value: Any) -> [String] { Self.validate(value, root, "$") }

    private static func validate(_ v: Any, _ s: [String: Any], _ path: String) -> [String] {
        var errors: [String] = []
        let k = kind(v)
        if let t = s["type"] {
            let names = (t as? [String]) ?? [t as! String]
            if !names.contains(k) && !(k == "integer" && names.contains("number")) {
                return ["\(path): oczekiwano \(names.joined(separator: "|")), jest \(k)"]
            }
        }
        if let options = s["enum"] as? [Any], !options.contains(where: { equal($0, v) }) { errors.append("\(path): wartość spoza listy enum") }
        if let c = s["const"], !equal(c, v) { errors.append("\(path): oczekiwano stałej \(c)") }
        if k == "integer" || k == "number", let n = (v as? NSNumber)?.doubleValue {
            if let m = (s["minimum"] as? NSNumber)?.doubleValue, n < m { errors.append("\(path): mniej niż \(m)") }
            if let m = (s["maximum"] as? NSNumber)?.doubleValue, n > m { errors.append("\(path): więcej niż \(m)") }
        }
        if let object = v as? [String: Any] {
            let properties = s["properties"] as? [String: [String: Any]] ?? [:]
            for name in s["required"] as? [String] ?? [] where object[name] == nil { errors.append("\(path): brak pola „\(name)”") }
            for (name, child) in object.sorted(by: { $0.key < $1.key }) {
                if let sub = properties[name] { errors += validate(child, sub, "\(path).\(name)") }
                else if let sub = s["additionalProperties"] as? [String: Any] { errors += validate(child, sub, "\(path).\(name)") }
                else if s["additionalProperties"] as? Bool == false { errors.append("\(path): niedozwolone pole „\(name)”") }
            }
        }
        if let array = v as? [Any], let sub = s["items"] as? [String: Any] {
            for (i, child) in array.enumerated() { errors += validate(child, sub, "\(path)[\(i)]") }
        }
        return errors
    }
}

/// The single JSON object or array in `text`; nil when there is none or more than one.
public func extractJSON(_ text: String) -> Any? {
    let bytes = Array(text.utf8)
    var found: [Any] = [], i = 0
    while i < bytes.count {
        guard bytes[i] == UInt8(ascii: "{") || bytes[i] == UInt8(ascii: "[") else { i += 1; continue }
        var depth = 0, inString = false, escaped = false, end: Int?
        for j in i..<bytes.count {
            let c = bytes[j]
            if inString {
                if escaped { escaped = false } else if c == UInt8(ascii: "\\") { escaped = true } else if c == UInt8(ascii: "\"") { inString = false }
                continue
            }
            switch c {
            case UInt8(ascii: "\""): inString = true
            case UInt8(ascii: "{"), UInt8(ascii: "["): depth += 1
            case UInt8(ascii: "}"), UInt8(ascii: "]"): depth -= 1
            default: break
            }
            if depth == 0 { end = j; break }
        }
        if let end, let value = try? JSONSerialization.jsonObject(with: Data(bytes[i...end])) { found.append(value); i = end + 1; continue }
        // Broken JSON: a valid piece inside it must not pass for the whole answer. Plain [brackets] in prose are skipped.
        if bytes[i...(end ?? bytes.count - 1)].contains(UInt8(ascii: "\"")) { return nil }
        i = (end ?? i) + 1
    }
    return found.count == 1 ? found[0] : nil
}
