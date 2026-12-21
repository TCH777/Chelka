import XCTest
@testable import NotchCore

final class NotchMachineTests: XCTestCase {
    // Notch 200x32 at the top of a 1728x1117 screen.
    let top = CGPoint(x: 864, y: 1117), side = CGPoint(x: 740, y: 1100), away = CGPoint(x: 300, y: 500)
    var m = NotchMachine(geometry: .init(notch: CGRect(x: 764, y: 1085, width: 200, height: 32),
                                         panelSize: CGSize(width: 440, height: 200)))

    func testOpensAtVeryTopEdge() {
        m.mouse(top, at: 0); XCTAssertFalse(m.isOpen)
        m.mouse(top, at: 0.08); XCTAssertEqual(m.openedBy, .hover)
    }
    func testDeadlineOpensWithoutMovement() {
        m.mouse(top, at: 5)
        m.mouse(top, at: m.deadline!); XCTAssertTrue(m.isOpen)
    }
    func testSideNeedsLongerDwell() {
        m.mouse(side, at: 0); m.mouse(side, at: 0.2); XCTAssertFalse(m.isOpen)
        m.mouse(side, at: 0.25); XCTAssertTrue(m.isOpen)
    }
    func testPassingThroughDoesNotOpen() {
        m.mouse(top, at: 0); m.mouse(away, at: 0.05); m.mouse(away, at: 1); XCTAssertFalse(m.isOpen)
        XCTAssertNil(m.deadline)
    }
    func testClickBesideNotchKeepsClosedUntilLeaving() {
        m.mouse(side, at: 0); m.click(side); m.mouse(side, at: 2); XCTAssertFalse(m.isOpen)
        m.mouse(away, at: 3); m.mouse(top, at: 4); m.mouse(top, at: 4.1); XCTAssertTrue(m.isOpen)
    }
    func testBriefExitDoesNotClose() {
        m.click(top)
        m.mouse(away, at: 1); m.mouse(top, at: 1.2); m.mouse(top, at: 3); XCTAssertTrue(m.isOpen)
        m.mouse(away, at: 4); m.mouse(away, at: 4.35); XCTAssertFalse(m.isOpen)
    }
    func testSwipeOpensAndCloses() {
        m.scroll(down: 7, began: true, at: side); XCTAssertFalse(m.isOpen)
        m.scroll(down: 7, began: false, at: side); XCTAssertEqual(m.openedBy, .swipe)
        m.scroll(down: -14, began: true, at: top); XCTAssertFalse(m.isOpen)
        m.mouse(top, at: 1); m.mouse(top, at: 2); XCTAssertFalse(m.isOpen, "must not reopen under the cursor")
    }
    func testSwipeElsewhereIgnored() {
        m.scroll(down: 100, began: true, at: away); XCTAssertFalse(m.isOpen)
    }
    func testHotkeyStaysOpenWithCursorAway() {
        m.hotkey(); m.mouse(away, at: 0); m.mouse(away, at: 60); XCTAssertEqual(m.openedBy, .hotkey)
        m.hotkey(); XCTAssertFalse(m.isOpen)
    }
    func testHotkeyThenVisitThenLeaveCloses() {
        m.hotkey(); m.mouse(top, at: 0); m.mouse(away, at: 1); m.mouse(away, at: 1.4); XCTAssertFalse(m.isOpen)
    }
    func testClickOutsideCloses() { m.hotkey(); m.click(away); XCTAssertFalse(m.isOpen) }
    func testAnnounceClosesItself() {
        m.announce(at: 0); m.click(away); m.mouse(away, at: 4); XCTAssertEqual(m.openedBy, .auto)
        m.mouse(away, at: 5); XCTAssertFalse(m.isOpen)
    }
    func testAnnounceStaysWhileVisited() {
        m.announce(at: 0); m.mouse(top, at: 3); m.mouse(top, at: 30); XCTAssertTrue(m.isOpen)
        m.mouse(away, at: 31); m.mouse(away, at: 31.4); XCTAssertFalse(m.isOpen)
    }
}
