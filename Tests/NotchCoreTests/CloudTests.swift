import XCTest
@testable import NotchCore

final class CloudTests: XCTestCase {
    func line(_ body: String, event: String = "message") -> String {
        let o: [String: Any] = ["id": "m1", "time": 1000, "event": event, "message": body]
        return String(decoding: try! JSONSerialization.data(withJSONObject: o), as: UTF8.self)
    }
    func testStates() {
        let m = CloudMessage.parse(line(#"{"id":"abcdef0123","p":"shorts-factory","s":"waiting"}"#))
        XCTAssertEqual(m?.event.title, "shorts-factory"); XCTAssertEqual(m?.event.state, .waiting); XCTAssertEqual(m?.date, Date(timeIntervalSince1970: 1000))
        XCTAssertEqual(CloudMessage.parse(line(#"{"id":"abcdef0123","s":"working"}"#))?.event.resume, true)
        let r = CloudMessage.parse(line(#"{"id":"abcdef0123","s":"remove"}"#)); XCTAssertNotNil(r); XCTAssertNil(r?.event.state)
    }
    func testRejected() {
        XCTAssertNil(CloudMessage.parse(line("{}", event: "keepalive"))); XCTAssertNil(CloudMessage.parse(line("hello")))
        XCTAssertNil(CloudMessage.parse(line(#"{"id":"../../x1234","s":"done"}"#))); XCTAssertNil(CloudMessage.parse(line(#"{"id":"abcdef0123","s":"boom"}"#)))
    }
    func testPC() {
        let e = CloudMessage.parse(line(#"{"id":"abcdef0123","p":"shorts","t":"Аудит","b":"session_01Ab","h":"pc","s":"running"}"#))?.event
        XCTAssertEqual(e?.title, "Аудит"); XCTAssertEqual(e?.detail, "shorts · ПК"); XCTAssertEqual(e?.link, "claude://claude.ai/code/session_01Ab")
        XCTAssertNil(CloudMessage.parse(line(#"{"id":"abcdef0123","b":"../evil?x=1","s":"done"}"#))?.event.link)
    }
}
