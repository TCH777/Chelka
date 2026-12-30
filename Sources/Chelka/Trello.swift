import AppKit
import NotchCore
import Security
import SwiftUI

/// Cards of Trello boards that are assigned to the person, and all cards of the boards they pick. The boards are shared, so nothing moves without an explicit choice of the list.
@MainActor
final class Trello: ObservableObject {
    struct Access: Codable, Equatable { var key: String, token: String }
    @Published private(set) var cards: [TrelloCard] = []
    @Published private(set) var boards: [TrelloBoard] = []
    @Published private(set) var problem: String?
    @Published private(set) var busy: Set<String> = []
    /// Just moved: where it was, so that it can be put back.
    @Published private(set) var moved: [String: TrelloCard] = [:]
    @Published fileprivate(set) var access: Access?
    var onNew: (TrelloCard, _ board: String) -> Void = { _, _ in }
    /// Someone has put the card back, for example after looking at the result.
    var onReturned: (TrelloCard, _ from: String, _ to: String) -> Void = { _, _, _ in }
    var onProblem: (String) -> Void = { _ in }
    var fetch: (URLRequest) async throws -> (Data, Int)
    /// Off in checks: no Keychain, no settings.
    var remembers = true
    private var all: [TrelloCard] = [], known: [String: String]?, hidden: Set<String> = []
    /// Boards whose every card is shown: on a person's own board nobody bothers to assign them.
    private(set) var whole: Set<String> = []
    private var timer: Timer?, loading = false, changes = 0, boardsRead = Date.distantPast

