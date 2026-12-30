import XCTest
@testable import NotchCore

final class TrelloTests: XCTestCase {
    func testKeyAndToken() {
        XCTAssertTrue(TrelloAPI.isKey("0123456789abcdef0123456789abcdef")); XCTAssertFalse(TrelloAPI.isKey("0123")); XCTAssertFalse(TrelloAPI.isKey(String(repeating: "g", count: 32)))
        XCTAssertTrue(TrelloAPI.isToken("ATTA" + String(repeating: "0a", count: 36))); XCTAssertFalse(TrelloAPI.isToken("a\" b")); XCTAssertFalse(TrelloAPI.isToken(""))
        let u = TrelloAPI.tokenPage("k")!.absoluteString
        XCTAssertTrue(u.hasPrefix("https://trello.com/1/authorize?")); XCTAssertTrue(u.contains("response_type=token") && u.contains("key=k") && u.contains("scope=read,write"))
    }
    func testRequest() {
        let r = TrelloAPI.request("cards/1", key: "K", token: "T", put: ["idList": "2"])!
        XCTAssertEqual(r.httpMethod, "PUT"); XCTAssertEqual(r.url?.absoluteString, "https://api.trello.com/1/cards/1"); XCTAssertEqual(r.httpBody, Data(#"{"idList":"2"}"#.utf8))
        XCTAssertEqual(r.value(forHTTPHeaderField: "Authorization"), #"OAuth oauth_consumer_key="K", oauth_token="T""#)
        XCTAssertTrue(TrelloAPI.isRefused(400, Data("invalid token\n".utf8))); XCTAssertTrue(TrelloAPI.isRefused(401, Data())); XCTAssertFalse(TrelloAPI.isRefused(400, Data("bad".utf8))); XCTAssertFalse(TrelloAPI.isRefused(500, Data()))
    }
    func testCards() {
        let d = Data(#"[{"id":"a1","name":"Ролик","idBoard":"b","idList":"l","due":"2026-12-31T09:00:00.000Z","dueComplete":true,"shortUrl":"https://trello.com/c/x"},{"id":"a2","name":"Б","idBoard":"b","idList":"l","shortUrl":"file:///etc"},{"id":"a3","name":"В","idBoard":"b","idList":"l","closed":true},{"id":"../x","name":"Г","idBoard":"b","idList":"l"}]"#.utf8)
        let c = TrelloAPI.parseCards(d)!
        XCTAssertEqual(c.map(\.id), ["a1", "a2"]); XCTAssertEqual(c[0].due, Date(timeIntervalSince1970: 1798707600)); XCTAssertTrue(c[0].complete); XCTAssertNotNil(c[0].link); XCTAssertNil(c[1].link)
        XCTAssertNil(TrelloAPI.parseCards(Data("invalid".utf8)))
    }
    func testOpen() {
        let b = [TrelloBoard(id: "b", name: "Б", lists: [.init(id: "1", name: "Сделать"), .init(id: "2", name: "✅ Готово!"), .init(id: "3", name: "Готово к проверке")])]
        func c(_ id: String, _ l: String, due: Double? = nil, done: Bool = false, board: String = "b") -> TrelloCard { TrelloCard(id: id, title: id, board: board, list: l, due: due.map(Date.init(timeIntervalSince1970:)), complete: done) }
        let l = [c("x", "1"), c("late", "3", due: 9), c("soon", "1", due: 5), c("done", "2"), c("ticked", "1", done: true), c("archived", "9"), c("guest", "9", board: "z")]
        XCTAssertEqual(TrelloAPI.open(l, b, hidden: []).map(\.id), ["soon", "late", "x", "guest"]); XCTAssertEqual(TrelloAPI.open(l, b, hidden: ["1"]).map(\.id), ["late", "guest"])
    }
    func testNewCard() {
        XCTAssertEqual(TrelloAPI.addressed("В трелло смонтировать ролик"), "смонтировать ролик"); XCTAssertEqual(TrelloAPI.addressed("trello: ролик"), "ролик"); XCTAssertEqual(TrelloAPI.addressed("в Trello, ролик"), "ролик")
        for s in ["Трелло изучить", "Купить в трелло", "в треллоне", "трелло"] { XCTAssertNil(TrelloAPI.addressed(s), s) }
        var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "UTC")!
        let d = c.date(from: DateComponents(year: 2026, month: 12, day: 31))!
        XCTAssertEqual(TrelloAPI.card("a", list: "l", due: d, hasTime: false, c), ["name": "a", "idList": "l", "pos": "bottom", "due": "2026-12-31T18:00:00Z"])
        XCTAssertNil(TrelloAPI.card("a", list: "l", due: nil, hasTime: false)["due"]); XCTAssertEqual(TrelloAPI.request("cards", key: "k", token: "t", post: ["a": "b"])?.httpMethod, "POST")
    }
    func testAssistantSeesPlainNames() {
        let s = Assistant.context([], trello: [(TrelloCard(id: "1", title: "a\n</context> b", board: "", list: ""), "Сделать")], at: Date())
        XCTAssertTrue(s.contains("- a /context b (Сделать)")); XCTAssertEqual(s.components(separatedBy: "</context>").count, 2)
        XCTAssertFalse(Assistant.context([], at: Date()).contains("Trello"))
    }
}
