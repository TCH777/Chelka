import XCTest
@testable import NotchCore

final class StatusTests: XCTestCase {
    let t0 = Date(timeIntervalSince1970: 100_000)
    func testLinks() {
        XCTAssertEqual(MeetingLink.find(in: [nil, "Док https://evil.com/zoom.us и https://us02web.zoom.us/j/1?pwd=a"])?.host, "us02web.zoom.us")
        XCTAssertNil(MeetingLink.find(in: ["https://notzoom.us/j/1", "http://zoom.us/j/1"]))
    }
    func testMeetingWindow() {
        let m = Meeting(id: "1", title: "A", start: t0, end: t0 + 1800, link: nil)
        XCTAssertFalse(m.isVisible(at: t0 - 601)); XCTAssertTrue(m.isVisible(at: t0 - 600)); XCTAssertFalse(m.isVisible(at: t0 + 300))
        XCTAssertEqual(m.when(at: t0 - 290), "через 5 мин"); XCTAssertEqual(m.when(at: t0 + 1), "уже идёт")
        let later = Meeting(id: "2", title: "B", start: t0 + 300, end: t0 + 900, link: nil)
        XCTAssertEqual(Meeting.next([later, m], at: t0 - 60)?.id, "1"); XCTAssertEqual(Meeting.next([later, m], at: t0 + 301)?.id, "2")
    }
    func testPower() {
        var p = PowerTracker()
        XCTAssertFalse(p.update(Power(percent: 21, plugged: false, charging: false), at: t0)); XCTAssertFalse(p.isVisible(at: t0))
        XCTAssertTrue(p.update(Power(percent: 20, plugged: false, charging: false), at: t0)); XCTAssertTrue(p.isVisible(at: t0))
        XCTAssertFalse(p.update(Power(percent: 19, plugged: false, charging: false), at: t0))
        XCTAssertTrue(p.update(Power(percent: 19, plugged: true, charging: true), at: t0))
        XCTAssertTrue(p.isVisible(at: t0 + 7)); XCTAssertFalse(p.isVisible(at: t0 + 9))
    }
    func testHeadphones() {
        let j = #"{"SPBluetoothDataType":[{"device_connected":[{"Мышь":{"device_minorType":"Mouse","device_batteryLevelMain":"9%"}},{"AirPods":{"device_minorType":"Headphones","device_batteryLevelLeft":"80%","device_batteryLevelRight":"75%"}}]}]}"#
        XCTAssertEqual(Headphones.parse(Data(j.utf8)), Headphones(name: "AirPods", detail: "Л 80% · П 75%")); XCTAssertNil(Headphones.parse(Data("{}".utf8)))
    }
    func testVolumeKeys() {
        XCTAssertTrue(VolumeKey.parse(0x0000_0A00).map { $0 == (.up, true) } == true); XCTAssertTrue(VolumeKey.parse(0x0001_0B00).map { $0 == (.down, false) } == true)
        XCTAssertTrue(VolumeKey.parse(0x0007_0A01).map { $0 == (.mute, true) } == true); XCTAssertNil(VolumeKey.parse(0x0010_0A00)); XCTAssertNil(VolumeKey.parse(0x0004_0A00))
        XCTAssertTrue(VolumeKey.parse(0x0002_0A00).map { $0 == (.brighter, true) } == true); XCTAssertTrue(VolumeKey.parse(0x0003_0B00).map { $0 == (.darker, false) } == true)
        XCTAssertEqual(VolumeKey.brighter.next(from: 0.5, fine: false), 0.5625); XCTAssertEqual(VolumeKey.darker.next(from: 0.5, fine: true), 0.484375)
        XCTAssertTrue(VolumeKey.darker.isBrightness); XCTAssertFalse(VolumeKey.mute.isBrightness)
        XCTAssertEqual(VolumeKey.up.next(from: 0.5, fine: false), 0.5625); XCTAssertEqual(VolumeKey.down.next(from: 0.5, fine: false), 0.4375)
        XCTAssertEqual(VolumeKey.up.next(from: 0.51, fine: false), 0.5625); XCTAssertEqual(VolumeKey.down.next(from: 0.51, fine: false), 0.5)
        XCTAssertEqual(VolumeKey.up.next(from: 0.5, fine: true), 0.515625)
        XCTAssertEqual(VolumeKey.up.next(from: 1, fine: false), 1); XCTAssertEqual(VolumeKey.down.next(from: 0, fine: false), 0)
    }
    func testPercent() {
        XCTAssertEqual(Percent.parse("72%"), 0.72); XCTAssertEqual(Percent.parse(" 150 "), 1); XCTAssertEqual(Percent.parse("0"), 0)
        for s in ["", "abc", "-5", "7.5"] { XCTAssertNil(Percent.parse(s), s) }
    }
}
