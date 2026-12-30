import AppKit
import EventKit
import NotchCore
import SwiftUI

/// To-dos live in Apple's Reminders, so they also reach the iPhone through iCloud.
@MainActor
final class Todos: ObservableObject {
    @Published private(set) var items: [Todo] = []
    @Published private(set) var done: Set<String> = []   // just ticked, still visible so that it can be undone
    @Published private(set) var problem: String?
    @Published var draft = ""
    /// The open form of a to-do from a chat: reply and wait for the chat, or close at once.
    @Published private(set) var closing: String?
    @Published var closeNote = ""
    @Published private(set) var sending: Set<String> = []
    @Published private(set) var unsent: [String: String] = [:]   // id: the note that did not reach the chat
    var onReply: (Todo, String, @escaping @MainActor (Bool) -> Void) -> Void = { _, _, done in done(false) }
    var onClosed: (Todo, String) -> Void = { _, _ in }
    /// Self-test and snapshots never touch the real Reminders.
    var inMemory = false { didSet { items = [] } }
    private let store = EKEventStore()
    private var announced: Set<String> = []
    private var watching = false
    private var allowed: Bool { EKEventStore.authorizationStatus(for: .reminder) == .fullAccess }

    /// More room once there are many to-dos or long ones.
    var listHeight: CGFloat { items.count > 4 || items.contains { $0.title.count > 40 || $0.chat != nil } ? 280 : 128 }

    func start() { if allowed { watch(); reload() } }
    func preview(_ t: [Todo]) { inMemory = true; items = t }

