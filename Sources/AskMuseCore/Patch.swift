import Foundation

private func git(_ args: [String], in dir: URL, input: String? = nil) throws -> (status: Int32, out: String, err: String) {
    let p = Process(), out = Pipe(), err = Pipe(), stdin = Pipe()
    p.executableURL = URL(fileURLWithPath: "/usr/bin/git")
    p.arguments = args; p.currentDirectoryURL = dir
    p.standardOutput = out; p.standardError = err; p.standardInput = stdin
    try p.run()
    DispatchQueue.global().async {
        if let input { try? stdin.fileHandleForWriting.write(contentsOf: Data(input.utf8)) }
        try? stdin.fileHandleForWriting.close()
    }
    let o = out.fileHandleForReading.readDataToEndOfFile(), e = err.fileHandleForReading.readDataToEndOfFile()
    p.waitUntilExit()
    return (p.terminationStatus, String(decoding: o, as: UTF8.self), String(decoding: e, as: UTF8.self))
}

/// Every unified diff in the reply, joined, without fences or surrounding prose. Muse may use one block per file.
public func extractDiff(_ text: String) -> String? {
    let all = text.split(separator: "\n", omittingEmptySubsequences: false)
    var blocks: [[Substring]] = [], inside = false
    for (i, line) in all.enumerated() {
        if inside {
            if line.hasPrefix("```") { inside = false; continue }
        } else if line.hasPrefix("diff --git ") || (line.hasPrefix("--- ") && i + 1 < all.count && all[i + 1].hasPrefix("+++ ")) {
            inside = true; blocks.append([])
        }
        if inside { blocks[blocks.count - 1].append(line) }
    }
    for i in blocks.indices { while blocks[i].last?.isEmpty == true { blocks[i].removeLast() } }
    return blocks.isEmpty ? nil : blocks.map { $0.joined(separator: "\n") + "\n" }.joined()
}

public func requireRepository(_ dir: URL) throws {
    guard (try? git(["rev-parse", "--show-toplevel"], in: dir))?.status == 0 else { throw MuseError(.usage, "--apply wymaga repozytorium git: \(dir.path)") }
}

/// Applies `diff` only if every change is a plain edit of a file in `allowed`. `repo` may be a subdirectory.
public func applyPatch(_ diff: String, repo: URL, allowed: [String]) throws {
    let top = try git(["rev-parse", "--show-toplevel", "--show-prefix"], in: repo)
    guard top.status == 0 else { throw MuseError(.usage, "--apply wymaga repozytorium git: \(repo.path)") }
    let parts = top.out.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
    let root = URL(fileURLWithPath: parts[0], isDirectory: true), prefix = parts.count > 1 ? parts[1] : ""
    let base = ["apply", "--recount"] + (prefix.isEmpty ? [] : ["--directory=\(prefix)"])

    func run(_ extra: [String]) throws -> String {
        let r = try git(base + extra + ["-"], in: root, input: diff)
        guard r.status == 0 else { throw MuseError(.invalidOutput, "git apply odrzucił diff: \(r.err.trimmingCharacters(in: .whitespacesAndNewlines))") }
        return r.out
    }
    let summary = try run(["--summary"])
    guard summary.isEmpty else { throw MuseError(.invalidOutput, "diff tworzy, usuwa lub przenosi pliki albo zmienia uprawnienia") }
    let canonical = { (u: URL) in u.standardizedFileURL.resolvingSymlinksInPath().path }
    let permitted = Set(allowed.map { canonical(resolve($0, in: repo.path)) })
    let touched = try run(["--numstat", "-z"]).split(separator: "\0").compactMap { $0.split(separator: "\t", maxSplits: 2).last.map(String.init) }
    guard !touched.isEmpty else { throw MuseError(.invalidOutput, "pusty diff") }
    for path in touched where !permitted.contains(canonical(root.appendingPathComponent(path))) {
        throw MuseError(.invalidOutput, "diff zmienia plik spoza listy -f: \(path)")
    }
    _ = try run(["--check"])
    _ = try run([])
}
