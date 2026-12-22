import XCTest
@testable import AskMuseCore

final class JSONSchemaTests: XCTestCase {
    func errors(_ schema: String, _ json: String) throws -> [String] {
        try JSONSchema(data: Data(schema.utf8)).validate(try JSONSerialization.jsonObject(with: Data(json.utf8), options: .fragmentsAllowed))
    }
    func check(_ schema: String, ok: [String], bad: [String], line: UInt = #line) throws {
        for j in ok { XCTAssertEqual(try errors(schema, j), [], j, line: line) }
        for j in bad { XCTAssertFalse(try errors(schema, j).isEmpty, j, line: line) }
    }
    func testTypes() throws {
        try check(#"{"type":"integer"}"#, ok: ["1", "2.0"], bad: ["1.5", "true", "\"1\""])
        try check(#"{"type":"number"}"#, ok: ["1", "1.5"], bad: ["true", "null"])
        try check(#"{"type":"boolean"}"#, ok: ["true", "false"], bad: ["1", "0"])
        try check(#"{"type":["string","null"]}"#, ok: ["\"a\"", "null"], bad: ["1"])
    }
    func testObjects() throws {
        try check(#"{"type":"object","required":["a"],"properties":{"a":{"type":"string"},"b":{"type":"integer"}},"additionalProperties":false}"#,
                  ok: [#"{"a":"x"}"#, #"{"a":"x","b":1}"#], bad: ["{}", #"{"a":1}"#, #"{"a":"x","c":1}"#, "[]"])
        try check(#"{"additionalProperties":{"type":"integer"}}"#, ok: [#"{"z":1}"#], bad: [#"{"z":"1"}"#])
    }
    func testItemsEnumConstAndRange() throws {
        try check(#"{"type":"array","items":{"enum":["a",1]}}"#, ok: ["[]", #"["a",1]"#], bad: [#"["b"]"#, "[true]"])
        try check(#"{"const":1}"#, ok: ["1"], bad: ["2", "true"])
        try check(#"{"minimum":0,"maximum":1}"#, ok: ["0", "1", "\"tekst\""], bad: ["-1", "1.1"])
    }
    func testErrorNamesThePath() throws {
        XCTAssertTrue(try errors(#"{"properties":{"a":{"items":{"type":"string"}}}}"#, #"{"a":["x",1]}"#)[0].contains("$.a[1]"))
    }
    func testUnsupportedKeywordIsUsageErrorEvenWhenNested() throws {
        assertCode(.usage, try JSONSchema(data: Data(#"{"properties":{"a":{"pattern":"x"}}}"#.utf8)))
        assertCode(.usage, try JSONSchema(data: Data("nie json".utf8)))
        assertCode(.usage, try JSONSchema(data: Data(#"{"type":"strnig"}"#.utf8)))
        XCTAssertNoThrow(try JSONSchema(data: Data(#"{"$schema":"x","title":"t","description":"d","properties":{"pattern":{"type":"string"}}}"#.utf8)))
    }
    func testExtractJSON() {
        XCTAssertEqual((extractJSON("json\n{\"a\":1}") as? [String: Int]), ["a": 1])
        XCTAssertEqual((extractJSON("Oto wynik:\n```json\n{\"a\":\"}\"}\n```\nGotowe") as? [String: String]), ["a": "}"])
        XCTAssertEqual((extractJSON("[1,2]") as? [Int]), [1, 2])
        XCTAssertNil(extractJSON("brak")); XCTAssertNil(extractJSON("{\"a\":"))
    }
    func testAmbiguousJSONIsRejected() { XCTAssertNil(extractJSON("{\"a\":1} oraz {\"a\":2}")) }
}
