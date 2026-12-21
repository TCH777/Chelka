import Foundation

/// One status message from a cloud session, relayed by ntfy.
public struct CloudMessage: Equatable, Sendable {
    public var id: String, date: Date, event: TaskEvent

    /// The relay is public, so nothing but a short name and a known state is accepted.
    public static func parse(_ line: String) -> CloudMessage? {
        guard let o = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
              o["event"] as? String == "message", let id = o["id"] as? String, let time = o["time"] as? Double,
              let body = o["message"] as? String,
              let m = try? JSONSerialization.jsonObject(with: Data(body.utf8)) as? [String: Any],
              let session = m["id"] as? String, (8...64).contains(session.count), session.allSatisfy(\.isHexDigit),
              let s = m["s"] as? String else { return nil }
        let states: [String: TaskState?] = ["running": .running, "working": .running, "waiting": .waiting, "done": .done, "failed": .failed, "remove": nil]
        guard let state = states[s] else { return nil }
        func text(_ k: String, _ n: Int) -> String? {
            let t = String(((m[k] as? String) ?? "").filter { !$0.isNewline }.prefix(n)).trimmingCharacters(in: .whitespaces)
            return t.isEmpty ? nil : t
        }
        let project = text("p", 60), title = text("t", 80), place = m["h"] as? String == "pc" ? "ПК" : "облако"
        let link = text("b", 100).flatMap { b in ClaudeChatRef.url(ClaudeChatRef.remote + b).map(\.absoluteString) }
        return CloudMessage(id: id, date: Date(timeIntervalSince1970: time),
                            event: TaskEvent(id: "cloud-" + session, kind: .claude, title: title ?? project ?? "Claude Code",
                                             detail: "\(title == nil ? "Claude Code" : project ?? "Claude Code") · \(place)", state: state,
                                             app: "com.anthropic.claudefordesktop", link: link, resume: s == "working"))
    }
}
