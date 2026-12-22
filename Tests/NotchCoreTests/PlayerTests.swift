import XCTest
@testable import NotchCore

final class PlayerTests: XCTestCase {
    let t0 = Date(timeIntervalSince1970: 1000)
    func track(_ s: String) -> PlayerInfo? {
        if case .track(let t)? = PlayerMessage.parse(Data(s.utf8), now: t0) { return t }
        return nil
    }
    func testPositionUsesTimestampAndRate() {
        let p = track(#"{"title":"Песня","artist":"А","playing":true,"duration":200,"elapsed":60,"rate":2,"at":990}"#)!
        XCTAssertEqual(p.position(at: t0), 80); XCTAssertEqual(p.position(at: t0 + 900), 200)
    }
    func testPausedStandsStillThenHides() {
        let p = track(#"{"title":"Т","playing":false,"duration":200,"elapsed":60,"rate":0,"at":990}"#)!
        XCTAssertEqual(p.position(at: t0 + 50), 60); XCTAssertFalse(p.isStale(at: t0 + 599)); XCTAssertTrue(p.isStale(at: t0 + 601))
    }
    func testLiveStreamHasNoDuration() { XCTAssertNil(track(#"{"title":"Эфир","playing":true,"duration":0}"#)!.duration) }
    func testNothingImageAndJunk() {
        XCTAssertEqual(PlayerMessage.parse(Data("{}".utf8), now: t0), .nothing)
        XCTAssertEqual(PlayerMessage.parse(Data(#"{"art":"k","image":"AQI="}"#.utf8), now: t0), .image(key: "k", Data([1, 2])))
        XCTAssertNil(PlayerMessage.parse(Data("x".utf8), now: t0))
    }

    func testZeroRateMeansPaused() {
        func playing(_ extra: String) -> Bool? {
            guard case .track(let t)? = PlayerMessage.parse(Data("{\"title\":\"A\"\(extra)}".utf8), now: Date()) else { return nil }
            return t.playing
        }
        XCTAssertEqual(playing(",\"playing\":1,\"rate\":0"), false)
        XCTAssertEqual(playing(",\"playing\":1,\"rate\":1"), true)
        XCTAssertEqual(playing(",\"playing\":1"), true)
        XCTAssertEqual(playing(",\"playing\":0,\"rate\":1"), false)
    }
}
