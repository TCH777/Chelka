import AppKit
import NotchCore

/// A quick conversation through the Claude Code installed on this Mac. It can answer and write to the person's other chats.
@MainActor
final class ClaudeChat: ObservableObject {
    struct Message: Identifiable, Equatable {
        let id = UUID()
        var mine: Bool, text: String, images: [NSImage] = [], failed = false, tasks: [Handoff] = [], todos: [TodoDraft] = [], sent: [Sent] = [], added = true, signIn = false, closed: [Closed] = []
    }
    struct Closed: Equatable { let id: String, title: String; var undone = false }
    struct Sent: Equatable { var to: String, text: String, ok: Bool? = nil
    }
    struct Attachment: Identifiable { let id = UUID(); let image: NSImage, data: Data }

    @Published private(set) var messages: [Message] = []
    @Published private(set) var busy = false
    @Published var draft = ""
    @Published private(set) var attachments: [Attachment] = []
    var onFinish: (_ ok: Bool) -> Void = { _ in }
    private var process: Process?
    private var input: FileHandle?
    private var session: String? { didSet { if remembers, session != oldValue { UserDefaults.standard.set(session, forKey: "chat.session") } } }
    /// Off in the self-test, which must not touch the person's conversation.
    private var remembers = false
    /// Goes on with the conversation from before the restart, so that Claude's chat list does not fill up with new ones.
    func restore() {
        if let id = UserDefaults.standard.string(forKey: "chat.session") { resume(id) }
        remembers = true
    }
    private var idle: Timer?
    private var raw = ""
    private var typed = false, pictures = false, awaiting = false
    /// Replies to what the person sent may add to-dos by themselves until then; from others it takes a button.
    private var asked = Date.distantPast
    /// Messages about closed to-dos: sent word for word, one at a time.
    private struct Tell { let chat: String, text: String, shown: String, done: @MainActor (Bool) -> Void }
    private var tells: [Tell] = [], telling: Tell?
    private var lastSentTo: String?
    private var ready = false, held: [Data] = []
    var context: () -> String? = { nil }
    var onTodo: (TodoDraft) -> Void = { _ in }
    /// Closes the to-dos the assistant names. `peer` is the chat whose message it was answering, `told` those that already know.
    var onDone: (_ d: [DoneDraft], _ peer: String?, _ told: [String], _ failed: [String]) -> [Closed] = { _, _, _, _ in [] }
    /// What another chat says is not finished yet.
    var onLeft: (_ d: [DoneDraft], _ peer: String) -> Void = { _, _ in }
    var onUndo: (String) -> Bool = { _ in false }
    private var peer: String?
    func undoClosed(_ message: UUID, _ id: String) {
        guard let i = messages.firstIndex(where: { $0.id == message }), let k = messages[i].closed.firstIndex(where: { $0.id == id && !$0.undone }), onUndo(id) else { return }
        messages[i].closed[k].undone = true
    }
    private func closeDone() {
        guard telling == nil, let m = messages.last, !m.mine else { return }
        let r = Handoff.split(raw), d = r.done
        if !typed, let peer, !r.left.isEmpty { onLeft(r.left, peer) }
        guard !d.isEmpty, typed || peer != nil else { return }
        messages[messages.count - 1].closed = onDone(d, typed ? nil : peer, m.sent.filter { $0.ok == true }.map(\.to), m.sent.filter { $0.ok != true }.map(\.to))
    }
    var onSaved: ([TodoDraft]) -> Void = { _ in }
    var onPeer: (_ chat: String, _ text: String) -> Void = { _, _ in }
    /// While other chats have to-dos here, they must be able to reach this one.
    var isAwaited: () -> Bool = { false }
    func keepReady() { if isAwaited(), process == nil, !busy { _ = launch() } }
    private func save(_ t: [TodoDraft]) {
        guard !t.isEmpty else { return }
        t.forEach(onTodo)
        onSaved(t)
    }
    private(set) var chats: [(name: String, link: String)] = []
    private(set) var projects: [String: String] = [:]
    /// The self-test talks in a folder of its own, away from the person's history.
    var folder = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Chelka/chat")

