import Foundation

public struct TrelloCard: Identifiable, Equatable, Sendable {
    public var id: String, title: String, board: String, list: String, due: Date?, link: URL?, complete: Bool
    public init(id: String, title: String, board: String, list: String, due: Date? = nil, link: URL? = nil, complete: Bool = false) {
        self.id = id; self.title = title; self.board = board; self.list = list; self.due = due; self.link = link; self.complete = complete
    }
}
public struct TrelloBoard: Identifiable, Equatable, Sendable {
    public struct List: Identifiable, Equatable, Sendable {
        public var id: String, name: String
        public init(id: String, name: String) { self.id = id; self.name = name }
    }
    public var id: String, name: String, lists: [List]
    public init(id: String, name: String, lists: [List]) { self.id = id; self.name = name; self.lists = lists }
}

public enum TrelloAPI {
    public static let keyPage = URL(string: "https://trello.com/apps/admin")!
    /// Keys are 32 hexadecimal digits; anything else is a wrong paste.
    public static func isKey(_ s: String) -> Bool { s.count == 32 && s.allSatisfy { $0.isASCII && $0.isHexDigit } }
    public static func isToken(_ s: String) -> Bool { (32...200).contains(s.count) && s.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber) } }
    /// Trello's own page where the person allows access and copies the token.
    public static func tokenPage(_ key: String) -> URL? {
        var c = URLComponents(string: "https://trello.com/1/authorize")!
        c.queryItems = ["expiration": "never", "scope": "read,write", "response_type": "token", "name": "Чёлка", "key": key].sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }
        return c.url
    }
    /// The secrets go in a header: addresses end up in logs.
    public static func request(_ path: String, key: String, token: String, put: [String: String]? = nil, post: [String: String]? = nil) -> URLRequest? {
        guard let u = URL(string: "https://api.trello.com/1/" + path) else { return nil }
        var r = URLRequest(url: u, timeoutInterval: 20)
        r.setValue("OAuth oauth_consumer_key=\"\(key)\", oauth_token=\"\(token)\"", forHTTPHeaderField: "Authorization")
        if let body = put ?? post {
            r.httpMethod = put == nil ? "POST" : "PUT"
            r.setValue("application/json", forHTTPHeaderField: "Content-Type")
            r.httpBody = try? JSONEncoder().encode(body)
        }
        return r
    }
    static let fields = "fields=name,idBoard,idList,due,dueComplete,shortUrl,closed"
    public static let cards = "members/me/cards?filter=visible&" + fields
    public static func cards(of board: String) -> String { "boards/\(board)/cards/visible?" + fields }
    public static let boards = "members/me/boards?filter=open&fields=name&lists=open"
    /// Trello answers "invalid token" with 400 or 401.
    public static func isRefused(_ status: Int, _ body: Data) -> Bool {
        status == 401 || (status == 400 && ["invalid token", "invalid key"].contains(String(decoding: body.prefix(40), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines).lowercased()))
    }
    public static func parseCards(_ d: Data) -> [TrelloCard]? {
        guard let l = try? JSONSerialization.jsonObject(with: d) as? [[String: Any]] else { return nil }
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return l.compactMap { j in
            guard let id = j["id"] as? String, id.allSatisfy({ $0.isASCII && $0.isHexDigit }), let name = j["name"] as? String,
                  let b = j["idBoard"] as? String, let list = j["idList"] as? String, j["closed"] as? Bool != true else { return nil }
            let link = (j["shortUrl"] as? String).flatMap(URL.init).flatMap { $0.scheme == "https" && $0.host == "trello.com" ? $0 : nil }
            return TrelloCard(id: id, title: name, board: b, list: list, due: (j["due"] as? String).flatMap(f.date), link: link, complete: j["dueComplete"] as? Bool == true)
        }
    }
    public static func parseBoards(_ d: Data) -> [TrelloBoard]? {
        guard let l = try? JSONSerialization.jsonObject(with: d) as? [[String: Any]] else { return nil }
        return l.compactMap { j in
            guard let id = j["id"] as? String, id.allSatisfy({ $0.isASCII && $0.isHexDigit }), let name = j["name"] as? String else { return nil }
            let lists = (j["lists"] as? [[String: Any]] ?? []).filter { $0["closed"] as? Bool != true }
                .sorted { ($0["pos"] as? Double ?? 0) < ($1["pos"] as? Double ?? 0) }
                .compactMap { x in (x["id"] as? String).flatMap { i in (x["name"] as? String).map { TrelloBoard.List(id: i, name: $0) } } }
            return TrelloBoard(id: id, name: name, lists: lists)
        }
    }
    /// "в трелло смонтировать ролик" or "трелло: ролик" means the board; plain "Трелло изучить" is an ordinary to-do.
    public static func addressed(_ s: String) -> String? {
        guard let r = s.range(of: #"^\s*(?:(?:в|на)\s+(?:трелло|trello)(?:\s*[:,]\s*|\s+)|(?:трелло|trello)\s*:\s*)"#, options: [.regularExpression, .caseInsensitive]) else { return nil }
        return String(s[r.upperBound...])
    }
    /// A new card. Trello has no dates without a time, so such a day ends at 18:00.
    public static func card(_ title: String, list: String, due: Date?, hasTime: Bool, _ c: Calendar = .current) -> [String: String] {
        var r = ["name": String(title.prefix(1000)), "idList": list, "pos": "bottom"]
        if let due { r["due"] = ISO8601DateFormatter().string(from: hasTime ? due : c.date(bySettingHour: 18, minute: 0, second: 0, of: due) ?? due) }
        return r
    }
    static let doneNames: Set = ["готово", "сделано", "выполнено", "завершено", "закрыто", "архив", "done", "completed", "complete", "closed", "archive"]
    public static func isDone(_ list: String) -> Bool { doneNames.contains(list.lowercased().filter { $0.isLetter }) }
    /// What is still to be done: not ticked, not in a finished or hidden list; the nearest date first.
    public static func open(_ cards: [TrelloCard], _ boards: [TrelloBoard], hidden: Set<String>) -> [TrelloCard] {
        cards.filter { c in
            guard !c.complete, !hidden.contains(c.list) else { return false }
            guard let b = boards.first(where: { $0.id == c.board }) else { return true }
            guard let l = b.lists.first(where: { $0.id == c.list }) else { return false }
            return !isDone(l.name)
        }.enumerated().sorted { a, b in
            let x = a.element.due ?? .distantFuture, y = b.element.due ?? .distantFuture
            return x == y ? a.offset < b.offset : x < y
        }.map(\.element)
    }
    /// Card names are written by other people, so they reach the assistant short and on one line.
    public static func plain(_ s: String) -> String {
        String(s.filter { $0 != "<" && $0 != ">" }.split(whereSeparator: \.isWhitespace).joined(separator: " ").prefix(120))
    }
}
