import Foundation

/// The system's "Now Playing" track, whichever app plays it.
public struct PlayerInfo: Equatable, Sendable {
    public var title: String, artist: String, art: String?
    public var duration: Double?          // nil for live streams
    public var position: Double, rate: Double, playing: Bool
    public var at: Date                   // when `position` was true
    public var received: Date
    public var app: String?, id: String?  // who plays it, and its own number for the track

    public init(title: String, artist: String, art: String?, duration: Double?, position: Double,
                rate: Double, playing: Bool, at: Date, received: Date, app: String? = nil, id: String? = nil) {
        self.title = title; self.artist = artist; self.art = art; self.duration = duration
        self.position = position; self.rate = rate; self.playing = playing; self.at = at; self.received = received; self.app = app; self.id = id
    }
    public func position(at now: Date) -> Double {
        let p = max(0, position + (playing ? now.timeIntervalSince(at) * rate : 0))
        return duration.map { min($0, p) } ?? p
    }
}

/// Names of web pages, as good as a track name.
public enum PageTitle {
    public static let browsers: Set = ["com.apple.Safari", "com.apple.SafariTechnologyPreview", "com.google.Chrome", "com.microsoft.edgemac", "org.mozilla.firefox",
                                       "company.thebrowser.Browser", "com.brave.Browser", "com.operasoftware.Opera", "ru.yandex.desktop.yandex-browser", "com.vivaldi.Vivaldi"]
    public static func isAddress(_ s: String) -> Bool {
        s.trimmingCharacters(in: .whitespaces).range(of: #"^(https?://\S+|([\p{L}\d-]+\.)+\p{L}{2,}(:\d+)?)$"#, options: .regularExpression) != nil
    }
    /// Drops what sites add for search engines and browsers for themselves.
    public static func clean(_ s: String) -> String {
        var t = s
        for p in [#"\s[-–—]\s(Google Chrome|Microsoft Edge|Mozilla Firefox|Brave|Opera|Vivaldi|Яндекс.?Браузер)(\s[-–—].*)?$"#, #"^\(\d+\)\s*"#,
                  #"^смотреть\s+((фильм|сериал|аниме|мультфильм|дорам[ау])\s+)?(?!онлайн)"#,
                  #"[\s,.|–—-]*((фильм|сериал|аниме|мультфильм|дорама)\s+)?(смотреть\s+)?онлайн(\s+бесплатно)?(\s+в\s+хорошем\s+качестве)?[\s!.]*$"#] {
            t = t.replacingOccurrences(of: p, with: "", options: [.regularExpression, .caseInsensitive])
        }
        t = t.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? s : t
    }
}

public enum PlayerMessage: Equatable, Sendable {
    case nothing, track(PlayerInfo), image(key: String, Data)

    public static func parse(_ line: Data, now: Date) -> PlayerMessage? {
        guard let j = try? JSONSerialization.jsonObject(with: line) as? [String: Any] else { return nil }
        if let s = j["image"] as? String, let k = j["art"] as? String { return Data(base64Encoded: s).map { .image(key: k, $0) } }
        guard let title = j["title"] as? String else { return .nothing }
        let d = j["duration"] as? Double, rate = j["rate"] as? Double ?? 1
        // For some seconds after a pause macOS may still say "playing"; the zero rate is already right.
        let playing = (j["playing"] as? Bool ?? false) && rate != 0
        return .track(PlayerInfo(title: title, artist: j["artist"] as? String ?? "", art: j["art"] as? String,
                                 duration: d.flatMap { $0 > 0 ? $0 : nil }, position: j["elapsed"] as? Double ?? 0,
                                 rate: rate > 0 ? rate : 1, playing: playing,
                                 at: (j["at"] as? Double).map { Date(timeIntervalSince1970: $0) } ?? now, received: now,
                                 app: j["app"] as? String, id: j["id"] as? String))
    }
}
