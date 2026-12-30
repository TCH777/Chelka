import AppKit
import NotchCore
import ServiceManagement
import SwiftUI

struct VolumeRow: View {
    @ObservedObject var model: NotchModel
    let value: Double

    var body: some View {
        HStack(spacing: 10) {
            Button { model.toggleMute() } label: {
                Image(systemName: value == 0 ? "speaker.slash.fill" : "speaker.wave.2.fill")
                    .font(.system(size: 12)).foregroundStyle(value == 0 ? .orange : .white).frame(width: 28, height: 24)
                    .background(.white.opacity(0.14), in: Capsule()).contentShape(Rectangle())
            }.buttonStyle(.plain).help(value == 0 ? "Включить звук" : "Выключить звук").accessibilityLabel(value == 0 ? "Включить звук" : "Выключить звук")
            Track(value: value, label: "Громкость", live: true) { model.setVolume($0) }
            LevelNumber(model: model, level: .volume, value: value)
        }
    }
}

struct BrightnessRow: View {
    @ObservedObject var model: NotchModel
    let value: Double

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "sun.max.fill").font(.system(size: 12)).frame(width: 28, height: 24).accessibilityHidden(true)
            Track(value: value, label: "Яркость", live: true) { model.setBrightness($0) }
            LevelNumber(model: model, level: .brightness, value: value)
        }
    }
}

/// The percentage beside a slider; a click turns it into a field.
struct LevelNumber: View {
    @ObservedObject var model: NotchModel
    let level: NotchModel.Level, value: Double
    @FocusState private var focused: Bool

    var body: some View {
        Group {
            if model.editing == level {
                TextField("", text: $model.levelDraft)
                    .textFieldStyle(.plain).multilineTextAlignment(.center).focused($focused)
                    .onSubmit { model.endLevelEdit(commit: true) }
                    .onExitCommand { model.endLevelEdit(commit: false) }
                    .onAppear { DispatchQueue.main.async { focused = true } }
                    // Clicking the other number has already moved the edit there: do not end that one.
                    .onChange(of: focused) { was, now in if was, !now, model.editing == level { model.endLevelEdit(commit: true) } }
                    .frame(width: 50, height: 24)
                    .overlay(Capsule().stroke(.orange))
            } else {
                Button { model.beginEdit(level) } label: {
                    Text("\(Int((value * 100).rounded()))%").frame(width: 50, height: 24)
                        .background(.white.opacity(0.14), in: Capsule()).contentShape(Capsule())
                }.buttonStyle(.plain).help("Нажмите, чтобы ввести число")
            }
        }
        .font(.system(size: 12, weight: .medium)).monospacedDigit()
    }
}

struct NoteView: View {
    @ObservedObject var model: NotchModel
    @FocusState private var focused: Bool
    private var status: String {
        switch model.noteStatus {
        case .idle: "Сохранится в «Заметки» при закрытии"
        case .saving: "Сохраняется…"
        case .saved: "Сохранено в «Заметки»"
        case .failed: "Не удалось сохранить. Проверьте доступ к «Заметкам»"
        }
    }
    var body: some View {
        VStack(spacing: 6) {
            TextEditor(text: $model.note)
                .font(.system(size: 13)).scrollContentBackground(.hidden).focused($focused)
                .padding(8).background(.white.opacity(0.1), in: RoundedRectangle(cornerRadius: 12))
                .overlay(alignment: .topLeading) {
                    if model.note.isEmpty { Text("Заметка").font(.system(size: 13)).foregroundStyle(.secondary).padding(.leading, 13).padding(.top, 8).allowsHitTesting(false) }
                }
                .onExitCommand { model.section = nil }
                .accessibilityLabel("Заметка")
            HStack {
                Text(status).font(.system(size: 11)).foregroundStyle(model.noteStatus == .failed ? .orange : .secondary)
                Spacer()
                Button("Новая") { model.saveNote(startNew: true); focused = true }
            }
        }
    }
}

