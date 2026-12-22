import XCTest
@testable import AskMuseCore

final class PatchTests: XCTestCase {
    var repo: URL!
    let good = "--- a/src/calc.py\n+++ b/src/calc.py\n@@ -1,2 +1,2 @@\n def add(a, b):\n-    return a - b\n+    return a + b\n"
    let original = "def add(a, b):\n    return a - b\n"

    override func setUpWithError() throws {
        repo = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: repo.appendingPathComponent("src"), withIntermediateDirectories: true)
        for f in ["src/calc.py", "other.py"] { try original.write(to: repo.appendingPathComponent(f), atomically: true, encoding: .utf8) }
        let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/git"); p.arguments = ["init", "-q", repo.path]; try p.run(); p.waitUntilExit()
    }
    override func tearDown() { try? FileManager.default.removeItem(at: repo) }
    func content(_ f: String = "src/calc.py") -> String? { try? String(contentsOf: repo.appendingPathComponent(f), encoding: .utf8) }

    func testAppliesAllowedDiff() throws {
        try applyPatch(good, repo: repo, allowed: ["src/calc.py"])
        XCTAssertEqual(content(), "def add(a, b):\n    return a + b\n")
    }
    func testAllowedPathsMayBeAbsoluteOrDotted() throws {
        try applyPatch(good, repo: repo, allowed: [repo.path + "/src/../src/calc.py"]); XCTAssertTrue(content()!.contains("+"))
    }
    func testWorksFromSubdirectory() throws {
        let sub = repo.appendingPathComponent("src")
        try applyPatch(good.replacingOccurrences(of: "src/calc.py", with: "calc.py"), repo: sub, allowed: ["calc.py"]); XCTAssertTrue(content()!.contains("+"))
    }
    func testRejectsFileOutsideList() {
        assertCode(.invalidOutput, try applyPatch(good + good.replacingOccurrences(of: "src/calc.py", with: "other.py"), repo: repo, allowed: ["src/calc.py"]))
        XCTAssertEqual(content(), original); XCTAssertEqual(content("other.py"), original)
    }
    func testRejectsTraversalRenameModeDeleteAndBinary() {
        for d in [good.replacingOccurrences(of: "src/calc.py", with: "../calc.py"),
                  "diff --git a/src/calc.py b/evil.py\nsimilarity index 100%\nrename from src/calc.py\nrename to evil.py\n",
                  "diff --git a/src/calc.py b/src/calc.py\nold mode 100644\nnew mode 100755\n",
                  "--- a/src/calc.py\n+++ /dev/null\n@@ -1,2 +0,0 @@\n-def add(a, b):\n-    return a - b\n"] {
            assertCode(.invalidOutput, try applyPatch(d, repo: repo, allowed: ["src/calc.py"])); XCTAssertEqual(content(), original)
        }
    }
    func testRejectsNonMatchingDiff() {
        assertCode(.invalidOutput, try applyPatch(good.replacingOccurrences(of: "a - b", with: "a * b"), repo: repo, allowed: ["src/calc.py"]))
        XCTAssertEqual(content(), original)
    }
    func testRequiresGitRepository() {
        assertCode(.usage, try applyPatch(good, repo: URL(fileURLWithPath: "/"), allowed: ["src/calc.py"]))
    }
    func testExtractDiff() {
        XCTAssertEqual(extractDiff("Oto:\n```diff\n\(good)```\nGotowe"), good)
        XCTAssertEqual(extractDiff("diff\n\(good)"), good); XCTAssertEqual(extractDiff(String(good.dropLast())), good)
        XCTAssertNil(extractDiff("nie ma zmian"))
    }
}
