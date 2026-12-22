import XCTest
@testable import AskMuseCore

/// Bugs found by the independent review of 22 Dec 2026.
final class RegressionTests: XCTestCase {
    let app = FakeApp()
    lazy var talk = Conversation(app: app)
    func failure(_ body: () throws -> Void) -> MuseError? { do { try body(); return nil } catch { return error as? MuseError } }
    func addChat(_ title: String) { app.chats.append(.init(id: "z", title: title, log: [], busyUntil: nil, reply: nil)) }

    // Sidebar titles are not controls.
    func testChatTitleIsNotAnApprovalButton() throws { addChat("Zatwierdź fakturę"); XCTAssertEqual(try talk.ask("q", deadline: 60).text, "odpowiedź") }
    func testChatTitleIsNotAStopButton() throws { addChat("Stop"); XCTAssertEqual(try talk.ask("q", deadline: 60).text, "odpowiedź") }

    // A pending approval blocks at once and nothing is sent.
    func testPendingApprovalWhileRunningIsReportedAtOnce() {
        app.approval = true; app.replyDelay = 5000
        let id = failure { _ = try talk.ask("q", deadline: 60) }?.chatID
        let e = failure { _ = try talk.ask("dalej", resume: id, deadline: 200) }
        XCTAssertNotNil(id); XCTAssertEqual(e?.code, .approval); XCTAssertEqual(e?.chatID, id); XCTAssertEqual(app.sent.count, 1)
    }
    func testNothingIsSentIntoChatWaitingForApproval() throws {
        let id = try talk.ask("a", deadline: 60).chatID
        app.approvalIdle = true
        XCTAssertEqual(failure { _ = try talk.ask("b", resume: id, deadline: 200) }?.code, .approval); XCTAssertEqual(app.sent.count, 1)
    }

    func testReadReopensCoveredChat() throws {
        app.coveredWindow = true; app.partial = "odp"
        app.chats[0].log = [user("a")]; app.chats[0].busyUntil = 2; app.chats[0].reply = "odpowiedź"
        XCTAssertEqual(try talk.read("user", deadline: 60).last?.text, "odpowiedź")
    }

    // Attachments are checked right before sending.
    func testForeignAttachmentAddedLateIsNeitherSentNorRemoved() {
        app.sendDisabled = true
        app.events = [(1.4, { self.app.chips["/thread/new", default: []].append("tajne.pdf"); self.app.sendDisabled = false })]
        XCTAssertEqual(failure { _ = try talk.ask("q", deadline: 60) }?.code, .unrecognized)
        XCTAssertTrue(app.sent.isEmpty); XCTAssertEqual(app.chips["/thread/new"], ["tajne.pdf"]); XCTAssertEqual(app.drafts["/thread/new"], "")
    }
    func testLostAttachmentStopsSending() {
        app.sendDisabled = true
        app.events = [(1.4, { self.app.chips = [:]; self.app.sendDisabled = false })]
        XCTAssertNotNil(failure { _ = try talk.ask("q", attachments: [URL(fileURLWithPath: "/tmp/a.png")], deadline: 60) }); XCTAssertTrue(app.sent.isEmpty)
    }

    // Autocorrected text is ours; anything else in the field is not.
    func testInterruptDuringAutocorrectClearsDraft() {
        app.smartQuotes = true; app.cancelAt = 0.5
        XCTAssertEqual(failure { _ = try talk.ask("print(\"x\")", deadline: 60) }?.code, .interrupted); XCTAssertEqual(app.drafts["/thread/new"] ?? "", "")
    }
    func testTextTypedByUserIsNotErased() {
        app.events = [(0.5, { self.app.drafts["/thread/new"] = "pisze użytkownik" })]
        XCTAssertEqual(failure { _ = try talk.ask(promptVariants("q", materials: "x"), write: { URL(fileURLWithPath: "/tmp/" + $0.name) }, deadline: 60) }?.code, .unrecognized)
        XCTAssertEqual(app.drafts["/thread/new"], "pisze użytkownik"); XCTAssertTrue(app.sent.isEmpty)
    }

    func testInterruptBeforeAddressIsKnownStopsAndReportsChat() {
        app.routeDelay = 3; app.cancelAt = 2; app.replyDelay = 50
        var started: [String] = []
        let e = failure { _ = try Conversation(app: app, onStart: { started.append($0) }).ask("q", deadline: 60) }
        XCTAssertEqual(e?.code, .interrupted); XCTAssertEqual(e?.chatID, "new1"); XCTAssertEqual(app.stops, 1); XCTAssertEqual(started, ["new1"])
    }
    func testChatLostAfterSendingIsNotReportedAsBadUsage() {
        app.events = [(2, { self.app.rowsHidden = true; self.app.path = "/thread/user" })]; app.replyDelay = 20
        let e = failure { _ = try talk.ask("q", deadline: 60) }
        XCTAssertEqual(e?.code, .unrecognized); XCTAssertEqual(e?.chatID, "new1")
    }

