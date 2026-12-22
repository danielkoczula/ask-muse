import XCTest
@testable import AskMuseCore

final class MuseScreenTests: XCTestCase {
    func screen(_ path: String = "/thread/abc", _ log: [FakeElement] = [], _ extra: [FakeElement] = []) -> MuseScreen {
        MuseScreen(windows: [window(path: path, log: log, extra: extra)])!
    }
    func reply(_ blocks: [FakeElement]) -> String {
        let group = FakeElement("AXGroup", classes: ["contents"], blocks + [G(B("Odpowiedz"), classes: ["contents"])])
        return screen("/thread/a", [user("q"), G(group, classes: ["flex", "flex-col"])]).messages.last!.text
    }

    func testNoWebAreaMeansNoScreen() { XCTAssertNil(MuseScreen(windows: [])); XCTAssertNil(MuseScreen(windows: [FakeElement("AXWindow")])) }
    func testRoutes() {
        for (p, r) in [("/", Route.main), ("/thread/new", .new), ("/thread/1e2c-16", .thread("1e2c-16")), ("/ideas", .other), ("/thread/", .other)] {
            XCTAssertEqual(screen(p).route, r)
        }
    }
    func testControls() {
        let s = screen("/thread/a", [], [FakeElement("AXTextArea", label: "Message in Mój czat"), B("Wyślij"), B("Załącz plik"), B("Nowy czat poboczny")])
        XCTAssertEqual(s.chatTitle, "Mój czat"); XCTAssertNotNil(s.sendButton); XCTAssertNotNil(s.attachButton); XCTAssertNotNil(s.newChatButton); XCTAssertNotNil(s.mainLink)
        XCTAssertFalse(s.isRunning); XCTAssertNil(screen().composer); XCTAssertNil(screen().sendButton)
    }
    func testEnglishLabels() { XCTAssertNotNil(screen("/", [], [B("Send")]).sendButton); XCTAssertTrue(screen("/", [], [B("Stop")]).isRunning) }
    func testTwoComposersAreAmbiguous() { XCTAssertNil(screen("/", [], [FakeElement("AXTextArea"), FakeElement("AXTextArea")]).composer) }
    func testStopWordInReplyIsNotRunning() {
        let s = screen("/thread/a", [user("Zatrzymaj"), assistant(G(T("Zatrzymaj")))])
        XCTAssertFalse(s.isRunning); XCTAssertEqual(s.messages, [Message(role: .user, text: "Zatrzymaj"), Message(role: .assistant, text: "Zatrzymaj")])
    }
    func testChatRowsExcludeMainChat() {
        let row = { FakeElement("AXButton", label: $0, classes: ["group/nav-row", "flex"]) }
        XCTAssertEqual(screen("/", [], [row("Główny czat 58m"), row("Test"), B("Inny")]).chatRows.map(\.label), ["Test"])
    }
    func testConsecutiveRepliesMerge() {
        XCTAssertEqual(screen("/thread/a", [user("q"), assistant(G(T("A"))), assistant(G(T("B")))]).messages.map(\.text), ["q", "A\n\nB"])
    }
    func testCodeKeepsIndentationAndLanguage() {
        XCTAssertEqual(reply([G(T("Oto:"))] + code("python", "def f():\n\n    return 1\n")), "Oto:\n\n```python\ndef f():\n\n    return 1\n```")
    }
    func testCodeContainingFenceGetsLongerFence() {
        XCTAssertEqual(reply(code("md", "```\nx\n```\n")), "````md\n```\nx\n```\n````")
    }
    func testHeadingListsAndTable() {
        let cell = { FakeElement("AXCell", [T($0)]) }
        let nested = FakeElement("AXGroup", "AXApplicationGroup", classes: ["list-inside"], text: "Zagnieżdżony", [G(T("Zagnieżdżony"))])
        let bullets = FakeElement("AXGroup", "AXApplicationGroup", classes: ["list-inside"], [G(T("Punkt"), nested, text: "Punkt\nZagnieżdżony")])
        let numbered = FakeElement("AXList", "AXContentList", classes: ["list-inside"],
            [FakeElement("AXGroup", text: "1. Pierwszy", [FakeElement("AXListMarker", value: "1"), T("Pierwszy")]), FakeElement("AXGroup", text: "2. Drugi", [FakeElement("AXListMarker", value: "2"), T("Drugi")])])
        let table = FakeElement("AXTable", [FakeElement("AXRow", [cell("A"), cell("B")]), FakeElement("AXRow", [cell("1"), cell("2")]), FakeElement("AXColumn", [cell("A")])])
        XCTAssertEqual(reply([FakeElement("AXHeading", level: 2, text: "Tytuł"), bullets, numbered, table]),
                       "## Tytuł\n\n- Punkt\n  - Zagnieżdżony\n\n1. Pierwszy\n2. Drugi\n\n| A | B |\n| --- | --- |\n| 1 | 2 |")
    }
    func testLinkCardKeepsURL() {
        XCTAssertEqual(reply([FakeElement("AXLink", label: "link example.com", url: "https://example.com/", [G(T("link")), G(T("example.com"))])]), "[link](https://example.com/)")
    }
    func testInlineLinkKeepsURL() {
        XCTAssertEqual(reply([G(T("Zobacz "), FakeElement("AXLink", label: "opis", url: "https://a.pl/", [T("opis")]), text: "Zobacz opis tutaj")]), "Zobacz [opis](https://a.pl/) tutaj")
    }
    func testApprovalOnlyFromButtons() {
        XCTAssertTrue(screen("/thread/a", [user("q")], [B("Zezwól raz")]).needsApproval)
        XCTAssertTrue(screen("/thread/a", [user("q"), G(B("Zatwierdź"))]).needsApproval)
        XCTAssertFalse(screen("/thread/a", [user("Zezwól"), assistant(G(T("Zezwól")))]).needsApproval)
    }
    func testLimitOnlyOutsideMessages() {
        XCTAssertTrue(screen("/thread/a", [], [T("Wykorzystano limit.")]).limitReached)
        XCTAssertFalse(screen("/thread/a", [user("Wykorzystano limit"), assistant(G(T("Wykorzystano limit")))]).limitReached)
    }
}
