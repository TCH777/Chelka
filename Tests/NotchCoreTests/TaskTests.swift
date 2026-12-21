import XCTest
@testable import NotchCore

final class TaskTests: XCTestCase {
    let t0 = Date(timeIntervalSince1970: 1000)
    func hook(_ name: String, _ extra: String = "") -> TaskEvent? {
        ClaudeHook.event(from: Data(#"{"hook_event_name":"\#(name)","session_id":"s","cwd":"/a/site"\#(extra)}"#.utf8), app: "x")
    }
    func testClaudeTurn() {
        var s = TaskStore()
        XCTAssertFalse(s.apply(hook("UserPromptSubmit")!, at: t0))
        XCTAssertEqual(s.items[0].title, "site")
        XCTAssertTrue(s.apply(hook("PermissionRequest")!, at: t0 + 3))
        XCTAssertFalse(s.apply(hook("Notification", #","notification_type":"permission_prompt""#)!, at: t0 + 4), "announce once")
        _ = s.apply(hook("PostToolUse")!, at: t0 + 5); XCTAssertEqual(s.items[0].state, .running)
        XCTAssertTrue(s.apply(hook("Stop")!, at: t0 + 20)); XCTAssertEqual(s.items[0].since, t0)
        _ = s.apply(hook("PostToolUse")!, at: t0 + 21); XCTAssertEqual(s.items[0].state, .done, "late event must not revive")
        s.expire(at: t0 + 400); XCTAssertEqual(s.items.count, 1); s.expire(at: t0 + 700); XCTAssertTrue(s.items.isEmpty)
    }
    func testUnknownWorkingSessionAppearsButDismissedDoesNot() {
        var s = TaskStore()
        _ = s.apply(hook("PostToolUse")!, at: t0); XCTAssertEqual(s.items.map(\.state), [.running])
        s.remove("claude-s")
        _ = s.apply(hook("PostToolUse")!, at: t0 + 1); XCTAssertTrue(s.items.isEmpty)
        _ = s.apply(hook("UserPromptSubmit")!, at: t0 + 2); XCTAssertEqual(s.items.count, 1)
    }
    func testShortTurnIsQuiet() {
        var s = TaskStore()
        _ = s.apply(hook("UserPromptSubmit")!, at: t0); XCTAssertFalse(s.apply(hook("Stop")!, at: t0 + 4))
    }
    func testIgnoredHooks() {
        XCTAssertNil(hook("Notification", #","notification_type":"idle_prompt""#))
        XCTAssertNil(hook("PreToolUse", #","tool_name":"Bash""#))
        XCTAssertNil(ClaudeHook.event(from: Data("junk".utf8), app: nil))
    }
    func testInterruptedClaudeExpiresButCommandStays() {
        var s = TaskStore()
        _ = s.apply(hook("UserPromptSubmit")!, at: t0)
        _ = s.apply(TaskEvent(id: "c", kind: .command, title: "make", state: .running), at: t0)
        s.expire(at: t0 + 1801); XCTAssertEqual(s.items.map(\.id), ["c"])
    }
    func testWaitingComesFirst() {
        var s = TaskStore()
        _ = s.apply(TaskEvent(id: "c", kind: .command, title: "make", state: .running), at: t0)
        _ = s.apply(hook("PermissionRequest")!, at: t0 + 1); XCTAssertEqual(s.items[0].kind, .claude)
    }
    func testSafariDownload() {
        var d = DownloadTracker(initial: ["old.crdownload"])
        XCTAssertEqual(d.update(["old.crdownload", "a.zip.download"]).map(\.title), ["a.zip"])
        let e = d.update(["old.crdownload", "a.zip"]); XCTAssertEqual(e.map(\.state), [.done]); XCTAssertEqual(e[0].title, "a.zip")
    }
    func testChromeUnnamedAndCancelled() {
        var d = DownloadTracker(initial: [])
        XCTAssertEqual(d.update(["Unconfirmed 12.crdownload"])[0].title, "Файл")
        XCTAssertEqual(d.update(["b.pdf"])[0].title, "b.pdf")
        _ = d.update(["b.pdf", "c.zip.crdownload"])
        let e = d.update(["b.pdf"]); XCTAssertEqual(e.count, 1); XCTAssertNil(e[0].state)
    }
    func testCountdownPauseAndPomodoro() {
        var c = Countdown(minutes: 5, at: t0)
        c.toggle(at: t0 + 60); XCTAssertEqual(c.left(at: t0 + 500), 240)
        c.toggle(at: t0 + 500); XCTAssertEqual(c.left(at: t0 + 510), 230); XCTAssertNil(c.next(at: t0))
        let p = Countdown.pomodoro(at: t0)
        XCTAssertEqual(p.next(at: t0)?.phase, .rest); XCTAssertEqual(p.next(at: t0)?.next(at: t0)?.phase, .work)
        XCTAssertEqual(Countdown.text(750), "12:30"); XCTAssertEqual(Countdown.text(3600), "1:00:00")
    }
}