    func testListKeepsLeadingDigitsOfItems() {
        let l = FakeElement("AXList", "AXContentList", classes: ["list-inside"], [
            FakeElement("AXGroup", text: "1. 1000 zł", [FakeElement("AXListMarker", value: "1"), T("1000 zł")]),
            FakeElement("AXGroup", text: "2. 25 osób", [FakeElement("AXListMarker", value: "2"), T("25 osób")]),
            FakeElement("AXGroup", text: "3.5 kg", [FakeElement("AXListMarker", value: "3"), T("3.5 kg")])])
        XCTAssertEqual(markdown(G(l)), "1. 1000 zł\n2. 25 osób\n3. 3.5 kg")
    }

    func testAllDiffBlocksAreKept() {
        let d = { (f: String) in "--- a/\(f)\n+++ b/\(f)\n@@ -1 +1 @@\n-a\n+b\n" }
        XCTAssertEqual(extractDiff("Plik 1:\n```diff\n\(d("one"))```\n\n--- uwaga\n```diff\n\(d("two"))```\nKoniec"), d("one") + d("two"))
    }

    func testBrokenOuterJSONIsNotReplacedByItsFragment() {
        XCTAssertNil(extractJSON("{\"summary\": „zle\", \"meta\": {\"a\": 1}}")); XCTAssertNil(extractJSON("{\"findings\": [{\"a\": 1}], \"x\": "))
        XCTAssertNil(extractJSON("{\"a\": zle, \"meta\": {\"a\": 1}}"))
        XCTAssertEqual(extractJSON("[ask-muse test] wynik: {\"a\":1}") as? [String: Int], ["a": 1])
    }

    func testDiffPromptUsesPathsRelativeToRepository() throws {
        let repo = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: repo.appendingPathComponent("src"), withIntermediateDirectories: true); defer { try? FileManager.default.removeItem(at: repo) }
        let f = repo.appendingPathComponent("src/x.py"); try "a\n".write(to: f, atomically: true, encoding: .utf8)
        for name in [f.path, "../" + repo.lastPathComponent + "/src/x.py", "src/x.py"] {
            let p = try buildPrompt(try Options.parse(["--apply", "-C", repo.path, "-f", name, "q"]), stdin: nil)
            XCTAssertTrue(p.variants[0].text.contains("<file path=\"src/x.py\">"), name); XCTAssertEqual(p.textFiles, ["src/x.py"])
        }
        let outside = failure { _ = try buildPrompt(try Options.parse(["--apply", "-C", repo.path + "/src", "-f", "../../\(repo.lastPathComponent)/y.py", "q"]), stdin: nil) }
        XCTAssertEqual(outside?.code, .usage)
        try "b\n".write(to: repo.appendingPathComponent("y.py"), atomically: true, encoding: .utf8)
        XCTAssertEqual(failure { _ = try buildPrompt(try Options.parse(["--apply", "-C", repo.path + "/src", "-f", "../y.py", "q"]), stdin: nil) }?.code, .usage)
    }

    func testChatIDsNeedExactAndUniqueTitle() {
        let known = [ChatStore.Chat(id: "A", title: "Test", updated: Date()), .init(id: "B", title: "Dubel", updated: Date()), .init(id: "C", title: nil, updated: Date())]
        XCTAssertEqual(chatIDs(for: ["Test wyników krwi", "Test Nieprzeczytane aktualizacje", "Dubel", "Dubel"], known: known), [nil, "A", nil, nil])
        XCTAssertEqual(chatIDs(for: ["X"], known: [.init(id: "A", title: "X", updated: Date()), .init(id: "B", title: "X", updated: Date())]), [nil])
    }

    func testReadingStdinCanBeInterrupted() throws {
        var fds: [Int32] = [0, 0]; pipe(&fds)
        let (r, w) = (fds[0], fds[1])
        _ = write(w, "abc", 3)
        DispatchQueue.global().asyncAfter(deadline: .now() + 2) { close(w) } // so a blocking read cannot hang the suite
        let end = Date().addingTimeInterval(0.5)
        XCTAssertEqual(failure { _ = try readAll(r) { if Date() > end { throw MuseError(.timeout, "") } } }?.code, .timeout)
        XCTAssertEqual(try readAll(r) {}, Data()); close(r)
    }
    func testReadingStdinReturnsEverything() throws {
        let p = Pipe(), big = Data(repeating: 65, count: 300_000)
        DispatchQueue.global().async { p.fileHandleForWriting.write(big); try? p.fileHandleForWriting.close() }
        XCTAssertEqual(try readAll(p.fileHandleForReading.fileDescriptor) {}, big)
        let null = open("/dev/null", O_RDONLY); XCTAssertEqual(try readAll(null) {}, Data()); close(null)
    }

    func testUsageWithDecimals() { XCTAssertEqual(parseUsage(["Użycie", "Plan", "Reset", "Wykorzystano 12,5%"])?.usedPercent, 12) }
}
