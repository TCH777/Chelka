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
    func testPausedStandsStill() {
        let p = track(#"{"title":"Т","playing":false,"duration":200,"elapsed":60,"rate":0,"at":990}"#)!
        XCTAssertEqual(p.position(at: t0 + 50), 60); XCTAssertEqual(p.position(at: t0 + 86_400), 60)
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
    func testPageTitles() {
        for a in ["aser.pro", "video.sibnet.ru", "localhost.test:8080", "https://a.b/c"] { XCTAssertTrue(PageTitle.isAddress(a), a) }
        for a in ["Название", "26 серия", "Mr. Robot", "Кино. Группа крови", ""] { XCTAssertFalse(PageTitle.isAddress(a), a) }
        XCTAssertEqual(PageTitle.clean("«Рыцарь» 26 серия аниме смотреть онлайн"), "«Рыцарь» 26 серия")
        XCTAssertEqual(PageTitle.clean("Смотреть фильм Мстители: Эра Альтрона онлайн бесплатно в хорошем качестве"), "Мстители: Эра Альтрона")
        XCTAssertEqual(PageTitle.clean("(2) Клип - Google Chrome – Профиль"), "Клип"); XCTAssertEqual(PageTitle.clean("Смотреть онлайн"), "Смотреть онлайн")
        XCTAssertEqual(PageTitle.clean("Как смотреть на звёзды"), "Как смотреть на звёзды")
    }
}
