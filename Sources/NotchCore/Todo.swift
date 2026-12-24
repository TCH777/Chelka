import Foundation

public struct Todo: Identifiable, Equatable, Sendable {
    public var id: String, title: String, due: Date?, hasTime: Bool
    /// The Claude chat this to-do came from; it is told when the to-do is closed.
    public var chat: String?
    public init(id: String, title: String, due: Date?, hasTime: Bool, chat: String? = nil) { self.id = id; self.title = title; self.due = due; self.hasTime = hasTime; self.chat = chat }

    /// Reminders has no field for the chat, so it is a line of the reminder's own notes.
    static let mark = "Чат Claude: "
    public static func chat(in notes: String?) -> String? {
        notes?.split(separator: "\n").first { $0.hasPrefix(mark) }.map { $0.dropFirst(mark.count).trimmingCharacters(in: .whitespaces) }.flatMap { $0.isEmpty ? nil : $0 }
    }
    public static func notes(_ old: String?, chat: String? = nil, closing: String? = nil) -> String {
        var l = old.map { $0.isEmpty ? [] : [$0] } ?? []
        if let chat, Self.chat(in: old) == nil { l.append(mark + chat) }
        if let closing { l.append("Заметка: " + closing) }
        return l.joined(separator: "\n")
    }
    /// What the chat is told, word for word.
    public func closed(_ note: String, left: [String] = []) -> String {
        "Пользователь ответил через чёлку по делу из вашего плана: «\(title)». Его слова: \(note)\n"
            + "Если это решение или разрешение, которого ты ждал, начинай делать сейчас. Если он пишет, что уже всё сделал сам, просто учти это в плане. Если непонятно или нужно подтверждение, спроси его здесь, в этом чате."
            + (left.isEmpty ? "" : "\n" + Self.report(left))
    }
    public static func saved(_ titles: [String]) -> String {
        "Пользователь записал в чёлку дела из вашего плана. Сейчас отвечать не нужно.\n" + report(titles)
    }
    /// How a chat closes its to-dos here.
    static func report(_ titles: [String]) -> String {
        "В чёлке открыты:\n" + titles.map { "- \($0)" }.joined(separator: "\n")
            + "\nКогда какое-то из них будет действительно сделано, отправь через SendMessage в чат «Чёлка» отдельной строкой: Готово: и название дела слово в слово. Тогда оно закроется."
    }
    private static func plain(_ s: String) -> String { String(s.lowercased().filter { $0.isLetter || $0.isNumber }) }
    /// The to-dos the assistant means; when it repeats another chat's words, only that chat's own ones.
    public static func finished(_ d: DoneDraft, from chat: String?, in todos: [Todo]) -> Todo? {
        let name = plain(d.title)
        return name.isEmpty ? nil : todos.first { t in plain(t.title) == name && (chat == nil || t.chat?.compare(chat!, options: .caseInsensitive) == .orderedSame) }
    }
    /// The to-dos a chat reports as finished: only its own ones, named exactly.
    public static func reported(_ text: String, from chat: String, in todos: [Todo]) -> [Todo] {
        let names = Set(text.split(separator: "\n").compactMap { l -> String? in
            let s = l.drop { !$0.isLetter && !$0.isNumber }
            guard s.lowercased().hasPrefix("готово:") else { return nil }
            return plain(String(s.dropFirst(7)))
        }.filter { !$0.isEmpty })
        return todos.filter { t in t.chat?.compare(chat, options: .caseInsensitive) == .orderedSame && names.contains(plain(t.title)) }
    }
    public func isLate(at now: Date, _ c: Calendar = .current) -> Bool {
        guard let due else { return false }
        return hasTime ? due < now : due < c.startOfDay(for: now)
    }
}

/// Understands "позвонить в банк завтра в 12:30" without asking Claude.
public enum TodoText {
    static let months = ["января", "февраля", "марта", "апреля", "мая", "июня", "июля", "августа", "сентября", "октября", "ноября", "декабря"]
    static let days = ["воскресенье", "понедельник", "вторник", "среду", "четверг", "пятницу", "субботу"]

    public static func isNote(_ s: String) -> Bool { s.count > 140 || s.contains("\n") }

