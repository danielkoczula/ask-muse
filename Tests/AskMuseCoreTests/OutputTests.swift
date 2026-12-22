import XCTest
@testable import AskMuseCore

final class OutputTests: XCTestCase {
    let turn = Turn(chatID: "id1", title: "T", text: "tekst/ąę\n")
    func object(_ s: String) throws -> NSDictionary { try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(s.utf8)) as? NSDictionary) }

    func testReplyShape() throws {
        let line = jsonLine(replyObject(Reply(turn: turn, structured: ["a": 1], duration: 1.234, appVersion: "18.2")))
        XCTAssertFalse(line.contains("\n")); XCTAssertTrue(line.contains("tekst/ąę"))
        XCTAssertEqual(try object(line), ["chat_id": "id1", "text": "tekst/ąę\n", "structured": ["a": 1], "duration_ms": 1234, "app_version": "18.2", "engine": "app", "model": NSNull(), "options": [String](), "cards": [[String: String]](), "context_isolated": false])
    }
    func testMissingValuesAreNull() throws {
        let o = try object(jsonLine(replyObject(Reply(turn: turn, structured: nil, duration: 0, appVersion: nil))))
        XCTAssertEqual(o["structured"] as? NSNull, NSNull()); XCTAssertEqual(o["app_version"] as? NSNull, NSNull())
    }
    func testFailureShape() throws {
        XCTAssertEqual(try object(jsonLine(failureObject(MuseError(.timeout, "m", chatID: "id1")))), ["type": "turn.failed", "error": "m", "exit_code": 124, "chat_id": "id1"])
    }
    func testStructuredRetriesInSameChatThenSucceeds() throws {
        let schema = try JSONSchema(data: Data(#"{"type":"object","required":["a"]}"#.utf8))
        var calls: [(String?, String?)] = [], replies = ["bez json", "{}", #"{"a":1}"#]
        let (t, v) = try askStructured(schema: schema) { calls.append(($0, $1)); return Turn(chatID: "c", title: nil, text: replies.removeFirst()) }
        XCTAssertEqual(calls.map(\.1), [nil, "c", "c"]); XCTAssertTrue(calls[2].0?.contains("brak pola „a”") == true); XCTAssertEqual(t.text, #"{"a":1}"#); XCTAssertEqual((v as? [String: Int]), ["a": 1])
    }
    func testStructuredGivesUpAfterTwoRetries() throws {
        let schema = try JSONSchema(data: Data("{}".utf8)); var n = 0
        XCTAssertThrowsError(try askStructured(schema: schema) { _, _ in n += 1; return Turn(chatID: "c", title: nil, text: "nie") }) {
            XCTAssertEqual(($0 as? MuseError)?.code, .invalidOutput); XCTAssertEqual(($0 as? MuseError)?.chatID, "c")
        }
        XCTAssertEqual(n, 3)
    }
    func testShellQuoting() {
        XCTAssertEqual(shellQuoted("a $(rm x) \"b\""), "'a $(rm x) \"b\"'"); XCTAssertEqual(shellQuoted("it's"), #"'it'\''s'"#)
    }
    func testUsage() {
        XCTAssertEqual(parseUsage(["Ogólne", "Użycie", "Plan bezpłatny", "Limit tygodniowy zostanie zresetowany w dniu 28 gru", "Wykorzystano 7%", "Wygląd"]),
                       Usage(plan: "Plan bezpłatny", reset: "Limit tygodniowy zostanie zresetowany w dniu 28 gru", usedPercent: 7))
        XCTAssertNil(parseUsage(["Bateria 50%"])); XCTAssertNil(parseUsage(["Użycie", "Wygląd"]))
    }
}