@MainActor
final class AppMenu: NSObject {
    private static let target = AppMenu()
    static var loginEnabled: Bool { SMAppService.mainApp.status == .enabled }
    static func setLogin(_ on: Bool) {
        do { if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() } }
        catch { NSLog("Chelka login item: %@", error.localizedDescription) }
    }
    static func show() {
        let m = NSMenu()
        let l = m.addItem(withTitle: "Запускать при входе", action: #selector(toggleLogin), keyEquivalent: "")
        l.target = target
        l.state = loginEnabled ? .on : .off
        m.addItem(withTitle: "Сочетания клавиш…", action: #selector(openShortcuts), keyEquivalent: "").target = target
        if !VolumeKeys.allowed {
            m.addItem(withTitle: "Убрать вторую панель громкости и яркости…", action: #selector(askVolumeKeys), keyEquivalent: "").target = target
        }
        let zone = m.addItem(withTitle: "Куда наводить мышь", action: nil, keyEquivalent: ""), sub = NSMenu()
        for (r, name) in [(NotchGeometry.Reach.notch, "Только на чёлку"), (.wide, "На край экрана возле чёлки"), (.edge, "На весь верхний край экрана")] {
            let i = sub.addItem(withTitle: name, action: #selector(setReach(_:)), keyEquivalent: "")
            i.target = target
            i.representedObject = r.rawValue
            i.state = NotchController.reach == r ? .on : .off
        }
        zone.submenu = sub
        let links = m.addItem(withTitle: "Подключения", action: nil, keyEquivalent: ""), agents = NSMenu()
        agents.autoenablesItems = false
        for (a, name) in [(Agent.claude, "Claude Code"), (.codex, "Codex (ChatGPT)")] {
            let on = Connections.isOn(a), there = Connections.installed(a)
            let i = agents.addItem(withTitle: there ? name : name + " · не установлен", action: #selector(toggleAgent(_:)), keyEquivalent: "")
            i.target = target
            i.representedObject = a.rawValue
            i.state = on ? .on : .off
            i.isEnabled = on || there
        }
        agents.addItem(.separator())
        let tr = agents.addItem(withTitle: "Trello…", action: #selector(toggleTrello(_:)), keyEquivalent: "")
        tr.target = target
        tr.state = trello?.access == nil ? .off : .on
        if trello?.boards.isEmpty == false { agents.addItem(withTitle: "Доски Trello…", action: #selector(pickBoards), keyEquivalent: "").target = target }
        if trello?.hides == true { agents.addItem(withTitle: "Показать скрытые списки Trello", action: #selector(showTrelloLists), keyEquivalent: "").target = target }
        links.submenu = agents
        m.addItem(withTitle: "Добавить папку проекта…", action: #selector(openAddProject), keyEquivalent: "").target = target
        m.addItem(withTitle: "Добавить чат по ссылке…", action: #selector(openAddChat), keyEquivalent: "").target = target
        m.addItem(.separator())
        m.addItem(withTitle: "Выйти", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "")
        m.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
    }
    @objc private func askVolumeKeys() { VolumeKeys.ask() }
    @objc private func setReach(_ i: NSMenuItem) {
        if let r = (i.representedObject as? String).flatMap(NotchGeometry.Reach.init) { NotchController.reach = r }
    }
    private static var targetPicked: (NSMenuItem) -> Void = { _ in }
    @objc private func pickTarget(_ i: NSMenuItem) { Self.targetPicked(i) }
    /// Where to send a drafted task: a project folder or an existing chat.
    static func showTargets(_ chat: ClaudeChat, _ picked: @escaping (_ link: String?, _ folder: String?, _ add: String?) -> Void) {
        let m = NSMenu()
        func item(_ title: String, _ kind: String, _ value: String) {
            let i = m.addItem(withTitle: title, action: #selector(pickTarget(_:)), keyEquivalent: "")
            i.target = target
            i.representedObject = [kind, value]
        }
        targetPicked = { i in
            guard let v = i.representedObject as? [String] else { return }
            picked(v[0] == "chat" ? v[1] : nil, v[0] == "folder" ? v[1] : nil, v[0] == "add" ? v[1] : nil)
        }
        for c in chat.findChats().prefix(12) { item("Чат: \(c.name)", "chat", c.link) }
        for p in chat.projects.sorted(by: { $0.key < $1.key }) { item("Папка: \(p.key)", "folder", p.value) }
        m.addItem(.separator())
        item("Добавить чат по ссылке…", "add", "chat")
        item("Выбрать папку…", "add", "folder")
        m.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
    }
    static weak var trello: Trello?
    static var closePanel: () -> Void = {}
    @objc private func toggleTrello(_ i: NSMenuItem) {
        Self.closePanel()
        if Self.trello?.access == nil || Self.trello?.problem?.contains("заново") == true { Self.trello?.connect() } else { Self.trello?.disconnect() }
    }
    @objc private func pickBoards() { Self.closePanel(); Self.trello?.pickBoards() }
    @objc private func showTrelloLists() { Self.trello?.showAll() }
    /// Turns the line for new to-dos to a board and back.
    static func aimAtBoard(_ trello: Trello) {
        if trello.target != nil { trello.target = nil; return }
        let l = trello.targets
        if l.count == 1 { trello.target = l[0].id; return }
        if l.isEmpty { closePanel(); trello.pickBoards(); return }
        let m = NSMenu()
        for b in l {
            let i = m.addItem(withTitle: "На доску «\(b.name)»", action: #selector(pickTarget(_:)), keyEquivalent: "")
            i.target = target
            i.representedObject = b.id
        }
        targetPicked = { trello.target = $0.representedObject as? String }
        m.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
    }
    /// The board is shared, so the person always names the list a card goes to.
    static func showMoves(_ c: TrelloCard, _ trello: Trello) {
        let m = NSMenu(), lists = trello.lists(c), n = trello.name(c)
        m.autoenablesItems = false
        func item(_ title: String, _ value: [String], on: Bool = false) {
            let i = m.addItem(withTitle: title, action: #selector(pickTarget(_:)), keyEquivalent: "")
            i.target = target
            i.representedObject = value
            i.state = on ? .on : .off
            i.isEnabled = !on
        }
        m.addItem(withTitle: lists.isEmpty ? "Списки доски не видны" : "Перенести в список (увидит команда)", action: nil, keyEquivalent: "").isEnabled = false
        for l in lists { item(l.name, ["move", l.id], on: l.id == c.list) }
        m.addItem(.separator())
        if !n.list.isEmpty { item("Не показывать в чёлке список «\(n.list)»", ["hide"]) }
        targetPicked = { i in
            guard let v = i.representedObject as? [String] else { return }
            if v[0] == "move" { Task { await trello.move(c, to: v[1]) } } else { trello.hide(c.list) }
        }
        m.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
    }
    static var addChat: () -> Void = {}
    @objc private func openAddChat() { Self.addChat() }
    static var addProject: () -> Void = {}
    @objc private func openAddProject() { Self.addProject() }
    static var connect: (Agent, Bool) -> Void = { _, _ in }
    @objc private func toggleAgent(_ i: NSMenuItem) {
        if let a = (i.representedObject as? String).flatMap(Agent.init) { Self.connect(a, i.state != .on) }
    }
    private static weak var chat: ClaudeChat?
    static func showHistory(_ chat: ClaudeChat) {
        Self.chat = chat
        let m = NSMenu(), f = RelativeDateTimeFormatter()
        f.locale = Locale(identifier: "ru_RU")
        for p in chat.history() {
            let i = m.addItem(withTitle: "\(p.title)  ·  \(f.localizedString(for: p.date, relativeTo: Date()))", action: #selector(openChat(_:)), keyEquivalent: "")
            i.target = target
            i.representedObject = p.id
        }
        if m.items.isEmpty { m.addItem(withTitle: "Прошлых чатов пока нет", action: nil, keyEquivalent: "") }
        m.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
    }
    @objc private func openChat(_ i: NSMenuItem) { if let id = i.representedObject as? String { Self.chat?.resume(id) } }
    static var showShortcuts: () -> Void = {}
    @objc private func openShortcuts() { Self.showShortcuts() }
    @objc private func toggleLogin() { Self.setLogin(!Self.loginEnabled) }

    /// An app without a menu bar still needs these for copy and paste shortcuts.
    static func installEditMenu() {
        let edit = NSMenu(title: "Правка")
        edit.addItem(withTitle: "Отменить", action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: "Вырезать", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Копировать", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Вставить", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Выбрать все", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        let main = NSMenu(), item = NSMenuItem()
        item.submenu = edit
        main.addItem(item)
        NSApp.mainMenu = main
    }
}
