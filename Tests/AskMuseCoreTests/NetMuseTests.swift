import XCTest
@testable import AskMuseCore

/// The real process plumbing against a scripted helper; no network.
final class NetMuseTests: XCTestCase {
    var dir: URL!
    var stopNow = false
    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }
    override func tearDown() { try? FileManager.default.removeItem(at: dir) }

    func muse(_ script: String) throws -> NetMuse {
        let f = dir.appendingPathComponent("helper")
        try "#!/bin/sh\n\(script)\n".write(to: f, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: f.path)
        return NetMuse(helper: f, interrupted: { self.stopNow })
    }
    func ask(_ m: NetMuse, _ text: String = "q", seconds: Double = 5, onSent: () -> Void = {}, onStatus: (String) -> Void = { _ in }) throws -> String {
        try m.ask(text, files: [], chatID: "c1", resume: false, deadline: m.now() + seconds, onSent: onSent, onStatus: onStatus)
    }

    func testReplyAndProgress() throws {
        let m = try muse(#"cat >/dev/null; echo '{"type":"sent"}'; echo '{"type":"status","text":"szukam"}'; printf '%s\n' '{"type":"reply","text":"zażółć\nx"}'"#)
        var log: [String] = []
        XCTAssertEqual(try ask(m, onSent: { log.append("sent") }, onStatus: { log.append($0) }), "zażółć\nx")
        XCTAssertEqual(log, ["sent", "szukam"])
    }
    func testOptionsAndCardsArePassedOn() throws {
        let m = try muse(#"cat >/dev/null; echo '{"type":"reply","text":"x","options":["A","B"],"cards":[{"kind":"file","title":"n","text":"[plik: n]"}]}'"#)
        var options: [String] = []
        var cards: [[String: String]] = []
        _ = try m.ask("q", files: [], chatID: "c1", resume: false, deadline: m.now() + 5, onExtras: { options = $0; cards = $1 })
        XCTAssertEqual(options, ["A", "B"])
        let turn = Turn(chatID: "c1", title: nil, text: "x", options: options, cards: cards)
        XCTAssertEqual(turn.textWithCards, "x\n\n[plik: n]"); XCTAssertEqual(turn.text, "x")
        XCTAssertEqual(replyObject(Reply(turn: turn, structured: nil, duration: 0, appVersion: nil, engine: .net))["cards"] as? [[String: String]], cards)
        XCTAssertEqual(replyObject(Reply(turn: turn, structured: nil, duration: 0, appVersion: nil, engine: .net))["options"] as? [String], ["A", "B"])
    }
    func waking(_ script: String, _ log: @escaping (String) -> Void) throws -> NetMuse {
        NetMuse(helper: try { _ = try muse(script); return dir.appendingPathComponent("helper") }(), wake: { log("open"); return { log("close") } })
    }
    func testWakeOpensTheAppAndClosesItBeforeTheReply() throws {
        var log: [String] = []
        let m = try waking("cat > '\(dir.path)/in'; echo '{\"type\":\"asleep\"}'; echo '{\"type\":\"awake\"}'; echo '{\"type\":\"sent\"}'; echo '{\"type\":\"reply\",\"text\":\"ok\"}'") { log.append($0) }
        XCTAssertEqual(try ask(m, onSent: { log.append("sent") }), "ok")
        XCTAssertEqual(log, ["open", "close", "sent"])
        let sent = try JSONSerialization.jsonObject(with: Data(contentsOf: dir.appendingPathComponent("in"))) as? [String: Any]
        XCTAssertEqual(sent?["wake"] as? Bool, true)
    }
    func testWakeThatFailsStillClosesTheApp() throws {
        var log: [String] = []
        let m = try waking(#"cat >/dev/null; echo '{"type":"asleep"}'; echo '{"type":"error","code":"unavailable","message":"m"}'"#) { log.append($0) }
        assertCode(.unavailable, try ask(m))
        XCTAssertEqual(log, ["open", "close"])
    }
    func testWithoutWakeTheHelperIsToldNotToWait() throws {
        XCTAssertEqual(try ask(try muse("cat > '\(dir.path)/in'; echo '{\"type\":\"reply\",\"text\":\"ok\"}'")), "ok")
        let sent = try JSONSerialization.jsonObject(with: Data(contentsOf: dir.appendingPathComponent("in"))) as? [String: Any]
        XCTAssertEqual(sent?["wake"] as? Bool, false)
    }
    func testWakeOption() throws {
        XCTAssertFalse(try Options.parse(["q"]).wake)
        for args in [["--wake", "q"], ["doctor", "--wake"], ["show", "abc", "--wake"]] { XCTAssertTrue(try Options.parse(args).wake) }
        for args in [["--wake", "--engine", "app", "q"], ["chats", "--wake"], ["stop", "--wake"], ["usage", "--wake"]] { assertCode(.usage, try Options.parse(args)) }
    }
    func testLargePromptReachesTheHelperWhole() throws {
        let m = try muse("cat > '\(dir.path)/in'; echo '{\"type\":\"reply\",\"text\":\"ok\"}'")
        let text = String(repeating: "ż\"\n", count: 300_000)
        XCTAssertEqual(try ask(m, text), "ok")
        let sent = try JSONSerialization.jsonObject(with: Data(contentsOf: dir.appendingPathComponent("in"))) as? [String: Any]
        XCTAssertEqual(sent?["text"] as? String, text); XCTAssertEqual(sent?["chat_id"] as? String, "c1"); XCTAssertEqual(sent?["resume"] as? Bool, false)
    }
    func testErrorsKeepTheirCodeAndNameTheChatOnlyWhenSent() throws {
        for (name, code) in [("usage", ExitCode.usage), ("unavailable", .unavailable), ("approval", .approval), ("limit", .limit), ("timeout", .timeout), ("failure", .failure), ("nowy", .failure)] {
            let m = try muse("cat >/dev/null; echo '{\"type\":\"error\",\"code\":\"\(name)\",\"message\":\"m\",\"sent\":\(name == "approval")}'; exit 1")
            XCTAssertThrowsError(try ask(m)) { XCTAssertEqual($0 as? MuseError, MuseError(code, "m", chatID: name == "approval" ? "c1" : nil)) }
        }
    }
    func testDeadHelperIsAFailureNotAnEmptyReply() throws {
        assertCode(.failure, try ask(try muse("cat >/dev/null; echo '{\"type\":\"sent\"}'; exit 9")))
    }
    func testHelperThatNeverReadsDoesNotKillUs() throws {
        assertCode(.failure, try ask(try muse("exit 0"), String(repeating: "x", count: 2_000_000)))
    }
    func testTimeoutStopsTheHelper() throws {
        let m = try muse("echo $$ > '\(dir.path)/pid'; echo '{\"type\":\"sent\"}'; exec sleep 30")
        XCTAssertThrowsError(try ask(m, seconds: 1)) { XCTAssertEqual(($0 as? MuseError)?.code, .timeout); XCTAssertEqual(($0 as? MuseError)?.chatID, "c1") }
        let pid = try XCTUnwrap(pid_t(try String(contentsOf: dir.appendingPathComponent("pid"), encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)))
        XCTAssertEqual(kill(pid, 0), -1)
    }
    func testInterrupt() throws {
        stopNow = true
        assertCode(.interrupted, try ask(try muse("exec sleep 30")))
    }
    func testMissingHelper() {
        assertCode(.unavailable, try ask(NetMuse(helper: dir.appendingPathComponent("nie-ma"))))
    }
    func testShow() throws {
        let m = try muse(#"cat >/dev/null; echo '{"type":"messages","messages":[{"role":"user","text":"a"},{"role":"assistant","text":"b"}]}'"#)
        XCTAssertEqual(try m.show("c1", deadline: m.now() + 5).map(\.text), ["a", "b"])
    }

    func testEngineOption() throws {
        XCTAssertEqual(try Options.parse(["q"]).engine, .net)
        XCTAssertEqual(try Options.parse(["--engine", "app", "q"]).engine, .app)
        XCTAssertEqual(try Options.parse(["usage", "--engine", "app"]).engine, .app)
        assertCode(.usage, try Options.parse(["--engine", "x", "q"]))
    }
    func testFullPromptHoldsInstructionAndMaterials() throws {
        try String(repeating: "x", count: 20_000).write(to: dir.appendingPathComponent("a.txt"), atomically: true, encoding: .utf8)
        let p = try buildPrompt(try Options.parse(["-C", dir.path, "-f", "a.txt", "oceń"]), stdin: nil)
        XCTAssertTrue(p.full.hasPrefix("oceń\n\n<file path=\"a.txt\">")); XCTAssertGreaterThan(p.full.count, 20_000)
    }
    func testChatLocksAreIndependentAndLeaveNoFiles() throws {
        let a = try XCTUnwrap(try RunLock.tryAcquire(directory: dir, chat: "a"))
        XCTAssertNil(try RunLock.tryAcquire(directory: dir, chat: "a"))
        let b = try XCTUnwrap(try RunLock.tryAcquire(directory: dir, chat: "b"))
        XCTAssertEqual(RunLock.owners(directory: dir), [getpid()])
        a.release(); b.release()
        XCTAssertEqual(RunLock.owners(directory: dir), [])
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: dir.appendingPathComponent("running").path), [])
        assertCode(.usage, try RunLock.tryAcquire(directory: dir, chat: "../x"))
    }
    func testResumeFindsAChatByIDOrTitle() throws {
        let store = ChatStore(directory: dir), id = "4afe1628-e436-41dd-a65d-34177a331e67"
        for (i, t) in [("a", "Recenzja modułu Płatności"), ("b", "Recenzja"), ("c", "Plan urlopu"), ("d", "Plan remontu"), ("e", nil)] as [(String, String?)] { try store.record(id: i, title: t) }
        XCTAssertEqual(try store.find("platnosci"), "a") // part of a title, any case, no Polish marks
        XCTAssertEqual(try store.find("recenzja"), "b") // a whole title beats a part of another
        XCTAssertEqual(try store.find("e"), "e") // a known ID beats titles
        XCTAssertEqual(try store.find(id), id) // an ID from outside our list still works
        XCTAssertThrowsError(try store.find("plan")) {
            let e = $0 as? MuseError
            XCTAssertEqual(e?.code, .usage)
            for part in ["c", "Plan urlopu", "d", "Plan remontu"] { XCTAssertTrue(e?.message.contains(part) == true) }
        }
        assertCode(.usage, try store.find("nie ma")); assertCode(.usage, try store.find(" "))
    }
    func testParallelRecordsAreAllKept() {
        DispatchQueue.concurrentPerform(iterations: 40) { try? ChatStore(directory: dir).record(id: "c\($0)", title: nil) }
        XCTAssertEqual(ChatStore(directory: dir).chats.count, 40)
    }
}
