import XCTest
@testable import AskMuseCore

extension Conversation {
    func ask(_ p: String, attachments: [URL] = [], resume: String? = nil, deadline: Double) throws -> Turn {
        try ask([PromptVariant(text: p)], attachments: attachments, write: { URL(fileURLWithPath: "/tmp/" + $0.name) }, resume: resume, deadline: deadline)
    }
}

final class ConversationTests: XCTestCase {
    let app = FakeApp()
    var titles: [String: String] = [:]
    lazy var talk = Conversation(app: app, titles: { self.titles[$0] })

    func failure(_ code: ExitCode, line: UInt = #line, _ body: () throws -> Void) -> MuseError? {
        do { try body(); XCTFail("brak błędu", line: line) } catch let e as MuseError { XCTAssertEqual(e.code, code, e.message, line: line); return e } catch { XCTFail("\(error)", line: line) }
        return nil
    }

    func testNewChatReturnsReplyAndRestoresView() throws {
        XCTAssertEqual(try talk.ask("pytanie", deadline: 60), Turn(chatID: "new1", title: "Tytuł new1", text: "odpowiedź"))
        XCTAssertEqual(app.sent.map(\.path), ["/thread/new"]); XCTAssertEqual(app.path, "/thread/user")
    }
    func testRestoresMainChatAndItsDraft() throws {
        app.path = "/"; app.drafts["/"] = "szkic użytkownika"
        _ = try talk.ask("pytanie", deadline: 60)
        XCTAssertEqual(app.path, "/"); XCTAssertEqual(app.drafts["/"], "szkic użytkownika")
    }
    func testOpensWindowWhenClosed() throws { app.open = false; XCTAssertEqual(try talk.ask("q", deadline: 60).text, "odpowiedź") }
    func testResumeUsesSameChat() throws {
        let id = try talk.ask("a", deadline: 60).chatID; app.reply = "druga"
        XCTAssertEqual(try talk.ask("b", resume: id, deadline: 120).text, "druga"); XCTAssertEqual(app.chats.count, 2)
    }
    func testResumeWithIdenticalPromptWaitsForNewReply() throws {
        let id = try talk.ask("a", deadline: 60).chatID; app.reply = "druga"
        XCTAssertEqual(try talk.ask("a", resume: id, deadline: 120).text, "druga")
    }
    func testDuplicateTitlesAreResolvedByID() throws {
        for id in ["x1", "x2"] { app.chats.append(.init(id: id, title: "Ten sam", log: [], busyUntil: nil, reply: nil)) }
        titles["x2"] = "Ten sam"
        XCTAssertEqual(try talk.ask("q", resume: "x2", deadline: 60).chatID, "x2"); XCTAssertEqual(app.sent.map(\.path), ["/thread/x2"])
    }
    func testUnknownChatIsUsageError() { _ = failure(.usage) { _ = try talk.ask("q", resume: "brak", deadline: 60) }; XCTAssertTrue(app.sent.isEmpty) }
    func testForeignDraftInNewChatIsNotOverwritten() {
        app.drafts["/thread/new"] = "cudzy szkic"
        _ = failure(.unrecognized) { _ = try talk.ask("q", deadline: 60) }
        XCTAssertEqual(app.drafts["/thread/new"], "cudzy szkic"); XCTAssertTrue(app.sent.isEmpty)
    }
    func testWaitsForReplyUserIsGetting() throws {
        app.chats[0].busyUntil = 20; app.chats[0].reply = "dla użytkownika"
        _ = try talk.ask("q", deadline: 60); XCTAssertGreaterThan(app.clock, 20); XCTAssertEqual(app.stops, 0)
    }
    func testNeverStopsUsersReplyOnTimeout() {
        app.chats[0].busyUntil = 500
        _ = failure(.timeout) { _ = try talk.ask("q", deadline: 10) }; XCTAssertEqual(app.stops, 0); XCTAssertTrue(app.sent.isEmpty)
    }
    func testSwitchBetweenTypingAndSendingNeverSendsElsewhere() throws {
        var switched = false
        app.onSet = { if !switched { switched = true; self.app.path = "/thread/user" } }
        XCTAssertEqual(try talk.ask("q", deadline: 60).text, "odpowiedź")
        XCTAssertEqual(app.sent.map(\.path), ["/thread/new"]); XCTAssertEqual(app.drafts["/thread/user"] ?? "", "")
    }
    func testSecondSwitchBeforeSendingGivesUp() {
        app.onSet = { self.app.path = "/thread/user" }
        _ = failure(.unrecognized) { _ = try talk.ask("q", deadline: 60) }; XCTAssertTrue(app.sent.isEmpty)
    }
    func testOneSwitchWhileWaitingIsRecovered() throws {
        app.replyDelay = 10; app.events = [(4, { self.app.path = "/thread/user" })]
        XCTAssertEqual(try talk.ask("q", deadline: 60).text, "odpowiedź")
    }
    func testSecondSwitchWhileWaitingGivesUpWithChatID() {
        app.replyDelay = 30; app.events = [(4, { self.app.path = "/thread/user" }), (12, { self.app.path = "/thread/user" })]
        XCTAssertEqual(failure(.unrecognized) { _ = try talk.ask("q", deadline: 60) }?.chatID, "new1"); XCTAssertEqual(app.stops, 0)
    }
    func testTimeoutStopsOwnReplyAndReportsChat() {
        app.replyDelay = 500
        XCTAssertEqual(failure(.timeout) { _ = try talk.ask("q", deadline: 10) }?.chatID, "new1"); XCTAssertEqual(app.stops, 1)
    }
    func testInterruptStopsOwnReply() {
        app.replyDelay = 500; app.cancelAt = 6
        XCTAssertEqual(failure(.interrupted) { _ = try talk.ask("q", deadline: 60) }?.chatID, "new1"); XCTAssertEqual(app.stops, 1)
    }
    func testApprovalIsReportedNotPressed() {
        app.approval = true; app.replyDelay = 500
        XCTAssertEqual(failure(.approval) { _ = try talk.ask("q", deadline: 60) }?.chatID, "new1")
        XCTAssertFalse(app.pressedApproval); XCTAssertEqual(app.stops, 0); XCTAssertEqual(app.path, "/thread/new1")
    }
    func testLimit() { app.limit = true; _ = failure(.limit) { _ = try talk.ask("q", deadline: 60) } }
    func testStopButtonFlickerIsNotCompletion() throws { app.flickerAfterSend = true; XCTAssertEqual(try talk.ask("q", deadline: 60).text, "odpowiedź") }
    func testAttachmentsGoToTheNewChat() throws {
        _ = try talk.ask("q", attachments: [URL(fileURLWithPath: "/tmp/a.png")], deadline: 60); XCTAssertEqual(app.attached, ["a.png"])
    }
    func testReplyHiddenByCoveredWindowIsReadAfterReopening() throws {
        app.coveredWindow = true; app.partial = ""
        XCTAssertEqual(try talk.ask("q", deadline: 60).text, "odpowiedź")
    }
    func testPartlyRevealedReplyIsNeverReturned() throws {
        app.coveredWindow = true; app.partial = "odp"
        XCTAssertEqual(try talk.ask("q", deadline: 60).text, "odpowiedź")
    }
    func testPromptChangedByAutocorrectGoesAsFile() throws {
        app.smartQuotes = true
        var written: [TextFile] = []
        let turn = try talk.ask(promptVariants("oceń", materials: "print(\"x\")"), write: { written.append($0); return URL(fileURLWithPath: "/tmp/" + $0.name) }, deadline: 60)
        XCTAssertEqual(turn.text, "odpowiedź"); XCTAssertEqual(written, [TextFile(name: materialsName, content: "print(\"x\")")]); XCTAssertEqual(app.attached, [materialsName])
        XCTAssertEqual(app.sent.map(\.text), ["oceń\n\n" + materialsNote])
    }
    func testPromptChangedByAutocorrectIsNeverSentWithoutFile() {
        app.smartQuotes = true
        _ = failure(.unrecognized) { _ = try talk.ask("print(\"x\")", deadline: 60) }
        XCTAssertTrue(app.sent.isEmpty); XCTAssertEqual(app.drafts["/thread/new"] ?? "", "")
    }
    func testForeignAttachmentIsNeverSentOrRemoved() {
        app.chips["/thread/new"] = ["tajne.pdf"]
        _ = failure(.unrecognized) { _ = try talk.ask("q", deadline: 60) }
        XCTAssertTrue(app.sent.isEmpty); XCTAssertEqual(app.chips["/thread/new"], ["tajne.pdf"])
    }
    func testOwnAttachmentsAreRemovedAfterFailure() {
        app.cancelAt = 5; app.sendDisabled = true
        _ = failure(.interrupted) { _ = try talk.ask("q", attachments: [URL(fileURLWithPath: "/tmp/a.png"), URL(fileURLWithPath: "/tmp/b.png")], deadline: 60) }
        XCTAssertTrue(app.sent.isEmpty); XCTAssertEqual(app.attached.count, 2); XCTAssertEqual(app.chips["/thread/new"] ?? [], []); XCTAssertEqual(app.drafts["/thread/new"] ?? "", "")
    }
    func testUnconfirmedAttachmentStopsBeforeSending() {
        app.attachFails = true
        _ = failure(.unrecognized) { _ = try talk.ask("q", attachments: [URL(fileURLWithPath: "/tmp/a.png")], deadline: 60) }; XCTAssertTrue(app.sent.isEmpty)
    }
    func testIgnoredSendIsReportedAsNotSentAndCleanedUp() {
        app.sendIgnored = true
        let e = failure(.unrecognized) { _ = try talk.ask("q", deadline: 60) }
        XCTAssertTrue(e?.message.contains("nic nie wysłano") == true); XCTAssertNil(e?.chatID); XCTAssertEqual(app.drafts["/thread/new"] ?? "", "")
    }
    func testReadReturnsMessagesAndRestoresView() throws {
        let id = try talk.ask("a", deadline: 60).chatID
        XCTAssertEqual(try talk.read(id, deadline: 90).map(\.text), ["a", "odpowiedź"]); XCTAssertEqual(app.path, "/thread/user")
    }
}