    init() {
        let s = URLSession(configuration: .ephemeral)
        fetch = { let (d, r) = try await s.data(for: $0); return (d, (r as? HTTPURLResponse)?.statusCode ?? 0) }
    }
    func start() {
        guard let a = Self.stored() else { return }
        known = UserDefaults.standard.dictionary(forKey: "trello.seen") as? [String: String]
        hidden = Set(UserDefaults.standard.stringArray(forKey: "trello.hidden") ?? [])
        whole = Set(UserDefaults.standard.stringArray(forKey: "trello.whole") ?? [])
        begin(a)
    }
    private func begin(_ a: Access) {
        access = a
        problem = nil
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.refresh() } }
        refresh()
    }
    func refresh() { Task { await load() } }

    enum Failure: Error { case refused, status(Int), format }
    private func call(_ path: String, _ a: Access, put: [String: String]? = nil, post: [String: String]? = nil) async throws -> Data {
        guard let r = TrelloAPI.request(path, key: a.key, token: a.token, put: put, post: post) else { throw Failure.format }
        let (d, code) = try await fetch(r)
        if TrelloAPI.isRefused(code, d) { throw Failure.refused }
        guard (200..<300).contains(code) else { throw Failure.status(code) }
        return d
    }
    func load() async {
        guard let a = access, !loading else { return }
        loading = true
        defer { loading = false }
        let before = changes
        do {
            guard var found = TrelloAPI.parseCards(try await call(TrelloAPI.cards, a)) else { throw Failure.format }
            for b in whole.sorted() {
                do {
                    guard let more = TrelloAPI.parseCards(try await call(TrelloAPI.cards(of: b), a)) else { throw Failure.format }
                    let seen = Set(found.map(\.id))
                    found += more.filter { !seen.contains($0.id) }
                } catch Failure.status(let s) where s == 404 || s == 403 { continue }   // the board is gone or closed to the person
            }
            // Names of boards and lists change rarely; an unknown list means they have.
            let lists = Set(boards.flatMap(\.lists).map(\.id))
            if Date().timeIntervalSince(boardsRead) > 600 || (Date().timeIntervalSince(boardsRead) > 50 && found.contains { !lists.contains($0.list) }) {
                guard let b = TrelloAPI.parseBoards(try await call(TrelloAPI.boards, a)) else { throw Failure.format }
                boards = b
                boardsRead = Date()
            }
            guard access == a, before == changes else { return }   // something was moved meanwhile, so this is old news
            all = found
            problem = nil
            show()
            announce()
        } catch { if access == a { fail(error) } }
    }
    private func fail(_ e: Error) {
        switch e {
        case Failure.refused:
            problem = "Trello не пускает, подключите заново"
            timer?.invalidate()
        case Failure.status(429): problem = "Trello просит подождать"
        case is URLError: problem = "Нет связи с Trello"
        default: problem = "Trello сейчас не отвечает"
        }
        NSLog("Chelka Trello: %@", String(describing: type(of: e)))
    }
    private func show() {
        let l = TrelloAPI.open(all, boards, hidden: hidden)
        // A card just moved to a finished list stays a moment, so that it can be put back.
        let kept = all.filter { c in moved[c.id] != nil && !l.contains { $0.id == c.id } }
        cards = kept + l
    }
    private func announce() {
        let seen = Dictionary(all.map { ($0.id, $0.list) }) { a, _ in a }
        defer { remember(seen) }
        guard let known else { return }   // the first look is not news
        for c in cards {
            guard let old = known[c.id] else { onNew(c, name(c).board); continue }
            let l = boards.first { $0.id == c.board }?.lists ?? []
            if let from = l.firstIndex(where: { $0.id == old }), let to = l.firstIndex(where: { $0.id == c.list }), to < from { onReturned(c, l[from].name, l[to].name) }
        }
    }
    private func remember(_ seen: [String: String]?) {
        known = seen
        if remembers { UserDefaults.standard.set(seen, forKey: "trello.seen") }
    }
    func name(_ c: TrelloCard) -> (board: String, list: String) {
        let b = boards.first { $0.id == c.board }
        return (b?.name ?? "", b?.lists.first { $0.id == c.list }?.name ?? "")
    }
    /// Where the person may put a card. Finished ones are accepted by whoever runs the board, so that list is not offered.
    func lists(_ c: TrelloCard) -> [TrelloBoard.List] { (boards.first { $0.id == c.board }?.lists ?? []).filter { !TrelloAPI.isDone($0.name) } }

    func move(_ c: TrelloCard, to list: String) async {
        guard let a = access, c.list != list, !busy.contains(c.id) else { return }
        busy.insert(c.id)
        defer { busy.remove(c.id) }
        let back = moved[c.id] != nil
        do {
            _ = try await call("cards/\(c.id)", a, put: ["idList": list])
            changes += 1
            problem = nil
            if let i = all.firstIndex(where: { $0.id == c.id }) { all[i].list = list }
            if var k = known { k[c.id] = list; remember(k) }   // one's own move is not news
            moved[c.id] = back ? nil : c
            show()
            guard !back else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 8) { [weak self] in
                MainActor.assumeIsolated { if let self, self.moved[c.id] == c { self.moved[c.id] = nil; self.show() } }
            }
        } catch {
            fail(error)
            if case Failure.refused = error { return }
            problem = "Не перенеслось: " + c.title
        }
    }
    /// The board the line being typed goes to; off again after each card, because the team sees them.
    @Published var target: String?
    var targets: [TrelloBoard] { boards.filter { whole.contains($0.id) && first($0) != nil }.sorted { $0.name < $1.name } }
    func first(_ b: TrelloBoard) -> TrelloBoard.List? { b.lists.first { !TrelloAPI.isDone($0.name) && !hidden.contains($0.id) } }
    /// Where this text goes, or nil for an ordinary to-do.
    func destination(_ text: String) -> TrelloBoard? {
        targets.first { $0.id == target } ?? (TrelloAPI.addressed(text) == nil ? nil : targets.first)
    }
    func add(_ title: String, due: Date?, hasTime: Bool, to b: TrelloBoard) async -> Bool {
        guard let a = access, let l = first(b) else { return false }
        do {
            let d = try await call("cards", a, post: TrelloAPI.card(title, list: l.id, due: due, hasTime: hasTime))
            changes += 1
            problem = nil
            if let c = TrelloAPI.parseCards(Data("[".utf8) + d + Data("]".utf8))?.first, !all.contains(where: { $0.id == c.id }) {
                all.append(c)
                if var k = known { k[c.id] = c.list; remember(k) }   // one's own card is not news
                show()
            }
            return true
        } catch {
            fail(error)
            if case Failure.refused = error { return false }
            problem = error is URLError ? "Нет связи: проверьте доску, прежде чем повторить" : "Не добавилось"
            return false
        }
    }
    func undo(_ c: TrelloCard) { if let old = moved[c.id], let now = all.first(where: { $0.id == c.id }) { Task { await move(now, to: old.list) } } }
    /// The cards already on the board are not news.
    func setWhole(_ ids: Set<String>) {
        whole = ids
        target = nil
        known = nil
        changes += 1
        if remembers { UserDefaults.standard.set(Array(ids), forKey: "trello.whole") }
        Task { while loading { try? await Task.sleep(for: .milliseconds(100)) }; await load() }
    }
    func pickBoards() {
        let list = boards.prefix(12)
        guard !list.isEmpty else { return }
        let a = NSAlert(), box = NSStackView()
        a.messageText = "С каких досок показывать все карточки?"
        a.informativeText = "С остальных досок в чёлку попадут только карточки, где вы назначены участником."
        box.orientation = .vertical
        box.alignment = .leading
        let checks = list.map { b in
            let c = NSButton(checkboxWithTitle: String(b.name.prefix(50)), target: nil, action: nil)
            c.state = whole.contains(b.id) || (boards.count == 1 && whole.isEmpty) ? .on : .off
            box.addArrangedSubview(c)
            return (b.id, c)
        }
        box.frame = NSRect(origin: .zero, size: box.fittingSize)
        a.accessoryView = box
        a.addButton(withTitle: "Готово"); a.addButton(withTitle: "Отмена")
        guard Self.run(a) == .alertFirstButtonReturn else { return }
        setWhole(Set(checks.filter { $0.1.state == .on }.map(\.0)))
    }
    func hide(_ list: String) {
        hidden.insert(list)
        if remembers { UserDefaults.standard.set(Array(hidden), forKey: "trello.hidden") }
        show()
    }
    var hides: Bool { !hidden.isEmpty }
    func showAll() { hidden = []; if remembers { UserDefaults.standard.removeObject(forKey: "trello.hidden") }; show() }
    func preview(_ c: [TrelloCard], _ b: [TrelloBoard]) { whole = Set(b.map(\.id)); target = b.first?.id; remembers = false; loading = true; access = Access(key: "", token: ""); boards = b; boardsRead = Date(); all = c; show() }

    // MARK: Connecting

    private static let item: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "local.chelka.trello", kSecAttrAccount as String: "trello"]
    private static func stored() -> Access? {
        var r: CFTypeRef?
        guard SecItemCopyMatching(item.merging([kSecReturnData as String: true]) { $1 } as CFDictionary, &r) == errSecSuccess, let d = r as? Data else { return nil }
        return try? JSONDecoder().decode(Access.self, from: d)
    }
    private static func store(_ a: Access) -> Bool {
        guard let d = try? JSONEncoder().encode(a) else { return false }
        SecItemDelete(item as CFDictionary)
        return SecItemAdd(item.merging([kSecValueData as String: d, kSecAttrLabel as String: "Чёлка: Trello"]) { $1 } as CFDictionary, nil) == errSecSuccess
    }
    func disconnect() {
        let a = NSAlert()
        a.messageText = "Отключить Trello?"
        a.informativeText = "Карточки исчезнут из чёлки, ключ и токен удалятся с этого Mac. На досках ничего не изменится."
        a.addButton(withTitle: "Отключить"); a.addButton(withTitle: "Отмена")
        guard Self.run(a) == .alertFirstButtonReturn else { return }
        SecItemDelete(Self.item as CFDictionary)
        forget()
        for k in ["trello.known", "trello.seen", "trello.hidden", "trello.whole"] { UserDefaults.standard.removeObject(forKey: k) }
    }
    private func forget() {
        timer?.invalidate(); timer = nil
        access = nil; all = []; cards = []; boards = []; moved = [:]; target = nil; problem = nil; known = nil; hidden = []; whole = []; boardsRead = .distantPast
    }
    /// The browser comes to the front in between, so the window has to stay above it.
    private static func run(_ a: NSAlert) -> NSApplication.ModalResponse {
        a.window.level = .floating
        NSApp.activate(ignoringOtherApps: true)
        return a.runModal()
    }
    private static func ask(_ title: String, _ text: String, _ field: NSTextField, _ buttons: [String]) -> NSApplication.ModalResponse {
        let a = NSAlert()
        a.messageText = title
        a.informativeText = text
        field.frame = NSRect(x: 0, y: 0, width: 340, height: 24)
        a.accessoryView = field
        buttons.forEach { a.addButton(withTitle: $0) }
        a.window.initialFirstResponder = field
        return run(a)
    }
    private static func pasted(_ f: NSTextField) -> String { f.stringValue.trimmingCharacters(in: .whitespacesAndNewlines) }
    func connect(_ note: String? = nil, key old: String = "") {
        let f = NSTextField()
        f.placeholderString = "Ключ (API Key), 32 знака"
        f.stringValue = old
        var text = note ?? "На странице Trello создайте улучшение (Power-Up) с любым названием, откройте в нём Trello Auth и нажмите Generate a new API Key. Скопируйте ключ сюда. Если страница пишет, что вы не участник рабочего пространства, создайте своё: на trello.com кнопка «Создать»."
        var key = ""
        while key.isEmpty {
            switch Self.ask("Подключить Trello: шаг 1 из 2", text, f, ["Дальше", "Открыть страницу", "Отмена"]) {
            case .alertFirstButtonReturn:
                if TrelloAPI.isKey(Self.pasted(f)) { key = Self.pasted(f) } else { text = "Это не похоже на ключ: в нём 32 знака, цифры и буквы от a до f. Поле Secret не нужно." }
            case .alertSecondButtonReturn: NSWorkspace.shared.open(TrelloAPI.keyPage)
            default: return
            }
        }
        if let u = TrelloAPI.tokenPage(key) { NSWorkspace.shared.open(u) }
        let t = NSSecureTextField()
        t.placeholderString = "Токен"
        text = "В браузере открылась страница Trello. Нажмите «Разрешить» внизу и скопируйте сюда токен, который появится. Он хранится только в «Связке ключей» этого Mac."
        while true {
            guard Self.ask("Подключить Trello: шаг 2 из 2", text, t, ["Подключить", "Отмена"]) == .alertFirstButtonReturn else { return }
            if TrelloAPI.isToken(Self.pasted(t)) { break }
            text = "Это не похоже на токен. Скопируйте со страницы Trello длинную строку целиком, без пробелов."
        }
        let a = Access(key: key, token: Self.pasted(t))
        Task {
            do {
                _ = try await call("members/me?fields=username", a)
                forget()
                if !Self.store(a) { onProblem("Токен не сохранился в «Связке ключей», после перезапуска подключите заново") }
                begin(a)
                for _ in 0..<100 where boards.isEmpty && problem == nil { try? await Task.sleep(for: .milliseconds(100)) }
                pickBoards()
            } catch Failure.refused { connect("Trello не принял ключ или токен. Проверьте ключ и попробуйте ещё раз.", key: key) }
            catch { connect("Нет связи с Trello. Попробуйте ещё раз.", key: key) }
        }
    }
}

