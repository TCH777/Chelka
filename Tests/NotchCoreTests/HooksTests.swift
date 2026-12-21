import XCTest
@testable import NotchCore

final class HooksTests: XCTestCase {
    func obj(_ d: Data) -> NSDictionary { try! JSONSerialization.jsonObject(with: d) as! NSDictionary }
    func testConnectKeepsOthersAndUndoes() throws {
        let mine = Data(#"{"model":"opus","hooks":{"Stop":[{"hooks":[{"type":"command","command":"say hi"}]}],"Odd":[]}}"#.utf8)
        for a in Agent.allCases {
            let on = try a.settings(from: mine, connected: true)
            XCTAssertTrue(a.isConnected(on)); XCTAssertFalse(a.isConnected(mine))
            XCTAssertEqual(obj(try a.settings(from: on, connected: true)), obj(on))
            XCTAssertEqual(obj(try a.settings(from: on, connected: false)), obj(mine))
        }
        XCTAssertEqual(obj(try Agent.codex.settings(from: Agent.codex.settings(from: nil, connected: true), connected: false)), [:])
    }
    func testUnreadableThrows() {
        for s in ["{bad", "[]", #"{"hooks":[]}"#, #"{"hooks":{"Stop":{}}}"#] { XCTAssertThrowsError(try Agent.codex.settings(from: Data(s.utf8), connected: true), s) }
    }
    func testCodexEvents() {
        let id = "019a0b1c-2d3e-7f40-8a5b-6c7d8e9f0a1b"
        func ev(_ n: String, _ extra: String = "", app: String? = nil) -> TaskEvent? {
            CodexHook.event(from: Data(#"{"hook_event_name":"\#(n)","session_id":"\#(id)","cwd":"/Users/a/site"\#(extra)}"#.utf8), app: app) { _ in "Чат" }
        }
        XCTAssertEqual(ev("UserPromptSubmit")?.state, .running); XCTAssertEqual(ev("Stop")?.state, .done); XCTAssertEqual(ev("PermissionRequest")?.state, .waiting)
        XCTAssertEqual(ev("Stop")?.detail, "Codex · site"); XCTAssertNil(ev("SessionEnd")!.state); XCTAssertTrue(ev("PostToolUse")!.resume)
        XCTAssertNil(ev("Stop", #","agent_id":"x""#)); XCTAssertNil(ev("SessionStart"))
        XCTAssertNotNil(ev("Stop")?.link.flatMap(ChatLink.url)); XCTAssertNil(ev("Stop", app: "com.apple.Terminal")?.link)
        XCTAssertNil(ChatLink.url("codex://threads/new?prompt=x")); XCTAssertNil(ChatLink.url("https://a.b"))
    }
}
