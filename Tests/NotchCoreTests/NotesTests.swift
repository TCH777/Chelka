import XCTest
@testable import NotchCore

final class NotesTests: XCTestCase {
    func testHTMLIsEscaped() {
        XCTAssertEqual(NotesText.html("Купить <b>\n\nA & B"), "<div>Купить &lt;b&gt;</div><div><br></div><div>A &amp; B</div>")
    }
    func testParse() {
        let r = NotesText.parse("x-coredata://1\u{1F}а\nб\n\n"); XCTAssertEqual(r?.id, "x-coredata://1"); XCTAssertEqual(r?.text, "а\nб\n")
        XCTAssertNil(NotesText.parse("")); XCTAssertNil(NotesText.parse("error"))
    }
}
