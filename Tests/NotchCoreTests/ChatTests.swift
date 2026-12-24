import XCTest
@testable import NotchCore

final class ChatTests: XCTestCase {
    func p(_ s: String) -> ChatEvent? { ChatEvent.parse(Data(s.utf8)) }
    func testStream() {
        XCTAssertEqual(p(#"{"type":"system","subtype":"init","session_id":"a"}"#), .session("a")); XCTAssertNil(p(#"{"type":"system","subtype":"status"}"#))
        XCTAssertEqual(p(#"{"type":"stream_event","event":{"type":"content_block_delta","delta":{"type":"text_delta","text":"Да"}}}"#), .delta("Да"))
        XCTAssertNil(p(#"{"type":"stream_event","event":{"type":"content_block_delta","delta":{"type":"thinking_delta","thinking":"x"}}}"#))
        XCTAssertEqual(p(#"{"type":"result","subtype":"success","is_error":false,"result":"Да"}"#), .done("Да"))
        XCTAssertEqual(p(#"{"type":"result","subtype":"success","is_error":true,"result":"You've hit your session limit · resets 6:20pm (Asia/Yekaterinburg)"}"#), .failed("достигнут лимит, сброс в 18:20"))
    }
    func testEndedLoginIsNotALimit() {
        XCTAssertEqual(p(#"{"type":"result","subtype":"success","is_error":true,"result":"Failed to authenticate: this login reached its time limit and cannot be renewed. Run `claude auth login` to sign in again"}"#), .failed(ClaudeError.signIn))
        XCTAssertEqual(p(#"{"type":"result","subtype":"success","is_error":true,"result":"Something else"}"#), .failed("ошибка Claude"))
    }
    func testRefusedLinkIsNotALink() {
        XCTAssertEqual(p(#"{"type":"control_response","response":{"subtype":"success","request_id":"remote","response":{}}}"#), .ready(linked: true))
        XCTAssertEqual(p(#"{"type":"control_response","response":{"subtype":"error","request_id":"remote","error":"Session creation failed"}}"#), .ready(linked: false))
        XCTAssertNil(p(#"{"type":"control_response","response":{"subtype":"success","request_id":"other"}}"#))
        XCTAssertEqual(p(#"{"type":"system","subtype":"bridge_state","state":"failed"}"#), .link(false)); XCTAssertEqual(p(#"{"type":"system","subtype":"bridge_state","state":"connected"}"#), .link(true))
        XCTAssertNil(p(#"{"type":"system","subtype":"bridge_state","state":"ready"}"#))
    }
    func testMessageIsOneLine() {
        let d = ChatEvent.message("а\nб", images: [Data([1])]); XCTAssertEqual(d.filter { $0 == 10 }.count, 1); XCTAssertEqual(d.last, 10)
    }
    func testResetHours() {
        XCTAssertEqual(ClaudeError.describe("rate_limit", message: "resets 12am"), "достигнут лимит, сброс в 0:00")
        XCTAssertEqual(ClaudeError.describe("rate_limit", message: nil), "достигнут лимит")
    }
    func testFailedTurnIsShownAndCanResume() {
        let t = Date(timeIntervalSince1970: 0); var s = TaskStore()
        func h(_ n: String, _ x: String = "") -> TaskEvent {
            ClaudeHook.event(from: Data(#"{"hook_event_name":"\#(n)","session_id":"s","cwd":"/a/site"\#(x)}"#.utf8), app: nil, chat: .init(id: "local_1-a", title: "Чат"))!
        }
        _ = s.apply(h("UserPromptSubmit"), at: t); XCTAssertEqual(s.items[0].title, "Чат"); XCTAssertEqual(s.items[0].link, "claude://claude.ai/epitaxy/local_1-a")
        XCTAssertTrue(s.apply(h("StopFailure", #","error":"rate_limit""#), at: t + 2)); XCTAssertEqual(s.items[0].note, "достигнут лимит")
        _ = s.apply(h("PostToolUse"), at: t + 60); XCTAssertEqual(s.items[0].state, .running)
        _ = s.apply(h("Interrupt"), at: t + 61); XCTAssertTrue(s.items.isEmpty)
    }
    func testLinkMustBeAChat() {
        XCTAssertNotNil(ClaudeChatRef.url("claude://claude.ai/epitaxy/local_1-a")); XCTAssertNil(ClaudeChatRef.url("file:///x")); XCTAssertNil(ClaudeChatRef.url("claude://claude.ai/epitaxy/local_1?x=1"))
    }
    func testTimerSnaps() {
        XCTAssertEqual(["8", " 8:30 ", "8.30", "1:20:00", "0:45", "180", "23:59:59"].map { TimerScale.parse($0).map { Countdown.text($0 * 60) } }, ["8:00", "8:30", "8:30", "1:20:00", "0:45", "3:00:00", "23:59:59"])
        for bad in ["", "0", "0:00", ":30", "8:", "8:60", "-5", "8м", "1:2:3:4", "24:00:00", "99999", "٣"] { XCTAssertNil(TimerScale.parse(bad), bad) }
        for sec in 1...7300 { XCTAssertEqual(TimerScale.parse(Countdown.text(Double(sec))).map { Countdown.text($0 * 60) }, Countdown.text(Double(sec))) }
        XCTAssertEqual(TimerScale.position(minutes: 8.5), 13.5); XCTAssertEqual(TimerScale.position(minutes: 0.5), 3); XCTAssertEqual(TimerScale.position(minutes: 600), 125)
        for s in 1...125 { XCTAssertEqual(TimerScale.step(minutes: TimerScale.minutes(step: s)), s) }
        XCTAssertEqual(TimerScale.minutes(step: 3), 0.5); XCTAssertEqual(TimerScale.minutes(step: 6), 1); XCTAssertEqual(TimerScale.minutes(step: 900), 120); XCTAssertEqual(TimerScale.minutes(step: -4) * 60, 10)
        XCTAssertEqual((0...15).compactMap { TimerScale.label(step: $0) }, ["0", "1", "5", "10"])
        XCTAssertEqual(TimerScale.give(40.3), 40.3); XCTAssertLessThan(TimerScale.give(10_000), 128.01); XCTAssertGreaterThan(TimerScale.give(130), 125); XCTAssertLessThan(TimerScale.give(-2), 1); XCTAssertGreaterThan(TimerScale.give(-900), -2.01)
    }
    func testTools() {
        XCTAssertNil(ChatEvent.refusal(tool: "SendMessage", typed: true, pictures: false))
        XCTAssertNotNil(ChatEvent.refusal(tool: "SendMessage", typed: false, pictures: false))
        XCTAssertNotNil(ChatEvent.refusal(tool: "SendMessage", typed: true, pictures: true))
        XCTAssertNotNil(ChatEvent.refusal(tool: "Bash", typed: true, pictures: false))
        let l = Data(#"{"type":"control_request","request_id":"9","request":{"subtype":"can_use_tool","tool_name":"SendMessage","input":{"to":"a"}}}"#.utf8)
        XCTAssertEqual(ChatEvent.parse(l), .ask(id: "9", tool: "SendMessage", input: Data(#"{"to":"a"}"#.utf8)))
        XCTAssertTrue(String(decoding: ChatEvent.answer("9", input: Data(), refusal: "нет"), as: UTF8.self).contains("deny"))
        XCTAssertEqual(ChatEvent.parse(Data(#"{"type":"user","tool_use_result":{"success":true}}"#.utf8)), .sent(ok: true))
        XCTAssertEqual(ChatEvent.parse(Data(#"{"type":"control_response","response":{"request_id":"remote","subtype":"error"}}"#.utf8)), .ready(linked: false))
    }
}