struct TrelloCards: View {
    @ObservedObject var model: NotchModel
    @ObservedObject var trello: Trello
    var body: some View {
        if trello.access != nil {
            HStack(spacing: 6) {
                Text("Trello").foregroundStyle(.secondary)
                Spacer(minLength: 6)
                if let p = trello.problem { Text(p).foregroundStyle(.orange).lineLimit(1) }
                else if trello.cards.isEmpty { Text("Задач нет").foregroundStyle(.secondary) }
            }.font(.system(size: 12)).padding(.leading, 34).padding(.top, 8).padding(.bottom, 2)
            ForEach(trello.cards) { row($0) }
        }
    }
    private func row(_ c: TrelloCard) -> some View {
        let n = trello.name(c), old = trello.moved[c.id], busy = trello.busy.contains(c.id)
        return HStack(alignment: .top, spacing: 8) {
            Button { AppMenu.showMoves(c, trello) } label: {
                Image(systemName: old != nil ? "checkmark.circle.fill" : "circle").font(.system(size: 16)).foregroundStyle(old != nil ? .green : .secondary)
                    .frame(width: 26, height: 30).contentShape(Rectangle())
            }.buttonStyle(.plain).disabled(busy || old != nil).help("Перенести в другой список").accessibilityLabel("Перенести \(c.title)")
            Button { if let u = c.link { model.onClose(); NSWorkspace.shared.open(u) } } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text(c.title).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                    Text(busy ? "Переносится…" : old != nil ? "Перенесено в «\(n.list)»" : [n.board, n.list].filter { !$0.isEmpty }.joined(separator: " · "))
                        .font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1)
                }.padding(.vertical, 7).contentShape(Rectangle())
            }.buttonStyle(.plain).help("Открыть в Trello")
            Spacer(minLength: 6)
            if old != nil { Button("Вернуть") { trello.undo(c) }.font(.system(size: 12)).padding(.top, 2).disabled(busy) }
            else if let d = c.due {
                Text(TodoText.when(d, hasTime: true, at: model.now)).font(.system(size: 12)).monospacedDigit()
                    .foregroundStyle(d < model.now ? .orange : .secondary).fixedSize().padding(.top, 8).padding(.trailing, 6)
            }
        }.frame(minHeight: 32).contentShape(Rectangle())
    }
}