    /// Asks for access the first time it is needed.
    func ready(_ then: @escaping @MainActor () -> Void) {
        if inMemory { then(); return }
        if allowed { problem = nil; watch(); then(); return }
        store.requestFullAccessToReminders { ok, _ in
            Task { @MainActor in
                self.problem = ok ? nil : "Нет доступа к «Напоминаниям»"
                if ok { self.watch(); then() }
            }
        }
    }
    private func watch() {
        guard !watching else { return }
        watching = true
        NotificationCenter.default.addObserver(forName: .EKEventStoreChanged, object: store, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.reload() }
        }
    }
    func reload() {
        guard !inMemory, allowed else { return }
        let p = store.predicateForIncompleteReminders(withDueDateStarting: nil, ending: nil, calendars: nil)
        store.fetchReminders(matching: p) { found in
            let list = (found ?? []).map { r -> (Todo, Date) in
                let d = r.dueDateComponents.flatMap { Calendar.current.date(from: $0) }
                return (Todo(id: r.calendarItemIdentifier, title: r.title ?? "", due: d, hasTime: r.dueDateComponents?.hour != nil, chat: Todo.chat(in: r.notes), answer: Todo.answer(in: r.notes)), r.creationDate ?? .distantPast)
            }.sorted { a, b in
                switch (a.0.due, b.0.due) {
                case let (x?, y?): x < y
                case (_?, nil): true
                case (nil, _?): false
                default: a.1 > b.1
                }
            }.map(\.0)
            Task { @MainActor in
                let kept = self.items.filter { t in self.done.contains(t.id) && !list.contains { $0.id == t.id } }
                self.items = kept + list
            }
        }
    }

    func add(_ title: String, due: Date?, hasTime: Bool, chat: String? = nil) {
        ready { [self] in
            if inMemory { items.insert(Todo(id: UUID().uuidString, title: title, due: due, hasTime: hasTime, chat: chat), at: 0); return }
            let r = EKReminder(eventStore: store)
            r.title = title
            if let chat { r.notes = Todo.notes(nil, chat: chat) }
            r.calendar = store.defaultCalendarForNewReminders()
            if let due {
                r.dueDateComponents = Calendar.current.dateComponents(hasTime ? [.year, .month, .day, .hour, .minute] : [.year, .month, .day], from: due)
                if hasTime { r.addAlarm(EKAlarm(absoluteDate: due)) }
            }
            do { try store.save(r, commit: true); problem = nil }
            catch {
                problem = "Не удалось сохранить: \(title)"
                NSLog("Chelka reminder: %@", error.localizedDescription)
            }
            reload()
        }
    }
    /// Ties a to-do that is already in Reminders to a chat.
    func link(_ t: Todo, to chat: String) -> Bool {
        guard let r = store.calendarItem(withIdentifier: t.id) as? EKReminder else { return false }
        r.notes = Todo.notes(r.notes, chat: chat)
        return (try? store.save(r, commit: true)) != nil
    }
    func tick(_ t: Todo) {
        guard removing[t.id] == nil else { return }
        if t.chat == nil { toggle(t); return }
        guard !done.contains(t.id), !sending.contains(t.id) else { return }   // the chat has been told already
        if closing == t.id { cancelClosing(); return }
        closing = t.id
        closeNote = unsent[t.id] ?? ""
    }
    func cancelClosing() { closing = nil; closeNote = "" }
    private var typedNote: String { closeNote.trimmingCharacters(in: .whitespacesAndNewlines) }
    /// Closing needs a word for the chat, unless the two have already talked about it.
    func canClose(_ t: Todo) -> Bool { !typedNote.isEmpty || t.answer != nil }
    func reply(_ t: Todo) {
        let note = typedNote
        guard closing == t.id, !note.isEmpty, isOpen(t) else { return }
        cancelClosing()
        reply(t, note: note)
    }
    func close(_ t: Todo) {
        let note = typedNote
        guard closing == t.id, canClose(t), isOpen(t) else { return }
        cancelClosing()
        close(t, note: note)
    }
    /// Closes at once, whatever the chat says; the chat is told afterwards.
    func close(_ t: Todo, note: String) {
        guard isOpen(t) else { return }
        unsent[t.id] = nil
        toggle(t, note: note.isEmpty ? nil : note)
        if done.contains(t.id) { onClosed(t, note) }
    }
    func setAnswer(_ id: String, _ a: Todo.Answer?) {
        guard let i = items.firstIndex(where: { $0.id == id }) else { return }
        items[i].answer = a
        guard !inMemory, let r = store.calendarItem(withIdentifier: id) as? EKReminder else { return }
        r.notes = Todo.notes(r.notes, answer: a)
        if (try? store.save(r, commit: true)) == nil { problem = "Не удалось изменить дело" }
    }
    /// Sends the person's words to the chat; the to-do stays open until the chat answers.
    func reply(_ t: Todo, note: String) {
        guard isOpen(t) else { return }
        unsent[t.id] = nil
        sending.insert(t.id)
        onReply(t, note) { [weak self] ok in
            guard let self else { return }
            self.sending.remove(t.id)
            guard let now = self.items.first(where: { $0.id == t.id }), !self.done.contains(t.id) else { return }
            if ok { if now.answer == t.answer { self.setAnswer(t.id, .waiting) }; return }   // a quick chat may have answered already
            self.unsent[t.id] = note
            if self.closing == nil { self.closing = t.id; self.closeNote = note }   // nothing typed is lost
        }
    }
    /// Its own chat says that it is finished.
    func finish(_ t: Todo) {
        if let c = t.chat { finish(t, note: "сделано, сообщил чат «\(c)»") }
    }
    @discardableResult func finish(_ t: Todo, note: String) -> Bool {
        guard canHear(t) else { return false }
        if closing == t.id { cancelClosing() }
        unsent[t.id] = nil
        toggle(t, note: note)
        return done.contains(t.id)
    }
    /// A chat may answer while the message to it is still being finished here.
    func canHear(_ t: Todo) -> Bool { !done.contains(t.id) && removing[t.id] == nil }
    func isOpen(_ t: Todo) -> Bool { !done.contains(t.id) && !sending.contains(t.id) && removing[t.id] == nil }
    func reopen(_ id: String) -> Bool {
        if done.contains(id), let t = items.first(where: { $0.id == id }) { toggle(t); return !done.contains(id) }
        guard !inMemory, let r = store.calendarItem(withIdentifier: id) as? EKReminder else { return false }
        r.isCompleted = false
        guard (try? store.save(r, commit: true)) != nil else { problem = "Не удалось вернуть дело"; return false }
        reload()
        return true
    }
    /// Deleted for good a few seconds later, so that a wrong click can be taken back.
    @Published private(set) var removing: [String: Timer] = [:]
    func remove(_ t: Todo) {
        guard isOpen(t) else { return }
        if closing == t.id { cancelClosing() }
        removing[t.id] = Timer.scheduledTimer(withTimeInterval: 4, repeats: false) { [weak self] _ in MainActor.assumeIsolated { self?.removeNow(t) } }
    }
    func keep(_ t: Todo) { removing.removeValue(forKey: t.id)?.invalidate() }
    private func removeNow(_ t: Todo) {
        guard removing.removeValue(forKey: t.id) != nil else { return }
        if !inMemory {
            guard let r = store.calendarItem(withIdentifier: t.id) as? EKReminder else { reload(); return }
            guard (try? store.remove(r, commit: true)) != nil else { problem = "Не удалось удалить дело"; return }
        }
        unsent[t.id] = nil
        items.removeAll { $0.id == t.id }
        reload()
    }
    func open(of chat: String, except id: String? = nil) -> [String] { items.filter { $0.chat == chat && $0.id != id && !done.contains($0.id) && removing[$0.id] == nil }.map(\.title) }
    func toggle(_ t: Todo, note: String? = nil) {
        let finish = !done.contains(t.id)
        if !inMemory {
            guard let r = store.calendarItem(withIdentifier: t.id) as? EKReminder else { reload(); return }
            r.isCompleted = finish
            if let note { r.notes = Todo.notes(r.notes, closing: note) }
            guard (try? store.save(r, commit: true)) != nil else { problem = "Не удалось изменить дело"; return }
        }
        if finish { done.insert(t.id) } else { done.remove(t.id) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
            MainActor.assumeIsolated { if self.done.remove(t.id) != nil { self.items.removeAll { $0.id == t.id }; self.reload() } }
        }
    }
    /// To-dos whose time has just come; each is returned once.
    func nowDue(at d: Date) -> [Todo] {
        items.filter { t in
            guard let due = t.due, t.hasTime, due <= d, d.timeIntervalSince(due) < 600, !done.contains(t.id) else { return false }
            return announced.insert("\(t.id)-\(due.timeIntervalSince1970)").inserted
        }
    }
}