final class StateTests: XCTestCase {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    override func tearDown() { try? FileManager.default.removeItem(at: dir) }

    func testStoreKeepsNewestFirstAndUpdatesTitle() throws {
        let s = ChatStore(directory: dir)
        try s.record(id: "a", title: "A", at: Date(timeIntervalSince1970: 1)); try s.record(id: "b", title: nil, at: Date(timeIntervalSince1970: 2))
        try s.record(id: "a", title: "A2", at: Date(timeIntervalSince1970: 3)); try s.record(id: "a", title: nil, at: Date(timeIntervalSince1970: 4))
        XCTAssertEqual(ChatStore(directory: dir).chats.map(\.id), ["a", "b"]); XCTAssertEqual(ChatStore(directory: dir).chats[0].title, "A2")
        XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: dir.path)[.posixPermissions] as? Int, 0o700)
    }
    func testLockIsExclusiveAndReleasable() throws {
        let a = try XCTUnwrap(try RunLock.tryAcquire(directory: dir))
        XCTAssertNil(try RunLock.tryAcquire(directory: dir)); XCTAssertEqual(RunLock.owner(directory: dir), getpid())
        a.release(); XCTAssertNil(RunLock.owner(directory: dir)); XCTAssertNotNil(try RunLock.tryAcquire(directory: dir))
    }
    func testKilledProcessReleasesLock() throws {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let p = Process(), out = Pipe(); p.executableURL = URL(fileURLWithPath: "/usr/bin/perl"); p.standardOutput = out
        p.arguments = ["-e", "use Fcntl ':flock'; open(F,'>>',$ARGV[0]); flock(F,LOCK_EX); $|=1; print 'x'; sleep 30", dir.appendingPathComponent("lock").path]
        try p.run(); _ = out.fileHandleForReading.readData(ofLength: 1)
        XCTAssertNil(try RunLock.tryAcquire(directory: dir)); kill(p.processIdentifier, SIGKILL); p.waitUntilExit()
        XCTAssertNotNil(try RunLock.tryAcquire(directory: dir))
    }
}