    static func binary() -> URL? {
        let fm = FileManager.default, home = fm.homeDirectoryForCurrentUser
        let usual = [home.appendingPathComponent(".local/bin/claude"), URL(fileURLWithPath: "/opt/homebrew/bin/claude"),
                     URL(fileURLWithPath: "/usr/local/bin/claude")]
        if let u = usual.first(where: { fm.isExecutableFile(atPath: $0.path) }) { return u }
        // Otherwise the copy that the Claude desktop app keeps, newest first.
        let base = home.appendingPathComponent("Library/Application Support/Claude")
        func date(_ u: URL) -> Date { (try? u.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast }
        return ["claude-code", "claude-code-fixed"].flatMap { d in
            (try? fm.contentsOfDirectory(at: base.appendingPathComponent(d), includingPropertiesForKeys: nil)) ?? []
        }.map { $0.appendingPathComponent("claude.app/Contents/MacOS/claude") }
            .filter { fm.isExecutableFile(atPath: $0.path) }.max { date($0) < date($1) }
    }

    func preview(_ m: [Message]) { messages = m }   // for snapshots

    @discardableResult func attach(_ url: URL) -> Bool {
        guard attachments.count < 5, let i = NSImage(contentsOf: url), let d = Self.jpeg(i) else { return false }
        attachments.append(Attachment(image: i, data: d))
        return true
    }
    func detach(_ id: UUID) { attachments.removeAll { $0.id == id } }

    /// Claude shrinks bigger pictures anyway, so send them at that size.
    private static func jpeg(_ image: NSImage) -> Data? {
        guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        let k = min(1, 1568 / CGFloat(max(cg.width, cg.height)))
        let w = max(1, Int(CGFloat(cg.width) * k)), h = max(1, Int(CGFloat(cg.height) * k))
        guard let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        c.setFillColor(.white)
        c.fill(CGRect(x: 0, y: 0, width: w, height: h))
        c.interpolationQuality = .high
        c.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
        return c.makeImage().flatMap { NSBitmapImageRep(cgImage: $0).representation(using: .jpeg, properties: [.compressionFactor: 0.85]) }
    }

    func send() {
        var text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !busy, !text.isEmpty || !attachments.isEmpty else { return }
        messages.append(Message(mine: true, text: text, images: attachments.map(\.image)))
        if text.isEmpty { text = "Посмотри на картинку и ответь на то, что на ней спрашивают. Если вопроса нет, коротко объясни, что это." }
        let data = ChatEvent.message(text, images: attachments.map(\.data), context: context())
        draft = ""
        attachments = []
        pictures = !messages[messages.count - 1].images.isEmpty
        unanswered = data
        begin(data)
    }
    /// Tells a chat something without touching what is being typed here.
    func tell(_ chat: String, _ text: String, shown: String, done: @escaping @MainActor (Bool) -> Void) {
        tells.append(Tell(chat: chat, text: text, shown: shown, done: done))
        nextTell()
    }
    private func nextTell() {
        guard !busy, telling == nil, !tells.isEmpty else { return }
        let t = tells.removeFirst()
        telling = t
        messages.append(Message(mine: true, text: t.shown))
        pictures = false
        unanswered = nil
        begin(ChatEvent.message("Отправь через SendMessage в чат «\(t.chat)» этот текст дословно, потом одной фразой скажи, что отправлено:\n\(t.text)", images: []))
    }
    private func begin(_ data: Data) {
        typed = true
        busy = true
        raw = ""
        messages.append(Message(mine: false, text: ""))
        idle?.invalidate()
        if process == nil, !launch() { finish(error: "Не нашёл Claude Code на этом Mac"); return }
        if ready, !linked { connect() }   // perhaps there is internet by now
        if ready { write(data) } else { held.append(data) }
    }
    private let writer = DispatchQueue(label: "chat.input", qos: .userInitiated)
    private func write(_ d: Data) {
        nonisolated(unsafe) let pipe = input
        writer.async { try? pipe?.write(contentsOf: d) }
    }
    private var linked = false, retry: Timer?
    /// Right after the Mac starts there may be no internet yet, so a refused link is asked for again.
    private func connect() {
        guard let p = process else { return }
        ready = false
        write(ChatEvent.connect(name: "Чёлка"))
        // Without the internet or a suitable plan the chat still answers, it just sees this Mac only.
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak self, weak p] in
            MainActor.assumeIsolated { if let self, self.process === p, !self.ready { self.release() } }
        }
    }
    private func setLinked(_ on: Bool, wait: TimeInterval = 15) {
        if on != linked { NSLog("Chelka chat link %@", on ? "up" : "lost") }
        linked = on
        if on { retry?.invalidate(); retry = nil; return }
        guard retry?.isValid != true else { return }
        retry = Timer.scheduledTimer(withTimeInterval: wait, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.process != nil, !self.linked else { return }
                self.retry = nil
                if !self.busy { self.connect() }
                self.setLinked(false, wait: min(wait * 2, 300))
            }
        }
    }
    private func release() {
        ready = true
        held.forEach(write)
        held = []
    }
    /// Sends a drafted task through the same conversation, so that the reply comes back here.
    func relay(_ text: String, to name: String) {
        guard !busy else { return }
        draft = "Отправь в чат «\(name)»: \(text)"
        attachments = []
        send()
    }

    func stop() {
        guard busy else { return }
        quit()
        finish(error: messages.last?.text.isEmpty == true ? "Остановлено" : nil)
    }
    @Published private(set) var signingIn = false
    private var unanswered: Data?
    /// Opens Claude's own sign-in page in the browser; the person signs in there, then the question is asked again.
    func signIn() {
        guard !signingIn, let bin = Self.binary() else { return }
        let p = Process()
        p.executableURL = bin
        p.arguments = ["auth", "login"]
        p.environment = ["HOME": NSHomeDirectory(), "USER": NSUserName(), "PATH": "/usr/bin:/bin:/usr/sbin:/sbin"]
        p.standardInput = Pipe()   // it also accepts a code here, so keep the pipe open while it waits
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        p.terminationHandler = { [weak self] p in
            let ok = p.terminationStatus == 0
            Task { @MainActor in self?.signedIn(ok) }
        }
        guard (try? p.run()) != nil else { return }
        signingIn = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 600) { if p.isRunning { p.terminate() } }
    }
    private func signedIn(_ ok: Bool) {
        signingIn = false
        guard ok, !busy else { return }
        quit()   // a running copy still has the old login
        guard let i = messages.indices.last, messages[i].signIn else { return }
        messages[i].signIn = false
        messages[i].failed = false
        messages[i].text = "Вход выполнен"
        if let d = unanswered { begin(d) }
    }
    func addTodos(_ id: UUID) {
        guard let i = messages.firstIndex(where: { $0.id == id && !$0.added }) else { return }
        messages[i].added = true
        save(messages[i].todos)
    }
    func reset() { asked = .distantPast; lastSentTo = nil; quit(); told(false); session = nil; messages = []; busy = false; attachments = [] }
    func quit() {
        process?.terminationHandler = nil
        process?.terminate()
        process = nil
        input = nil
        held = []
        awaiting = false
    }

    private func launch() -> Bool {
        guard let bin = Self.binary() else { return false }
        let dir = folder
        // Claude Code deletes old conversations; then start a new one instead of failing.
        if let id = session, !FileManager.default.fileExists(atPath: transcripts.appendingPathComponent(id + ".jsonl").path) { session = nil }
        projects = findProjects()
        chats = findChats()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let p = Process(), out = Pipe(), inp = Pipe()
        p.executableURL = bin
        p.currentDirectoryURL = dir
        p.environment = ["HOME": NSHomeDirectory(), "USER": NSUserName(), "PATH": "/usr/bin:/bin:/usr/sbin:/sbin"]
        p.arguments = ["-p", "--verbose", "--input-format", "stream-json", "--output-format", "stream-json",
                       "--include-partial-messages", "--replay-user-messages", "--tools", "ListAgents,SendMessage", "--allowedTools", "ListAgents",
                       "--permission-prompt-tool", "stdio", "-n", "Чёлка",
                       "--settings", #"{"crossSessionInbound":"accept","permissions":{"ask":["SendMessage"]}}"#, "--setting-sources", "", "--strict-mcp-config",
                       "--disable-slash-commands", "--model", "sonnet", "--effort", "low", "--system-prompt",
                       Assistant.prompt(projects: Array(projects.keys), chats: chats.map(\.name))]
            + (session.map { ["--resume", $0] } ?? [])
        p.standardInput = inp
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        let buffer = LineBuffer()
        out.fileHandleForReading.readabilityHandler = { [weak self, weak p] h in
            let d = h.availableData
            if d.isEmpty { h.readabilityHandler = nil; return }
            let events = buffer.add(d).compactMap { ChatEvent.parse($0) }
            if !events.isEmpty { Task { @MainActor in if let self, self.process === p { events.forEach(self.handle) } } }
        }
        p.terminationHandler = { [weak self] p in
            Task { @MainActor in
                guard let self, self.process === p else { return }
                self.process = nil
                self.input = nil
                if self.busy { self.finish(error: "Claude не ответил. Попробуйте ещё раз") }
            }
        }
        guard (try? p.run()) != nil else { return false }
        process = p
        input = inp.fileHandleForWriting
        retry?.invalidate()
        retry = nil
        linked = false
        connect()
        setLinked(false)
        return true
    }

    /// Another chat has written. The turn is its own from the first moment: something typed before the reply starts
    /// would otherwise get that reply, and its right to send messages would go to the other chat's text.
    private func incoming() {
        typed = false; pictures = false; awaiting = false
        busy = true
        raw = ""
        idle?.invalidate()
        let m = Message(mine: false, text: "")
        messages.append(m)
        DispatchQueue.main.asyncAfter(deadline: .now() + 60) { [weak self] in
            MainActor.assumeIsolated { if let self, self.busy, !self.typed, self.messages.last == m { self.dropEmpty() } }
        }
    }
    /// Nothing was said about the other chat's message.
    private func dropEmpty() {
        finish(error: nil, quiet: true)
        messages.removeLast()
    }
    private func handle(_ e: ChatEvent) {
        if case .delta = e, !busy { incoming() }
        switch e {
        case .ready(let on): setLinked(on); if !ready { release() }; return
        case .link(let on): setLinked(on); return
        case .peer(let name, let text): if !busy { incoming() }; peer = name; onPeer(name, text); return
        case .ask(let id, let tool, let data):
            var data = data, no = ChatEvent.refusal(tool: tool, typed: busy && typed, pictures: pictures)
            if no == nil, let t = telling {
                if let d = ChatEvent.exact(data, chat: t.chat, text: t.text) { data = d } else { no = "Отправлять можно только в чат «\(t.chat)»." }
            }
            write(ChatEvent.answer(id, input: data, refusal: no))
            if no == nil, let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let to = j["to"] as? String, let text = j["message"] as? String {
                messages[messages.count - 1].sent.append(Sent(to: ChatEvent.name(to), text: text))
            }
            return
        default: break
        }
        guard busy || e.isSession else { return }
        switch e {
        case .part: if !raw.isEmpty, !raw.hasSuffix("\n") { raw += "\n" }
        case .sent(let ok):
            if let i = messages.last?.sent.firstIndex(where: { $0.ok == nil }) { messages[messages.count - 1].sent[i].ok = ok; if ok { lastSentTo = messages[messages.count - 1].sent[i].to }; awaiting = awaiting || ok; if ok { asked = Date() + 10800 } }
        case .ready, .link, .ask, .peer: break
        case .session(let s): session = s
        case .delta(let t): raw += t; show(raw)
        case .done(let t) where !typed && raw.isEmpty && t.isEmpty && messages.last?.sent.isEmpty == true: dropEmpty()
        case .done(let t): show(raw.isEmpty ? t : raw); if typed || Date() < asked { save(messages.last?.todos ?? []) } else if messages.last?.todos.isEmpty == false { messages[messages.count - 1].added = false }; if raw.isEmpty { raw = t }; closeDone(); finish(error: nil)
        case .failed(let why): finish(error: "Не получилось: " + why, signIn: why == ClaudeError.signIn)
        }
    }
    private func show(_ answer: String) {
        let r = Handoff.split(answer)
        messages[messages.count - 1].text = r.text
        messages[messages.count - 1].tasks = r.tasks
        // A plan that another chat has sent belongs to that chat, even if the assistant forgot to say so.
        messages[messages.count - 1].todos = r.todos.map { var t = $0; if t.chat == nil, !typed { t.chat = lastSentTo }; return t }
    }

    /// Folders where Claude Code has already worked on this Mac.
    var added = UserDefaults.standard.stringArray(forKey: "projects") ?? []
    /// Asks for a project folder and remembers it for the assistant.
    func addProject(_ done: @escaping @MainActor (String?) -> Void) {
        let p = NSOpenPanel()
        p.canChooseDirectories = true
        p.canChooseFiles = false
        p.message = "Папка проекта, куда ассистент сможет передавать задачи"
        p.prompt = "Выбрать"
        NSApp.activate(ignoringOtherApps: true)
        p.begin { [weak self] r in
            MainActor.assumeIsolated {
                guard let self, r == .OK, let path = p.url?.path else { done(nil); return }
                if !self.added.contains(path) { self.added.append(path); UserDefaults.standard.set(self.added, forKey: "projects") }
                if !self.busy { self.quit() }   // the next question starts with the new list
                self.projects = self.findProjects()
                done(path)
            }
        }
    }
    private func findProjects() -> [String: String] {
        let fm = FileManager.default, home = fm.homeDirectoryForCurrentUser
        func json(_ u: URL) -> [String: Any]? { (try? Data(contentsOf: u)).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } }
        func list(_ u: URL) -> [URL] { (try? fm.contentsOfDirectory(at: u, includingPropertiesForKeys: nil)) ?? [] }
        let sessions = home.appendingPathComponent("Library/Application Support/Claude/claude-code-sessions")
        var paths = added + ((json(home.appendingPathComponent(".claude.json"))?["projects"] as? [String: Any]).map { Array($0.keys) } ?? [])
        paths += list(sessions).flatMap(list).flatMap(list).filter { $0.pathExtension == "json" }.compactMap { json($0)?["cwd"] as? String }
        return Assistant.projects(paths.filter { p in
            // An unreadable folder (no permission yet) is not a missing one: keep it.
            var s = stat()
            return stat(p, &s) == 0 || errno != ENOENT
        }, home: home.path)
    }
    /// Chats added by link first: they are on other computers, where this Mac cannot see them.
    func findChats() -> [(name: String, link: String)] {
        let fm = FileManager.default
        func list(_ u: URL) -> [URL] { (try? fm.contentsOfDirectory(at: u, includingPropertiesForKeys: nil)) ?? [] }
        let base = fm.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Claude/claude-code-sessions")
        let local = list(base).flatMap(list).flatMap(list).filter { $0.pathExtension == "json" }.compactMap { u -> (Double, String, String)? in
            guard let j = (try? Data(contentsOf: u)).flatMap({ try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }), j["isArchived"] as? Bool != true,
                  let id = j["sessionId"] as? String, let t = j["title"] as? String, !t.isEmpty, let l = ClaudeChatRef.link(in: id) else { return nil }
            return (j["lastActivityAt"] as? Double ?? 0, String(t.prefix(80)), l)
        }.sorted { $0.0 > $1.0 }.prefix(20)
        var seen = Set<String>()
        return (addedChats.sorted { $0.key < $1.key }.map { ($0.key, $0.value) } + metChats.compactMap { $0.count == 2 ? ($0[1], $0[0]) : nil } + local.map { ($0.1, $0.2) }).filter { seen.insert($0.0).inserted }
    }
    /// Chats on connected computers, newest first: [link, title].
    private var metChats = UserDefaults.standard.array(forKey: "chats.met") as? [[String]] ?? []
    func meet(_ link: String, _ title: String) {
        guard metChats.first != [link, title] else { return }
        metChats = Array(([[link, title]] + metChats.filter { $0.first != link }).prefix(15))
        UserDefaults.standard.set(metChats, forKey: "chats.met")
        chats = findChats()
    }
    func link(titled t: String) -> String? { addedChats.first { $0.key.caseInsensitiveCompare(t) == .orderedSame }?.value ?? metChats.first { $0.last == t }?.first }
    private(set) var addedChats = UserDefaults.standard.dictionary(forKey: "chats") as? [String: String] ?? [:]
    func addChat(_ done: @escaping @MainActor (String?) -> Void) {
        let a = NSAlert(), name = NSTextField(frame: NSRect(x: 0, y: 32, width: 340, height: 24)), link = NSTextField(frame: NSRect(x: 0, y: 0, width: 340, height: 24))
        a.messageText = "Добавить чат"
        a.informativeText = "Откройте чат на claude.ai/code в браузере и скопируйте адрес страницы."
        name.placeholderString = "Название, например Мой сайт"
        link.placeholderString = "https://claude.ai/code/session_…"
        if let s = NSPasteboard.general.string(forType: .string), ClaudeChatRef.link(in: s) != nil { link.stringValue = s }
        let box = NSView(frame: NSRect(x: 0, y: 0, width: 340, height: 58))
        box.addSubview(name); box.addSubview(link)
        a.accessoryView = box
        a.addButton(withTitle: "Добавить"); a.addButton(withTitle: "Отмена")
        a.window.initialFirstResponder = name
        NSApp.activate(ignoringOtherApps: true)
        while a.runModal() == .alertFirstButtonReturn {
            let n = name.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            if !n.isEmpty, let l = ClaudeChatRef.link(in: link.stringValue) {
                addedChats[n] = l
                UserDefaults.standard.set(addedChats, forKey: "chats")
                if !busy { quit() }
                chats = findChats()
                done(l)
                return
            }
            a.informativeText = "Нужны название и ссылка вида claude.ai/code/session_…"
        }
        done(nil)
    }
    func chatLink(of h: Handoff) -> String? { h.chat.flatMap { n in chats.first { $0.name.compare(n, options: .caseInsensitive) == .orderedSame }?.link } }
    func path(of h: Handoff) -> String? { h.project.flatMap { projects[$0] } }

    struct Past { let id: String, title: String, date: Date }
    private var transcripts: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude/projects").appendingPathComponent(Transcript.folder(for: folder.path))
    }
    func history() -> [Past] {
        let files = (try? FileManager.default.contentsOfDirectory(at: transcripts, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        return files.filter { $0.pathExtension == "jsonl" }
            .map { ($0, (try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast) }
            .sorted { $0.1 > $1.1 }.prefix(12).compactMap { u, date in
                guard let d = try? Data(contentsOf: u), let m = Transcript.messages(d).first(where: \.mine) else { return nil }
                let t = m.text.split(separator: "\n").first.map(String.init) ?? "Картинка"
                return Past(id: u.deletingPathExtension().lastPathComponent, title: t.count > 48 ? t.prefix(48) + "…" : t, date: date)
            }
    }
    func resume(_ id: String) {
        guard !busy, let d = try? Data(contentsOf: transcripts.appendingPathComponent(id + ".jsonl")) else { return }
        reset()
        projects = findProjects()
        chats = findChats()
        session = id
        messages = Transcript.messages(d).map { m in
            let r = m.mine ? (text: m.text, tasks: [], todos: [], done: [], left: []) : Handoff.split(m.text)
            return Message(mine: m.mine, text: r.text, images: m.images.compactMap { NSImage(data: $0) }, tasks: r.tasks, todos: r.todos)
        }
    }

    private func told(_ ok: Bool) { let t = telling; telling = nil; t?.done(ok) }
    private func finish(error: String?, signIn: Bool = false, quiet: Bool = false) {
        busy = false
        told(messages.last?.sent.contains { $0.ok == true } == true)
        defer { DispatchQueue.main.async { MainActor.assumeIsolated { self.nextTell() } } }
        if let error, !messages.isEmpty {
            let i = messages.count - 1
            messages[i].text += (messages[i].text.isEmpty ? "" : "\n") + error
            messages[i].failed = true
            messages[i].signIn = signIn
        }
        if !quiet { onFinish(error == nil) }
        // The process takes memory; the conversation continues later by its session id. A reply only reaches a live one.
        idle = Timer.scheduledTimer(withTimeInterval: awaiting ? 10800 : 600, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { if let self, !self.busy, !self.isAwaited() { self.quit() } }
        }
    }
}

private extension ChatEvent { var isSession: Bool { if case .session = self { true } else { false } } }

enum Screenshot {
    /// macOS ties the permission to the app's signature: one given to an older signature looks switched on but no longer works,
    /// so Chelka's own record is cleared before asking again. Runs only when the person presses the message about it.
    static func askAccess() {
        guard !CGPreflightScreenCaptureAccess() else { return }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/tccutil")
        p.arguments = ["reset", "ScreenCapture", "local.chelka"]
        p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
        p.terminationHandler = { _ in DispatchQueue.main.async { _ = CGRequestScreenCaptureAccess() } }
        if (try? p.run()) == nil { _ = CGRequestScreenCaptureAccess() }
    }
    /// The system's own area picker. Returns nil when cancelled.
    static func take(_ done: @escaping @MainActor @Sendable (URL?, _ denied: Bool) -> Void) {
        guard CGPreflightScreenCaptureAccess() else { Task { @MainActor in done(nil, true) }; return }
        let dir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Chelka/Скриншоты")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd HH.mm.ss"
        let u = dir.appendingPathComponent("Снимок \(f.string(from: Date())).png")
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        p.arguments = ["-i", "-x", u.path]
        let err = Pipe()
        p.standardError = err
        p.terminationHandler = { _ in
            let ok = FileManager.default.fileExists(atPath: u.path)
            let why = String(decoding: err.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            Task { @MainActor in done(ok ? u : nil, !ok && why.contains("could not create image")) }
        }
        if (try? p.run()) == nil { Task { @MainActor in done(nil, false) } }
    }
}
