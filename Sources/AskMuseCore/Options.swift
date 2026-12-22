import Foundation

public enum Command: Equatable { case exec, chats, show(String), stop, usage, doctor, help, version }
public enum Resume: Equatable { case id(String), last }
public enum OutputFormat: String { case text, json, streamJSON = "stream-json" }

/// net: over the network, no window. app: drives the Muse window.
public enum Engine: String { case net, app }

public struct Options {
    public var engine: Engine = .net
    public var wake = false
    public var command: Command = .exec
    public var prompt: String?
    public var resume: Resume?
    public var files: [String] = []
    public var promptFile: String?
    public var format: OutputFormat = .text
    public var schema: String?
    public var lastMessageFile: String?
    public var timeout: Double = 600
    public var diff = false
    public var apply = false
    public var directory: String?
    public init() {}

    public static func parse(_ args: [String]) throws -> Options {
        var o = Options(), rest = args[...]
        func fail(_ m: String) -> MuseError { MuseError(.usage, m) }
        func value(_ flag: String) throws -> String {
            guard let v = rest.popFirst() else { throw fail("\(flag) wymaga wartości") }
            return v
        }
        var positional: [String] = []
        switch rest.first {
        case "exec": rest.removeFirst()
        case "chats": rest.removeFirst(); o.command = .chats
        case "stop": rest.removeFirst(); o.command = .stop
        case "usage": rest.removeFirst(); o.command = .usage
        case "doctor": rest.removeFirst(); o.command = .doctor
        case "show":
            rest.removeFirst()
            if rest.first == "-h" || rest.first == "--help" { o.command = .help; return o }
            o.command = .show(try value("show"))
        default: break
        }
        while let a = rest.popFirst() {
            switch a {
            case "-h", "--help": o.command = .help; return o
            case "--version": o.command = .version; return o
            case "--json": o.format = .json
            case "--engine":
                let v = try value(a)
                guard let e = Engine(rawValue: v) else { throw fail("nieznany silnik: \(v) (net albo app)") }
                o.engine = e
            case "--wake": o.wake = true
            case "--": positional += rest; rest = []
            case _ where o.command != .exec: throw fail("nieznany argument: \(a)")
            case "-r", "--resume":
                let v = try value(a)
                if v.hasPrefix("-") && v != "--last" { throw fail("\(a) wymaga ID czatu, fragmentu tytułu lub --last") }
                o.resume = v == "--last" ? .last : .id(v)
            case "-f", "--file": o.files.append(try value(a))
            case "--prompt-file": o.promptFile = try value(a)
            case "-o", "--output-format":
                let v = try value(a)
                guard let f = OutputFormat(rawValue: v) else { throw fail("nieznany format: \(v)") }
                o.format = f
            case "--json-schema": o.schema = try value(a)
            case "--output-last-message": o.lastMessageFile = try value(a)
            case "--timeout":
                guard let t = Double(try value(a)), t.isFinite, t > 0 else { throw fail("--timeout wymaga liczby sekund większej od 0") }
                o.timeout = t
            case "--diff": o.diff = true
            case "--apply": o.apply = true; o.diff = true
            case "-C", "--cd": o.directory = try value(a)
            case _ where a.hasPrefix("-") && a != "-": throw fail("nieznana opcja: \(a)")
            default: positional.append(a)
            }
        }
        if o.wake {
            guard o.engine == .net else { throw fail("--wake działa tylko z --engine net") }
            switch o.command {
            case .exec, .show, .doctor: break
            default: throw fail("to polecenie nie potrzebuje --wake")
            }
        }
        if o.command != .exec, !positional.isEmpty { throw fail("nadmiarowe argumenty") }
        if positional.count > 1 { throw fail("podaj jeden prompt (użyj cudzysłowu)") }
        o.prompt = positional.first
        if o.prompt != nil, o.promptFile != nil { throw fail("podaj prompt albo --prompt-file") }
        if o.apply, o.files.isEmpty { throw fail("--apply wymaga co najmniej jednego -f") }
        if o.diff, o.schema != nil { throw fail("--diff i --json-schema wykluczają się") }
        return o
    }
}
