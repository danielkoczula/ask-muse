import XCTest
@testable import AskMuseCore

func assertCode<T>(_ code: ExitCode, _ body: @autoclosure () throws -> T, file: StaticString = #filePath, line: UInt = #line) {
    XCTAssertThrowsError(try body(), file: file, line: line) { XCTAssertEqual(($0 as? MuseError)?.code, code, "\($0)", file: file, line: line) }
}

final class OptionsTests: XCTestCase {
    var dir: URL!
    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }
    override func tearDown() { try? FileManager.default.removeItem(at: dir) }

    func options(_ args: String...) throws -> Options { try Options.parse(["-C", dir.path] + args) }
    func write(_ name: String, _ data: Data) throws { try data.write(to: dir.appendingPathComponent(name)) }

    func testExecIsDefaultCommand() throws {
        for args in [["cześć"], ["exec", "cześć"]] {
            let o = try Options.parse(args)
            XCTAssertEqual(o.command, .exec); XCTAssertEqual(o.prompt, "cześć"); XCTAssertEqual(o.timeout, 600)
        }
    }
    func testParsesAllExecFlags() throws {
        let o = try Options.parse(["-r", "abc", "-f", "a", "--file", "b", "-o", "stream-json", "--json-schema", "s.json",
                                   "--output-last-message", "out", "--timeout", "30", "-C", "/tmp", "pytanie"])
        XCTAssertEqual(o.resume, .id("abc")); XCTAssertEqual(o.files, ["a", "b"]); XCTAssertEqual(o.format, .streamJSON)
        XCTAssertEqual(o.schema, "s.json"); XCTAssertEqual(o.lastMessageFile, "out"); XCTAssertEqual(o.timeout, 30)
        XCTAssertEqual(o.directory, "/tmp")
        XCTAssertEqual(try Options.parse(["-r", "--last", "x"]).resume, .last)
    }
    func testDoubleDashAllowsPromptStartingWithDash() throws {
        XCTAssertEqual(try Options.parse(["--", "-f to flaga?"]).prompt, "-f to flaga?")
    }
    func testOtherCommands() throws {
        XCTAssertEqual(try Options.parse(["show", "id1", "--json"]).command, .show("id1"))
        XCTAssertEqual(try Options.parse(["show", "id1", "--json"]).format, .json)
        for (n, c) in [("chats", Command.chats), ("stop", .stop), ("usage", .usage), ("doctor", .doctor), ("--help", .help), ("--version", .version)] {
            XCTAssertEqual(try Options.parse([n]).command, c)
        }
    }
    func testHelpAfterAnyCommand() throws { for c in ["show", "chats", "exec"] { XCTAssertEqual(try Options.parse([c, "--help"]).command, .help) } }
    func testInvalidUsage() {
        for args in [["--nope", "x"], ["-o", "xml", "x"], ["--timeout", "0", "x"], ["--timeout", "abc", "x"], ["-f"], ["show"],
                     ["a", "b"], ["--apply", "x"], ["--diff", "--json-schema", "s", "x"], ["chats", "x"]] {
            assertCode(.usage, try Options.parse(args))
        }
    }
    func testApplyImpliesDiff() throws { XCTAssertTrue(try Options.parse(["--apply", "-f", "a", "x"]).diff) }

    func testPromptFromStdin() throws {
        XCTAssertEqual(try buildPrompt(try options("-"), stdin: "z rury").variants[0].text, "z rury")
        XCTAssertEqual(try buildPrompt(try options(), stdin: "z rury").variants[0].text, "z rury")
    }
    func testStdinIsAppendedAsBlock() throws {
        XCTAssertEqual(try buildPrompt(try options("oceń"), stdin: "dane").variants[0].text, "oceń\n\n<stdin>\ndane\n</stdin>")
    }
    func testEmptyPromptIsUsageError() throws {
        assertCode(.usage, try buildPrompt(try options(" \n"), stdin: nil))
        assertCode(.usage, try buildPrompt(try options("-"), stdin: ""))
    }
    func testPromptFile() throws {
        try write("p.txt", Data("z pliku".utf8))
        XCTAssertEqual(try buildPrompt(try options("--prompt-file", "p.txt"), stdin: nil).variants[0].text, "z pliku")
        assertCode(.usage, try buildPrompt(try options("--prompt-file", "brak"), stdin: nil))
    }
    func testTextFileIsEmbeddedWithName() throws {
        try write("a.py", Data("x = 1\n".utf8))
        let p = try buildPrompt(try options("-f", "a.py", "oceń"), stdin: nil)
        XCTAssertEqual(p.variants[0].text, "oceń\n\n<file path=\"a.py\">\nx = 1\n</file>"); XCTAssertEqual(p.textFiles, ["a.py"])
    }
    func testMissingAndBinaryFilesAreUsageErrors() throws {
        try write("b.bin", Data([0, 159, 146, 150]))
        assertCode(.usage, try buildPrompt(try options("-f", "brak.py", "x"), stdin: nil))
        assertCode(.usage, try buildPrompt(try options("-f", "b.bin", "x"), stdin: nil))
        assertCode(.usage, try buildPrompt(try options("-f", ".", "x"), stdin: nil))
    }
    func testImagesAndPDFAreAttached() throws {
        try write("a.PNG", Data([0, 1])); try write("b.pdf", Data([0, 1]))
        let p = try buildPrompt(try options("-f", "a.PNG", "-f", "b.pdf", "co to?"), stdin: nil)
        XCTAssertEqual(p.attachments.map(\.lastPathComponent), ["a.PNG", "b.pdf"]); XCTAssertEqual(p.variants[0].text, "co to?")
    }
    func testLongMaterialsBecomeAttachmentAndInstructionStaysTyped() throws {
        try write("a.txt", Data(String(repeating: "a", count: 10_000).utf8))
        let v = try buildPrompt(try options("-f", "a.txt", "oceń"), stdin: nil).variants
        XCTAssertTrue(v[0].text.hasPrefix("oceń\n\n")); XCTAssertTrue(v[0].text.contains(materialsName)); XCTAssertEqual(v[0].files.map(\.name), [materialsName])
        XCTAssertTrue(v[0].files[0].content.contains("<file path=\"a.txt\">"))
    }
    func testLimitIsInclusiveAndLongInstructionBecomesFile() throws {
        let at = String(repeating: "a", count: 10_000)
        XCTAssertEqual(try buildPrompt(try options(at), stdin: nil).variants[0], PromptVariant(text: at, files: []))
        XCTAssertEqual(try buildPrompt(try options(at + "b"), stdin: nil).variants, [PromptVariant(text: fileInstruction, files: [.init(name: promptName, content: at + "b")])])
    }
    func testFallbacksForTextThatCannotBeTyped() throws {
        let v = try buildPrompt(try options("oceń"), stdin: "x").variants
        XCTAssertEqual(v.map { $0.files.map(\.name) }, [[], [materialsName], [promptName, materialsName]])
        XCTAssertFalse(v[1].text.contains("\"")); XCTAssertFalse(v[2].text.contains("\""))
    }
    func testSchemaTravelsAsMaterial() throws {
        let v = try buildPrompt(try options("--json-schema", "{\"type\":\"object\"}", "oceń"), stdin: nil).variants
        XCTAssertFalse(v[1].text.contains("{")); XCTAssertTrue(v[1].files[0].content.contains("<json_schema>"))
    }
    func testDiffModeAddsInstruction() throws {
        try write("a.py", Data("x\n".utf8))
        XCTAssertTrue(try buildPrompt(try options("--diff", "-f", "a.py", "popraw"), stdin: nil).variants[0].text.contains("```diff"))
    }
}