struct TodoView: View {
    @ObservedObject var model: NotchModel
    @ObservedObject var todos: Todos
    @ObservedObject var trello: Trello
    @FocusState private var focused: Bool
    @FocusState private var noting: Bool
    @State private var over: String?

    var body: some View {
        let board = trello.destination(todos.draft)
        let p = TodoText.parse(board == nil ? todos.draft : TrelloAPI.addressed(todos.draft) ?? todos.draft, at: model.now)
        VStack(spacing: 6) {
            HStack(spacing: 8) {
                Image(systemName: "plus").foregroundStyle(.secondary)
                TextField("", text: $todos.draft, prompt: Text(board == nil ? "Новое дело: позвонить завтра в 12" : "Карточка на доску «\(board!.name)»"))
                    .textFieldStyle(.plain).focused($focused).onSubmit { model.addTodo(); focused = true }
                    .onExitCommand { model.section = nil }
                if board == nil, TodoText.isNote(todos.draft) { Text("в заметку").foregroundStyle(.orange) }
                else if let d = p.due { Text(TodoText.when(d, hasTime: p.hasTime, at: model.now)).foregroundStyle(.orange).fixedSize() }
                if trello.access != nil {
                    Button { AppMenu.aimAtBoard(trello); focused = true } label: {
                        Text(board.flatMap { b in trello.first(b).map { "Trello · \($0.name)" } } ?? "Trello").font(.system(size: 12)).lineLimit(1)
                            .foregroundStyle(board == nil ? Color.secondary : .orange).padding(.horizontal, 8).padding(.vertical, 4)
                            .background(.white.opacity(board == nil ? 0.08 : 0.16), in: Capsule()).contentShape(Capsule())
                    }.buttonStyle(.plain).fixedSize().help(board == nil ? "Добавить карточкой в Trello" : "Вернуть в обычные дела")
                }
            }
            .font(.system(size: 13)).padding(.horizontal, 12).frame(height: 34)
            .background(.white.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
            Group {
                if let e = todos.problem {
                    HStack {
                        Text(e).foregroundStyle(.orange)
                        Spacer()
                        Button("Настройки") { model.openSettings("Privacy_Reminders") }
                    }
                } else if todos.items.isEmpty, model.trello.access == nil {
                    Text("Дел нет").foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    ScrollView { LazyVStack(spacing: 0) { ForEach(todos.items) { row($0) }; TrelloCards(model: model, trello: model.trello) } }
                }
            }.font(.system(size: 13)).frame(height: model.todoHeight, alignment: .top)
            NoteView(model: model)
        }
        .onAppear { todos.ready { todos.reload() }; model.trello.refresh(); DispatchQueue.main.async { focused = true } }
    }
    private func row(_ t: Todo) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            line(t)
            if todos.closing == t.id, let chat = t.chat {
                let empty = todos.closeNote.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                VStack(alignment: .leading, spacing: 6) {
                    TextField("", text: $todos.closeNote, prompt: Text(t.answer == nil ? "Что сделано или решено?" : "Ответить чату"), axis: .vertical).lineLimit(1...4)
                        .textFieldStyle(.plain).focused($noting).onSubmit { todos.reply(t) }.onExitCommand { todos.cancelClosing() }
                        .padding(.horizontal, 10).padding(.vertical, 7)
                        .background(.white.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
                        .accessibilityLabel("Заметка к делу")
                        .onAppear { DispatchQueue.main.async { noting = true } }
                    HStack(spacing: 10) {
                        Text(todos.unsent[t.id] != nil ? "Не отправлено: чат недоступен" : "Увидит «\(chat)»").lineLimit(1)
                            .foregroundStyle(todos.unsent[t.id] != nil ? .orange : .secondary)
                        Spacer(minLength: 0)
                        Button("Закрыть дело") { todos.close(t) }.disabled(!todos.canClose(t)).help("Закрыть сразу, не дожидаясь ответа чата")
                        Button(todos.unsent[t.id] != nil ? "Повторить" : "Отправить") { todos.reply(t) }.disabled(empty).help("Дело останется открытым, пока чат не ответит")
                    }.font(.system(size: 12))
                }.padding(.leading, 34).padding(.bottom, 8)
            }
        }
    }
    private func line(_ t: Todo) -> some View {
        let done = todos.done.contains(t.id), gone = todos.removing[t.id] != nil
        return HStack(alignment: .top, spacing: 8) {
            Button { todos.tick(t) } label: {
                Image(systemName: done ? "checkmark.circle.fill" : "circle").font(.system(size: 16)).foregroundStyle(done ? .green : .secondary)
                    .frame(width: 26, height: 30).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityLabel(done ? "Вернуть \(t.title)" : "Выполнено \(t.title)")
            VStack(alignment: .leading, spacing: 2) {
                Text(t.title).fixedSize(horizontal: false, vertical: true).strikethrough(done || gone).foregroundStyle(done || gone ? .secondary : .primary)
                if let c = t.chat { Text(todos.sending.contains(t.id) ? "Отправляется в «\(c)»…" : todos.unsent[t.id] != nil && todos.closing != t.id ? "Не отправлено в «\(c)»" : c).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1) }
                if !done, !gone, !todos.sending.contains(t.id), let a = t.answer {
                    if case .left(let s) = a { Text("Чат: \(s)").font(.system(size: 12)).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true) }
                    else { Text("Ждём ответ чата").font(.system(size: 12)).foregroundStyle(.secondary) }
                }
            }.padding(.vertical, 7)
            Spacer(minLength: 6)
            if gone { Button("Вернуть") { todos.keep(t) }.font(.system(size: 12)).padding(.top, 2) }
            else if over == t.id, todos.isOpen(t) {
                Button { todos.remove(t) } label: { Image(systemName: "trash").font(.system(size: 13)).foregroundStyle(.secondary).frame(width: 28, height: 28).contentShape(Rectangle()) }
                    .buttonStyle(.plain).help("Удалить").accessibilityLabel("Удалить \(t.title)")
            } else if let d = t.due {
                Text(TodoText.when(d, hasTime: t.hasTime, at: model.now)).font(.system(size: 12)).monospacedDigit()
                    .foregroundStyle(t.isLate(at: model.now) && !done ? .orange : .secondary).fixedSize().padding(.top, 8)
            }
            Button { model.handTodo(t) } label: { ClaudeMark(size: 15).frame(width: 28, height: 28).contentShape(Rectangle()) }
                .buttonStyle(.plain).help("Передать Claude").accessibilityLabel("Передать Claude \(t.title)")
        }.frame(minHeight: 32).contentShape(Rectangle())
            .onHover { if $0 { over = t.id } else if over == t.id { over = nil } }
            .contextMenu { if todos.isOpen(t) { Button("Удалить") { todos.remove(t) } } }
    }
}
