import Foundation

public enum MeetingLink {
    static let hosts = ["zoom.us", "meet.google.com", "teams.microsoft.com", "teams.live.com", "telemost.yandex.ru",
                        "telemost.360.yandex.ru", "webex.com", "whereby.com", "facetime.apple.com", "jazz.sber.ru",
                        "salutejazz.ru", "ktalk.ru", "discord.gg", "slack.com"]
    /// First https link to a known call service, so a random link in an invitation never becomes "Join".
    public static func find(in texts: [String?]) -> URL? {
        guard let det = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else { return nil }
        for t in texts.compactMap({ $0 }) {
            for m in det.matches(in: t, range: NSRange(t.startIndex..., in: t)) {
                guard let u = m.url, u.scheme == "https", let h = u.host?.lowercased() else { continue }
                if hosts.contains(where: { h == $0 || h.hasSuffix("." + $0) }) { return u }
            }
        }
        return nil
    }
}

public struct Meeting: Equatable, Sendable {
    public static let showBefore: TimeInterval = 600, showAfter: TimeInterval = 300, remindBefore: TimeInterval = 60
    public var id: String, title: String, start: Date, end: Date, link: URL?
    public init(id: String, title: String, start: Date, end: Date, link: URL?) {
        self.id = id; self.title = title; self.start = start; self.end = end; self.link = link
    }
    public func isVisible(at now: Date) -> Bool {
        now >= start - Self.showBefore && now < min(end, start + Self.showAfter)
    }
    public func when(at now: Date) -> String {
        let m = Int((start.timeIntervalSince(now) / 60).rounded(.up))
        return m > 0 ? "через \(m) мин" : "уже идёт"
    }
    public static func next(_ all: [Meeting], at now: Date) -> Meeting? {
        all.filter { $0.isVisible(at: now) }.min { ($0.start, $0.id) < ($1.start, $1.id) }
    }
}

public struct Power: Equatable, Sendable {
    public var percent: Int, plugged: Bool, charging: Bool
    public init(percent: Int, plugged: Bool, charging: Bool) { self.percent = percent; self.plugged = plugged; self.charging = charging }
}

/// Decides when the Mac's battery is worth showing.
public struct PowerTracker: Sendable {
    public static let low = 20, critical = 10, plugShownFor: TimeInterval = 8
    public private(set) var current: Power?
    private var pluggedAt: Date?
    public init() {}
    /// Returns true when the panel should open.
    public mutating func update(_ p: Power, at now: Date) -> Bool {
        defer { current = p }
        guard let old = current else { return false }
        if p.plugged {
            if !old.plugged { pluggedAt = now; return true }
            return false
        }
        pluggedAt = nil
        return [Self.low, Self.critical].contains { p.percent <= $0 && old.percent > $0 }
    }
    public func isVisible(at now: Date) -> Bool {
        guard let c = current else { return false }
        if c.plugged { return pluggedAt.map { now.timeIntervalSince($0) < Self.plugShownFor } ?? false }
        return c.percent <= Self.low
    }
}

public struct Headphones: Equatable, Sendable {
    public var name: String, detail: String
    /// From `system_profiler SPBluetoothDataType -json`.
    public static func parse(_ data: Data) -> Headphones? {
        guard let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let list = j["SPBluetoothDataType"] as? [[String: Any]] else { return nil }
        for entry in list.flatMap({ $0["device_connected"] as? [[String: Any]] ?? [] }) {
            for (name, v) in entry {
                guard let d = v as? [String: Any], (d["device_minorType"] as? String)?.hasPrefix("Head") == true else { continue }
                let parts = [("Left", "Л "), ("Right", "П "), ("Main", ""), ("Case", "кейс ")].compactMap { k, label in
                    (d["device_batteryLevel" + k] as? String).map { label + $0 }
                }
                if !parts.isEmpty { return Headphones(name: name, detail: parts.joined(separator: " · ")) }
            }
        }
        return nil
    }
}

public enum Percent {
    /// "72", "72%" and " 150 " are accepted; anything else is nil.
    public static func parse(_ s: String) -> Double? {
        let t = s.replacingOccurrences(of: "%", with: "").trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty, t.count <= 4, let n = Int(t), n >= 0 else { return nil }
        return Double(min(100, n)) / 100
    }
}

/// The volume and brightness keys as macOS reports them.
public enum VolumeKey: Int, Sendable {
    case up = 0, down = 1, brighter = 2, darker = 3, mute = 7
    public var isBrightness: Bool { self == .brighter || self == .darker }
    /// `data1` of a system key event: the key in the upper half, 0xA for pressed and 0xB for released below.
    public static func parse(_ data: Int) -> (key: VolumeKey, down: Bool)? {
        guard let k = VolumeKey(rawValue: (data >> 16) & 0xFFFF) else { return nil }
        switch (data >> 8) & 0xFF { case 0xA: return (k, true); case 0xB: return (k, false); default: return nil }
    }
    /// The same steps as in macOS: 16 for the whole range, or 64 fine ones.
    public func next(from level: Double, fine: Bool) -> Double {
        let n = fine ? 64.0 : 16.0, at = level * n
        let to = self == .up || self == .brighter ? (at + 0.01).rounded(.down) + 1 : (at - 0.01).rounded(.up) - 1
        return min(1, max(0, to / n))
    }
}
