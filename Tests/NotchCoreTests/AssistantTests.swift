import XCTest
@testable import NotchCore

final class AssistantTests: XCTestCase {
    func testSplit() {
        let r = Handoff.split("Подготовил.\n@@task {\"project\":\"сайт\",\"task\":\"Почини меню\"}\n@@task {\"project\":\"\",\"task\":\"Б\"}")
        XCTAssertEqual(r.text, "Подготовил."); XCTAssertEqual(r.tasks, [Handoff(project: "сайт", task: "Почини меню"), Handoff(project: nil, task: "Б")])
    }
    func testHalfArrivedTaskIsHidden() {
        for s in ["Да\n@@", "Да\n@@tas", "Да\n@@task {\"proj"] { XCTAssertEqual(Handoff.split(s).text, "Да"); XCTAssertTrue(Handoff.split(s).tasks.isEmpty) }
        XCTAssertEqual(Handoff.split("a\n\nb @ c").text, "a\n\nb @ c")
    }
    func testLinkKeepsTextExact() {
        let u = Handoff(project: nil, task: "a+b & c=d?\n#1 ж").link(folder: "/Users/x/Desktop/музыка")!
        XCTAssertTrue(u.absoluteString.hasPrefix("claude://code/new?q=")); XCTAssertFalse(u.absoluteString.contains("+")); XCTAssertNil(u.fragment)
        let q = URLComponents(url: u, resolvingAgainstBaseURL: false)!.queryItems!
        XCTAssertEqual(q.map(\.value), ["a+b & c=d?\n#1 ж", "/Users/x/Desktop/музыка"])
    }
    func testProjects() {
        XCTAssertEqual(Assistant.projects(["/U/x", "/U/x/a", "/U/x/a", "/U/x/p/b", "/U/x/q/b", "/U/x/Library/z", "/T/scratch-workspaces/1"], home: "/U/x"),
                       ["a": "/U/x/a", "p/b": "/U/x/p/b", "q/b": "/U/x/q/b"])
    }
    func testTranscript() {
        let s = """
        {"type":"mode","mode":"x"}
        {"type":"user","message":{"content":[{"type":"text","text":"<context>\\nСейчас"},{"type":"image","source":{"data":"AQ=="}},{"type":"text","text":"Привет"}]}}
        {"type":"assistant","message":{"content":[{"type":"thinking","thinking":"m"}]}}
        {"type":"assistant","message":{"content":[{"type":"text","text":"Да"}]}}
        broken
        """
        XCTAssertEqual(Transcript.messages(Data(s.utf8)), [.init(mine: true, text: "Привет", images: [Data([1])]), .init(mine: false, text: "Да", images: [])])
        XCTAssertEqual(Transcript.folder(for: "/Users/a b/чат.1"), "-Users-a-b-----1")
    }
    func testHoverReach() {
        let n = CGRect(x: 771, y: 1085, width: 185, height: 32), size = CGSize(width: 440, height: 200), scr = CGRect(x: 0, y: 0, width: 1728, height: 1117)
        func opens(_ r: NotchGeometry.Reach, _ x: Double, _ y: Double, wing: Double = 0) -> Bool {
            var m = NotchMachine(geometry: NotchGeometry(notch: n, panelSize: size, reach: r, wing: wing, screen: scr))
            m.mouse(CGPoint(x: x, y: y), at: 0); m.mouse(CGPoint(x: x, y: y), at: 0.3)
            return m.isOpen
        }
        XCTAssertFalse(opens(.notch, 660, 1117)); XCTAssertTrue(opens(.wide, 660, 1117)); XCTAssertFalse(opens(.wide, 660, 1100)); XCTAssertFalse(opens(.wide, 300, 1117))
        XCTAssertTrue(opens(.edge, 5, 1117)); XCTAssertFalse(opens(.edge, 5, 1100)); XCTAssertTrue(opens(.notch, 712, 1100, wing: 56))
    }
}