    public static func parse(_ text: String, at now: Date, _ c: Calendar = .current) -> (title: String, due: Date?, hasTime: Bool) {
        var s = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let whole = s
        func take(_ p: String) -> [String]? {
            guard let r = try? NSRegularExpression(pattern: "(?<![\\p{L}\\d:.])(?:\(p))(?![\\p{L}\\d:])", options: .caseInsensitive),
                  let m = r.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)), let all = Range(m.range, in: s) else { return nil }
            let g = (0..<m.numberOfRanges).map { Range(m.range(at: $0), in: s).map { s[$0].lowercased() } ?? "" }
            s.removeSubrange(all)
            return g
        }
        func done(_ d: Date?, _ time: Bool) -> (String, Date?, Bool) {
            let t = s.replacingOccurrences(of: #"\s{2,}"#, with: " ", options: .regularExpression)
                .trimmingCharacters(in: CharacterSet(charactersIn: " ,.;—-"))
            return (t.isEmpty ? whole : t, d, time)
        }
        if take("через полчаса") != nil { return done(now + 1800, true) }
        if let g = take("через (?:(\\d{1,3}) )?(минут[уы]?|мин|часа?|часов|день|дня|дней|неделю|недели|недель)") {
            let n = Int(g[1]) ?? 1
            if g[2].hasPrefix("мин") { return done(now + Double(n) * 60, true) }
            if g[2].hasPrefix("час") { return done(now + Double(n) * 3600, true) }
            return done(c.date(byAdding: .day, value: g[2].hasPrefix("нед") ? n * 7 : n, to: c.startOfDay(for: now)), false)
        }
        let today = c.startOfDay(for: now)
        var day: Date?
        if let g = take("сегодня|послезавтра|завтра") {
            day = c.date(byAdding: .day, value: ["сегодня": 0, "завтра": 1, "послезавтра": 2][g[0]] ?? 0, to: today)
        } else if let g = take("во? (\(days.joined(separator: "|")))"), let w = days.firstIndex(of: g[1]) {
            let ahead = (w + 1 - c.component(.weekday, from: now) + 7) % 7
            day = c.date(byAdding: .day, value: ahead == 0 ? 7 : ahead, to: today)
        } else if let g = take("(\\d{1,2}) (\(months.joined(separator: "|")))"), let m = months.firstIndex(of: g[2]), let n = Int(g[1]), (1...31).contains(n) {
            var p = DateComponents(year: c.component(.year, from: now), month: m + 1, day: n)
            day = c.date(from: p)
            if let d = day, d < today { p.year! += 1; day = c.date(from: p) }
        }
        var h: Int?, m = 0
        if let g = take("(?:(?:в|к) )?([01]?\\d|2[0-3]):([0-5]\\d)") { h = Int(g[1]); m = Int(g[2]) ?? 0 }
        else if let g = take("(?:в|к) (\\d|1\\d|2[0-3])(?: (?:часов|часа|час))?(?: (утра|дня|вечера|ночи))" + "|(?:в|к) (\\d|1\\d|2[0-3]) (?:часов|часа|час)"
                             + (day == nil ? "" : "|(?:в|к) (\\d|1\\d|2[0-3])") + "|(?:в|к) (\\d|1\\d|2[0-3])$") {
            h = g.dropFirst().compactMap { Int($0) }.first
            if let x = h, x < 12, g[2] == "дня" || g[2] == "вечера" { h = x + 12 }
            if h == 12, g[2] == "ночи" { h = 0 }
        } else if take("утром") != nil { h = 9 } else if take("дн[её]м") != nil { h = 14 } else if take("вечером") != nil { h = 19 }
        guard let h else { return done(day, false) }
        var d = c.date(bySettingHour: h, minute: m, second: 0, of: day ?? today)
        if day == nil, let x = d, x <= now { d = c.date(byAdding: .day, value: 1, to: x) }
        return done(d, true)
    }

    public static func when(_ due: Date, hasTime: Bool, at now: Date, _ c: Calendar = .current) -> String {
        let n = c.dateComponents([.day], from: c.startOfDay(for: now), to: c.startOfDay(for: due)).day ?? 0
        let p = c.dateComponents([.day, .month, .hour, .minute], from: due)
        let d = ["-1": "вчера", "0": "сегодня", "1": "завтра", "2": "послезавтра"]["\(n)"] ?? "\(p.day!) \(months[p.month! - 1])"
        return hasTime ? d + String(format: " %d:%02d", p.hour!, p.minute!) : d
    }
    /// The form the assistant is asked to use.
    public static func iso(_ s: String?, _ c: Calendar = .current) -> (Date, Bool)? {
        guard let s else { return nil }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX"); f.timeZone = c.timeZone
        for (p, time) in [("yyyy-MM-dd'T'HH:mm", true), ("yyyy-MM-dd", false)] {
            f.dateFormat = p
            if let d = f.date(from: s) { return (d, time) }
        }
        return nil
    }
}
