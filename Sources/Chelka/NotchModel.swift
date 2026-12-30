import AppKit
import Combine
import NotchCore

@MainActor
final class NotchModel: ObservableObject {
    enum Level { case volume, brightness }
    enum Section { case timer, mirror, note, chat, keys }
    static let width: CGFloat = 440, rowHeight: CGFloat = 46, maxRows = 5
    @Published var isOpen = false { didSet { if !isOpen { section = nil; endLevelEdit(commit: true); endTimeEdit(commit: true) } else if !oldValue { opened() } } }
    @Published var notchSize = CGSize(width: 185, height: 32)
    @Published var section: Section? {
        didSet {
            guard section != oldValue else { return }
            if oldValue == .mirror { mirror.stop() }
            if oldValue == .timer { endTimeEdit(commit: true) }
            if oldValue == .note { saveNote() }
            if oldValue == .keys { shortcuts.cancel() }
            if section == .mirror { mirror.start() }
            if section == .chat { store.remove("chat"); tasks = store.items }
            onResize()
            onKeyboard(needsKeyboard)
        }
    }
    /// The level whose number is being typed.
    @Published private(set) var editing: Level? { didSet { if editing != oldValue { onKeyboard(needsKeyboard) } } }
    @Published var levelDraft = ""
    /// The timer's time while it is being typed.
    @Published var timeDraft: String? { didSet { if (timeDraft == nil) != (oldValue == nil) { onKeyboard(needsKeyboard) } } }
    func beginTimeEdit() { timeDraft = Countdown.text(timerMinutes * 60) }
    func endTimeEdit(commit: Bool) {
        guard let d = timeDraft else { return }
        if commit, let m = TimerScale.parse(d) { timerMinutes = m }
        timeDraft = nil
    }
    @Published var note = UserDefaults.standard.string(forKey: "note") ?? "" {
        didSet { UserDefaults.standard.set(note, forKey: "note") }
    }
    @Published private(set) var meeting: Meeting? { didSet { onResize() } }
    @Published private(set) var power: Power? { didSet { onResize() } }
    @Published private(set) var headphones: Headphones? { didSet { onResize() } }
    enum NoteStatus { case idle, saving, saved, failed }
    @Published private(set) var noteStatus = NoteStatus.idle
    private let notes = NotesSync()
    var savesNotes = true
    private var savedNote = UserDefaults.standard.string(forKey: "notes.sent") ?? "" {
        didSet { UserDefaults.standard.set(savedNote, forKey: "notes.sent") }
    }
    /// Saves on leaving the field. An emptied field means the next text is a new note.
    func saveNote(startNew: Bool = false) {
        guard savesNotes else { return }
        let text = note
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            if !savedNote.isEmpty { savedNote = ""; notes.forget() }
            noteStatus = .idle
            return
        }
        guard text != savedNote || startNew else { return }
        noteStatus = .saving
        notes.save(text, startNew: startNew) { [weak self] ok in
            guard let self else { return }
            self.noteStatus = ok ? .saved : .failed
            guard ok else { return }
            self.savedNote = startNew ? "" : text
            if startNew, self.note == text { self.note = "" }
        }
    }
    let chat = ClaudeChat()
    let todos = Todos()
    let trello = Trello()
    private var trelloWatch: AnyCancellable?
    var todoHeight: CGFloat { trello.cards.isEmpty ? todos.listHeight : 280 }
    private var todosWatch: AnyCancellable?, chatReady: AnyCancellable?
    let shortcuts = Shortcuts()
    private var chatWatch: AnyCancellable?
    @Published var timerMinutes = 25.0
    var overRuler = false, rulerFrame = CGRect.zero
    var rulerScroll: ((_ delta: Double, _ smooth: Bool) -> Void)?
    var onClose: () -> Void = {}
    var onOpen: () -> Void = {}
    private let calendar = CalendarWatcher()
    private let cloud = CloudWatcher()
    private var powerTracker = PowerTracker()
    private var reminded: Set<String> = []
    private var headphonesRead = Date.distantPast
    var onKeyboard: (Bool) -> Void = { _ in }
    var needsKeyboard: Bool { section == .note || section == .chat || section == .keys || editing != nil || timeDraft != nil }
    /// The panel ignores the cursor leaving while these are open; a click outside closes it.
    var holdsOpen: Bool { section == .mirror || needsKeyboard }
    @Published private(set) var tasks: [TaskItem] = [] { didSet { onResize() } }
    @Published private(set) var timer: Countdown? { didSet { onResize() } }
    @Published private(set) var now = Date()
    @Published private(set) var track: PlayerInfo? { didSet { if (track == nil) != (oldValue == nil) { onResize() } } }
    @Published private(set) var artwork: NSImage?
    @Published private(set) var volume: Double? { didSet { if (volume == nil) != (oldValue == nil) { onResize() } } }
    @Published private(set) var brightness: Double? { didSet { if (brightness == nil) != (oldValue == nil) { onResize() } } }
    let mirror = Mirror()
    static let playerHeight: CGFloat = 84
    let player = PlayerController()
    private var store = TaskStore()
    var onResize: () -> Void = {}
    var onAnnounce: () -> Void = {}

    private var extras: Int { [timer != nil, meeting != nil, power != nil, headphones != nil].filter { $0 }.count }
    var shownTasks: Int { min(tasks.count, Self.maxRows - extras) }
    var tasksOverflow: Bool { tasks.count > shownTasks }
    var rows: Int { extras + shownTasks }
    var isEmpty: Bool { rows == 0 && track == nil && section == nil }
    private var chatHeight: CGFloat { section == .chat && !chat.messages.isEmpty ? Self.chatSpace : 0 }
    static let chatSpace: CGFloat = 280
    var sectionHeight: CGFloat { Self.height(section) + (section == .note ? todoHeight - 128 : 0) }
    static func height(_ s: Section?) -> CGFloat {
        switch s { case nil: 0; case .timer: 114; case .chat: 0; case .keys: 126; case .mirror: 236; case .note: 292 }
    }
    var active: TaskItem? { tasks.first { $0.state == .waiting || $0.state == .running } }
    /// What the closed notch shows. The icon always belongs to the text beside it.
    enum Wing { case level(Level, Double), waiting(TaskItem), timer(Countdown), task(TaskItem), music }
    var wingContent: Wing? {
        if let flashing, let v = value(flashing) { return .level(flashing, v) }
        if let a = active, a.state == .waiting { return .waiting(a) }
        if let timer { return .timer(timer) }
        if let a = active { return .task(a) }
        return track?.playing == true ? .music : nil
    }
    @Published private(set) var flashing: Level?
    private func value(_ l: Level) -> Double? { l == .volume ? volume : brightness }
    /// Room under the camera cutout for the level line: at the cutout's own height it is hidden.
    var chin: CGFloat { flashing.flatMap(value) != nil ? 18 : 0 }
    func preview(_ l: Level, _ v: Double) { if l == .volume { volume = v } else { brightness = v }; flashing = l }   // for snapshots
    private var flashEnd: Timer?
    private func volumeChanged() {
        let v = Volume.get()
        defer { volume = v }
        guard let v, let old = volume, abs(v - old) > 0.001 else { return }
        flash(.volume)
    }
    /// Brightness shows only on a key press: macOS keeps adjusting it to the light in the room.
    /// A key press shows the level even when it is already at the end.
    private func flash(_ l: Level) {
        flashing = l
        flashEnd?.invalidate()
        flashEnd = Timer.scheduledTimer(withTimeInterval: 1.6, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.flashing = nil }
        }
    }
    var wing: CGFloat { flashing != nil ? 64 : active != nil || timer != nil ? 56 : track?.playing == true ? 40 : 0 }
    var panelSize: CGSize {
        CGSize(width: Self.width,
               height: notchSize.height + 6 + CGFloat(isEmpty ? 1 : rows) * Self.rowHeight
                   + (track == nil ? 0 : Self.playerHeight) + sectionHeight + chatHeight + 44 + (volume == nil ? 0 : 34) + (brightness == nil ? 0 : 34) + 50)
    }

    func startPlayer() {
        player.onChange = { [weak self] in self?.show($0, $1) }
        player.start()
    }
    func show(_ t: PlayerInfo?, _ image: NSImage?) { now = Date(); track = t; artwork = image }
    func seek(_ seconds: Double) {
        guard track != nil else { return }
        track?.position = seconds
        track?.at = Date()
        now = Date()
        player.seek(seconds)
    }
    private var loud = 0.25
    /// The second press brings back the same level.
    func toggleMute() {
        guard let level = Volume.level(), let now = Volume.get() else { return }
        if now > 0 {
            loud = now
            if !Volume.toggleMute() { Volume.set(0) }
        } else {
            Volume.set(level > 0 ? level : loud)
        }
        volume = Volume.get()
    }
    func setVolume(_ v: Double) { volume = v; Volume.set(v) }
    func setBrightness(_ v: Double) { let b = max(Brightness.floor, v); brightness = b; Brightness.set(b) }
    private func opened() { now = Date(); volume = Volume.get(); brightness = Brightness.get(); readHeadphones() }

    /// The panel hides for the picker, then comes back with the picture ready to ask about.
    func screenshot() {
        guard !shooting else { return }
        shooting = true
        onClose()
        Screenshot.take { [weak self] u, denied in
            self?.shooting = false
            guard let self else { return }
            if denied {
                self.apply(TaskEvent(id: "screen", kind: .command, title: "Снимок не сделан", detail: nil, state: .failed, note: "нажмите, чтобы разрешить запись экрана"))
            }
            guard let u else { return }
            self.askAbout([u])
            try? FileManager.default.removeItem(at: u)   // the chat keeps its own copy
        }
    }
    @discardableResult func askAbout(_ files: [URL]) -> Bool {
        guard files.map({ chat.attach($0) }).contains(true) else { return false }
        onOpen()
        section = .chat
        return true
    }
    private var answered: Set<String> = []   // to-dos the last message named itself
    private func todoLeft(_ t: Todo, _ what: String) {
        todos.setAnswer(t.id, .left(what))
        apply(TaskEvent(id: "todo-\(t.id)", kind: .command, title: t.title, detail: "Не закончено", state: .waiting))
    }
    private func startChat() {
        chatWatch = chat.$messages.map(\.isEmpty).removeDuplicates().receive(on: RunLoop.main).sink { [weak self] _ in self?.onResize() }
        chat.context = { [weak self] in self.map { m in Assistant.context(m.tasks.filter { $0.kind.isAgent }, todos: m.todos.items, trello: m.trello.cards.map { ($0, m.trello.name($0).list) }, at: Date()) } }
        chat.onTodo = { [weak self] t in
            let due = TodoText.iso(t.due)
            self?.todos.add(t.title, due: due?.0, hasTime: due?.1 ?? false, chat: t.chat)
        }
        chat.onSaved = { [weak self] list in
            for (name, l) in Dictionary(grouping: list.filter { $0.chat != nil }, by: { $0.chat! }) {
                self?.chat.tell(name, Todo.saved(l.map(\.title)), shown: "Дела записаны. Попросил «\(name)» сообщать, когда они сделаны") { _ in }
            }
        }
        chat.onPeer = { [weak self] name, text in
            guard let self else { return }
            self.answered = []
            for (t, what) in Todo.unfinished(text, from: name, in: self.todos.items.filter(self.todos.canHear)) {
                self.answered.insert(t.id)
                self.todoLeft(t, what)
            }
            for t in Todo.reported(text, from: name, in: self.todos.items) where !self.todos.done.contains(t.id) {
                self.todos.finish(t)
                self.apply(TaskEvent(id: "todo-\(t.id)", kind: .command, title: t.title, detail: "Дело закрыл чат «\(name)»", state: .done))
            }
        }
        chat.onDone = { [weak self] list, peer, told, failed in
            guard let self else { return [] }
            func has(_ l: [String], _ c: String) -> Bool { l.contains { $0.compare(c, options: .caseInsensitive) == .orderedSame } }
            return list.compactMap { d in
                guard let t = Todo.finished(d, from: peer, in: self.todos.items.filter(self.todos.isOpen)) else { return nil }
                let note = d.note ?? "сделано"
                if let c = t.chat, peer == nil, !has(told, c) {
                    if d.force { self.todos.close(t, note: note) }
                    else if !has(failed, c) { self.todos.reply(t, note: note) }
                    return d.force ? .init(id: t.id, title: t.title) : nil
                }
                if t.chat != nil, peer == nil, !d.force { self.todos.setAnswer(t.id, .waiting); return nil }   // told; now it is the chat's turn
                return self.todos.finish(t, note: note) ? .init(id: t.id, title: t.title) : nil
            }
        }
        chat.onLeft = { [weak self] list, peer in
            guard let self else { return }
            for d in list {
                guard let t = Todo.finished(d, from: peer, in: self.todos.items.filter(self.todos.isOpen)), !self.answered.contains(t.id) else { continue }
                self.todoLeft(t, d.note ?? "ещё не закончено")
            }
        }
        chat.onUndo = { [weak self] id in self?.todos.reopen(id) == true }
        chat.isAwaited = { [weak self] in self?.todos.items.contains { $0.chat != nil } == true }
        chatReady = todos.$items.map { $0.contains { $0.chat != nil } }.removeDuplicates().filter { $0 }
            .merge(with: Timer.publish(every: 60, on: .main, in: .common).autoconnect().map { _ in true })
            .receive(on: RunLoop.main).sink { [weak self] _ in self?.chat.keepReady() }
        todos.onReply = { [weak self] t, note, done in
            guard let self, let name = t.chat else { return }
            self.apply(TaskEvent(id: "todo-\(t.id)", kind: .command, title: t.title, state: nil))
            self.chat.tell(name, t.replied(note, left: self.todos.open(of: name, except: t.id)), shown: "Ответ по делу: \(t.title)\n\(note)", done: done)
        }
        todos.onClosed = { [weak self] t, note in
            guard let self, let name = t.chat else { return }
            self.apply(TaskEvent(id: "todo-\(t.id)", kind: .command, title: t.title, state: nil))
            self.chat.tell(name, t.closed(note, left: self.todos.open(of: name, except: t.id)), shown: "Закрыто: \(t.title)" + (note.isEmpty ? "" : "\nЗаметка: \(note)")) { [weak self] ok in
                if !ok { self?.apply(TaskEvent(id: "todo-\(t.id)", kind: .command, title: t.title, detail: "Дело закрыто", state: .failed, note: "чат об этом не узнал")) }
            }
        }
        todosWatch = todos.$items.receive(on: RunLoop.main).map { [weak self] _ in self?.todos.listHeight ?? 0 }.removeDuplicates()
            .sink { [weak self] _ in self?.objectWillChange.send(); self?.onResize() }
        trelloWatch = trello.$cards.map(\.isEmpty).removeDuplicates().receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.objectWillChange.send(); self?.onResize() }
        trello.onNew = { [weak self] c, board in
            self?.apply(TaskEvent(id: "trello-\(c.id)", kind: .command, title: c.title, detail: ["Новая задача в Trello", board].filter { !$0.isEmpty }.joined(separator: " · "), state: .waiting))
        }
        trello.onReturned = { [weak self] c, from, to in
            self?.apply(TaskEvent(id: "trello-\(c.id)", kind: .command, title: c.title, detail: "Вернули из \(from) в \(to)", state: .waiting))
        }
        trello.onProblem = { [weak self] why in self?.apply(TaskEvent(id: "trello", kind: .command, title: "Trello", detail: nil, state: .failed, note: why)) }
        todos.start()
        chat.onFinish = { [weak self] ok in
            guard let self, !(self.isOpen && self.section == .chat) else { return }
            let q = self.chat.messages.last { $0.mine }?.text ?? ""
            self.apply(TaskEvent(id: "chat", kind: .command, title: q.isEmpty ? "Вопрос по картинке" : q,
                                 detail: "Ответ Claude", state: ok ? .done : .failed))
        }
    }

    func toggle(_ s: Section) { section = section == s ? nil : s }
    func startWatchers() {
        volume = Volume.get()
        calendar.start()
        Volume.watch { [weak self] in self?.volumeChanged() }
        VolumeKeys.shared.onPress = { [weak self] l in
            if l == .volume { self?.volume = Volume.get() } else { self?.brightness = Brightness.get() }
            self?.flash(l)
        }
        startChat()
        cloud.start { [weak self] in self?.apply($0.event, at: $0.date) }
    }
    func beginEdit(_ l: Level) {
        endLevelEdit(commit: true)
        levelDraft = String(Int(((value(l) ?? 0) * 100).rounded()))
        editing = l
    }
    func endLevelEdit(commit: Bool) {
        guard let l = editing else { return }
        editing = nil
        if commit, let v = Percent.parse(levelDraft) { if l == .volume { setVolume(v) } else { setBrightness(v) } }
    }

    private func readHeadphones() {
        guard Date().timeIntervalSince(headphonesRead) > 60 else { return }
        headphonesRead = Date()
        HeadphonesReader.read { [weak self] in if self?.headphones != $0 { self?.headphones = $0 } }
    }
    private var hiddenMeetings: Set<String> = []
    /// Only leaves the notch: the calendar itself is never changed.
    func hideMeeting() {
        if let m = meeting { hiddenMeetings.insert(m.id) }
        demo = nil
        meeting = nil
    }
    private var demo: Meeting?
    private var shooting = false
    /// A made-up meeting goes through the same path as a real one, including opening the panel.
    func showDemoMeeting() {
        let t = Date()
        demo = Meeting(id: "demo-\(t.timeIntervalSince1970)", title: "Созвон с командой (пример)", start: t + 55, end: t + 70, link: URL(string: "https://meet.google.com"))
        checkStatus(t)
    }
    func chooseFolder(_ h: Handoff) {
        AppMenu.showTargets(chat) { [weak self] link, folder, add in
            guard let self else { return }
            if let link { if let n = self.chat.findChats().first(where: { $0.link == link })?.name { self.chat.relay(h.task, to: n) } else { self.sendToChat(h, link) } }
            if let folder { self.openHandoff(h, in: folder) }
            guard let add else { return }
            self.onClose()
            if add == "chat" { self.chat.addChat { if let l = $0 { self.sendToChat(h, l) } } }
            else { self.chat.addProject { if let p = $0 { self.openHandoff(h, in: p) } } }
        }
    }
    func openHandoff(_ h: Handoff) {
        if let l = chat.chatLink(of: h) { sendToChat(h, l) } else { openHandoff(h, in: chat.path(of: h)) }
    }
    /// Claude has no link that fills in an existing chat's message, so the text goes through the clipboard.
    private func sendToChat(_ h: Handoff, _ link: String) {
        guard let u = ClaudeChatRef.url(link) else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(h.task, forType: .string)
        onClose()
        NSWorkspace.shared.open(u)
    }
    func addTodo() {
        let text = todos.draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        if let b = trello.destination(text) {
            let p = TodoText.parse(TrelloAPI.addressed(text) ?? text, at: Date()), chosen = trello.target
            guard !p.title.isEmpty else { return }
            todos.draft = ""
            trello.target = nil
            Task {
                guard await !trello.add(p.title, due: p.due, hasTime: p.hasTime, to: b), todos.draft.isEmpty else { return }
                todos.draft = text   // nothing typed is lost
                trello.target = chosen
            }
            return
        }
        if TodoText.isNote(text) { note += (note.isEmpty ? "" : "\n") + text }
        else { let p = TodoText.parse(text, at: Date()); todos.add(p.title, due: p.due, hasTime: p.hasTime) }
        todos.draft = ""
    }
    /// Puts the to-do into the chat unsent, so that a project or details can be added.
    func handTodo(_ t: Todo) {
        chat.draft = "Подготовь задачу для Claude Code: \(t.title)"
        section = .chat
    }
    func openSettings(_ pane: String) {
        onClose()
        if let u = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)") { NSWorkspace.shared.open(u) }
    }
    private func openHandoff(_ h: Handoff, in folder: String?) {
        guard let u = h.link(folder: folder) else { return }
        onClose()
        NSWorkspace.shared.open(u)
    }
    private func checkStatus(_ d: Date) {
        if demo?.isVisible(at: d) == false { demo = nil }
        let m = demo ?? calendar.current(at: d, except: hiddenMeetings)
        if m != meeting { meeting = m }
        if let m, m.start.timeIntervalSince(d) <= Meeting.remindBefore, reminded.insert(m.id).inserted { onAnnounce() }
        guard let p = Battery.read() else { return }
        let notable = powerTracker.update(p, at: d)
        let shown = powerTracker.isVisible(at: d) ? p : nil
        if shown != power { power = shown }
        if notable { onAnnounce() }
    }

    func apply(_ e: TaskEvent, at date: Date? = nil) {
        var e = e
        if e.state != nil, Agent.allCases.contains(where: { $0.kind == e.kind && Connections.hidden($0) }) { return }
        if e.id.hasPrefix("cloud-"), e.state != nil {
            if let l = e.link { chat.meet(l, e.title) } else { e.link = chat.link(titled: e.title) }
        }
        if e.kind == .codex { store.remove("codex-setup") }
        now = Date()
        let at = date ?? now
        // Messages missed while the Mac slept update the list without opening the panel.
        let notable = store.apply(e, at: at) && now.timeIntervalSince(at) < 60
        store.expire(at: now)
        tasks = store.items
        if notable { onAnnounce() }
    }
    func connect(_ a: Agent, _ on: Bool) {
        do { try Connections.set(a, on) } catch {
            apply(TaskEvent(id: "connect", kind: .command, title: "Не удалось изменить настройки", detail: a.file, state: .failed, note: "файл не изменён"))
            return
        }
        for t in store.items where t.kind == a.kind || (a == .codex && t.id == "codex-setup") { store.remove(t.id) }
        tasks = store.items
        if a == .codex, on {
            apply(TaskEvent(id: "codex-setup", kind: .command, title: "Разрешите Chelka в ChatGPT", detail: "Настройки → Hooks", state: .waiting, app: a.bundleID))
        }
    }
    func dismiss(_ id: String) { store.remove(id); tasks = store.items }

    func tick() {
        let d = Date()
        guard Int(d.timeIntervalSince1970) != Int(now.timeIntervalSince1970) else { return }
        checkStatus(d)
        store.expire(at: d)
        if store.items != tasks { tasks = store.items }
        for t in todos.nowDue(at: d) {
            NSSound(named: "Glass")?.play()
            apply(TaskEvent(id: "todo-" + t.id, kind: .timer, title: t.title, detail: "Дело", state: .done))
        }
        if let t = timer, t.left(at: d) <= 0 {
            timer = nil
            NSSound(named: "Glass")?.play()
            apply(TaskEvent(id: "timer", kind: .timer, title: "Время вышло", detail: "Таймер", state: .done))
        }
        if isOpen || wing > 0 { now = d }
        if isOpen {
            if NSEvent.pressedMouseButtons == 0 { volume = Volume.get(); brightness = Brightness.get() }
        }
    }
    func startTimer(_ minutes: Double) {
        now = Date()
        timer = Countdown(minutes: minutes, at: now)
        section = nil
    }
    func toggleTimer() { now = Date(); timer?.toggle(at: now) }
    func stopTimer() { timer = nil }

    func open(_ t: TaskItem) {
        if t.id == "chat" { section = .chat; return }
        if t.id.hasPrefix("todo-") { section = .note; return }
        if t.id.hasPrefix("trello-") { dismiss(t.id); section = .note; return }
        if t.id == "screen" { dismiss(t.id); onClose(); Screenshot.askAccess(); return }
        if let u = t.link.flatMap(ChatLink.url) {
            onClose()
            NSWorkspace.shared.open(u)
            return
        }
        guard let id = t.app, let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else { return }
        onClose()
        NSWorkspace.shared.openApplication(at: url, configuration: .init())
    }
}