extension Trello {
    static func check() -> Never {
        let t = Trello(), key = String(repeating: "a", count: 32)
        var asked: [String] = [], extra = "", answer = 200, list = "e1", news: [String] = [], posted: [String: String] = [:]
        t.remembers = false
        t.fetch = { r in
            let u = r.url!.absoluteString
            asked.append((r.httpMethod ?? "GET") + " " + u)
            guard r.value(forHTTPHeaderField: "Authorization") == "OAuth oauth_consumer_key=\"\(key)\", oauth_token=\"tok\"", !u.contains("tok"), !u.contains(key) else { return (Data("invalid key".utf8), 401) }
            if answer != 200 { return (Data((answer == 400 ? "invalid token\n" : "x").utf8), answer) }
            if r.httpMethod == "PUT" { list = (try? JSONDecoder().decode([String: String].self, from: r.httpBody ?? Data()))?["idList"] ?? "?"; return (Data("{}".utf8), 200) }
            if r.httpMethod == "POST" { posted = (try? JSONDecoder().decode([String: String].self, from: r.httpBody ?? Data())) ?? [:]; return (Data(#"{"id":"cc","name":"Тест","idBoard":"b1","idList":"e1"}"#.utf8), 200) }
            if u.contains("/boards/b1/cards") { return (Data(#"[{"id":"c1","name":"Ролик","idBoard":"b1","idList":"e1"},{"id":"c9","name":"Без участника","idBoard":"b1","idList":"e1"}]"#.utf8), 200) }
            if u.contains("/boards") { return (Data(#"[{"id":"b1","name":"Контент","lists":[{"id":"e2","name":"Готово","pos":3},{"id":"e3","name":"Проверка","pos":2},{"id":"e1","name":"Сделать","pos":1}]}]"#.utf8), 200) }
            return (Data(#"[{"id":"c1","name":"Ролик","idBoard":"b1","idList":"\#(list)","due":null,"dueComplete":false,"shortUrl":"https://trello.com/c/x"}\#(extra)]"#.utf8), 200)
        }
        t.onReturned = { c, a, b in news.append("\(c.title): \(a) → \(b)") }
        t.onNew = { c, b in news.append(c.title + "|" + b) }
        var bad = 0
        func ok(_ s: String, _ v: Bool) { print(v ? "ok  " : "FAIL", s); if !v { bad += 1 } }
        Task { @MainActor in
            t.access = Access(key: key, token: "tok")
            await t.load()
            ok("cards with names", t.cards.map(\.title) == ["Ролик"] && t.name(t.cards[0]) == ("Контент", "Сделать"))
            ok("first look is not news", news.isEmpty)
            ok("lists in the board's order, without the finished one", t.cards.first.map(t.lists)?.map(\.name) == ["Сделать", "Проверка"])
            extra = #",{"id":"c2","name":"Обложка","idBoard":"b1","idList":"e1"}"#
            await t.load(); await t.load()
            ok("new card is announced once: \(news)", news == ["Обложка|Контент"])
            ok("boards are not asked every time", asked.filter { $0.contains("/boards") }.count == 1)
            list = "e3"; await t.load()
            ok("moving on is not news", news.count == 1)
            list = "e1"; await t.load(); await t.load()
            ok("card put back is announced once: \(news.last ?? "-")", news.count == 2 && news.last == "Ролик: Проверка → Сделать")
            await t.move(t.cards.first { $0.id == "c1" }!, to: "e2")
            ok("moved to the chosen list, one change", list == "e2" && asked.filter { $0.hasPrefix("PUT") } == ["PUT https://api.trello.com/1/cards/c1"])
            ok("still shown to be put back", t.cards.contains { $0.id == "c1" } && t.moved["c1"]?.list == "e1")
            t.undo(t.cards.first { $0.id == "c1" }!)
            try? await Task.sleep(for: .milliseconds(300))
            await t.load()
            ok("put back, own moves are not news", list == "e1" && t.moved.isEmpty && news.count == 2)
            await t.move(t.cards.first { $0.id == "c1" }!, to: "e2")
            try? await Task.sleep(for: .seconds(8.5))
            ok("then it leaves the list", t.cards.map(\.id) == ["c2"])
            answer = 500
            await t.move(t.cards[0], to: "e2")
            ok("failed move changes nothing: \(t.problem ?? "-")", t.cards.map(\.list) == ["e1"] && t.problem != nil && t.moved.isEmpty)
            answer = 200; await t.load(); ok("recovers", t.problem == nil)
            t.hide("e1"); ok("hidden list", t.cards.isEmpty)
            t.showAll(); news = []
            ok("no board picked, nowhere to add", t.destination("в трелло тест") == nil)
            t.setWhole(["b1"])
            try? await Task.sleep(for: .milliseconds(500))
            ok("whole board adds unassigned cards, once each, quietly", t.cards.map(\.id).sorted() == ["c2", "c9"] && news.isEmpty)
            ok("plain text stays a to-do", t.destination("Купить кабель") == nil)
            let b = t.destination("в трелло тест")!
            let added = await t.add("Тест", due: nil, hasTime: false, to: b)
            ok("card is created in the first list and shown", added && asked.last == "POST https://api.trello.com/1/cards" && posted["idList"] == "e1" && posted["name"] == "Тест" && t.cards.contains { $0.id == "cc" } && news.isEmpty)
            answer = 500
            let failed = await t.add("Ещё", due: nil, hasTime: false, to: b)
            ok("failed card is reported", !failed && t.problem == "Не добавилось")
            answer = 400; await t.load()
            ok("revoked token: \(t.problem ?? "-")", t.problem?.contains("заново") == true)
            print("failed", bad)
            exit(bad == 0 ? 0 : 1)
        }
        RunLoop.main.run()
        exit(2)
    }
}
