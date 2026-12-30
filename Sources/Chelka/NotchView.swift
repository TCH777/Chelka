import AppKit
import NotchCore
import SwiftUI

struct PillStyle: ButtonStyle {
    func makeBody(configuration c: Configuration) -> some View {
        c.label.font(.system(size: 12)).padding(.horizontal, 10).frame(height: 28)
            .background(.white.opacity(c.isPressed ? 0.3 : 0.14), in: Capsule()).contentShape(Capsule())
    }
}

/// Rows that open something light up under the cursor.
struct RowStyle: ButtonStyle {
    let enabled: Bool
    @State private var over = false
    func makeBody(configuration c: Configuration) -> some View {
        c.label
            .overlay(alignment: .trailing) {
                Image(systemName: "arrow.up.forward").font(.system(size: 11)).foregroundStyle(.secondary).opacity(over && enabled ? 1 : 0)
            }
            .padding(.vertical, 5).padding(.horizontal, 6)
            .background(.white.opacity(!enabled ? 0 : c.isPressed ? 0.22 : over ? 0.1 : 0), in: RoundedRectangle(cornerRadius: 10))
            .padding(.horizontal, -6)
            .onHover { over = $0 }
    }
}

struct TightLabel: LabelStyle {
    func makeBody(configuration c: Configuration) -> some View { HStack(spacing: 5) { c.icon; c.title }.fixedSize() }
}

struct NotchView: View {
    @ObservedObject var model: NotchModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let open = model.isOpen, size = model.panelSize
        let radius: CGFloat = open ? 22 : model.chin > 0 ? 16 : 10
        ZStack(alignment: .top) {
            Color.black
            content.frame(width: size.width, height: size.height).opacity(open ? 1 : 0)
            if !open, model.wing > 0 { wings }
        }
        .frame(width: open ? size.width : model.notchSize.width + model.wing * 2,
               height: open ? size.height : model.notchSize.height + model.chin, alignment: .top)
        // Rounds the visible size: inside the stack a shape would grow to the hidden open content.
        .clipShape(UnevenRoundedRectangle(bottomLeadingRadius: radius, bottomTrailingRadius: radius, style: .continuous))
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .animation(reduceMotion ? nil : .smooth(duration: 0.28), value: open)
        .animation(reduceMotion ? nil : .smooth(duration: 0.28), value: model.wing)
        .animation(reduceMotion ? nil : .smooth(duration: 0.28), value: model.chin)
        .environment(\.colorScheme, .dark)
        .foregroundStyle(.white)
    }

    @ViewBuilder private var wings: some View {
        if let w = model.wingContent {
            let isLevel = if case .level = w { true } else { false }
            HStack(spacing: 0) {
                Group {
                    switch w {
                    case .level(.brightness, let v): Image(systemName: v < 0.5 ? "sun.min.fill" : "sun.max.fill")
                    case .level(.volume, let v):
                        Image(systemName: v == 0 ? "speaker.slash.fill" : v < 0.34 ? "speaker.wave.1.fill" : v < 0.67 ? "speaker.wave.2.fill" : "speaker.wave.3.fill")
                    case .waiting(let t), .task(let t): mark(t, 20)
                    case .timer: Image(systemName: "timer").foregroundStyle(.orange)
                    case .music: Artwork(image: model.artwork, size: 22)
                    }
                }
                .padding(.leading, isLevel ? 24 : 0).frame(width: model.wing, alignment: isLevel ? .leading : .center)
                Spacer(minLength: 0)
                Group {
                    switch w {
                    case .level(_, let v): Text("\(Int((v * 100).rounded()))%")
                    case .waiting: Text("ждёт").foregroundStyle(.orange)
                    case .timer(let t): Text(Countdown.text(t.left(at: model.now))).foregroundStyle(.orange)
                    case .task(let t): Text(elapsed(t))
                    case .music: Image(systemName: "waveform").foregroundStyle(.secondary)
                    }
                }
                .font(.system(size: 12, weight: .medium)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
                .padding(.trailing, isLevel ? 18 : 0).frame(width: model.wing - 6, alignment: isLevel ? .trailing : .center).padding(.trailing, 6)
            }
            .font(.system(size: 14))
            .frame(width: model.notchSize.width + model.wing * 2, height: model.notchSize.height)
            .overlay(alignment: .bottom) {
                if case .level(_, let v) = w {
                    let line = model.notchSize.width + model.wing * 2 - 48
                    ZStack(alignment: .leading) {
                        Capsule().fill(.white.opacity(0.25))
                        Capsule().fill(.white).frame(width: line * v)
                    }.frame(width: line, height: 4).offset(y: 7)
                }
            }
        }
    }

    private var content: some View {
        VStack(spacing: 0) {
            if model.isEmpty {
                Text("Сейчас ничего не идёт").font(.system(size: 13)).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading).frame(height: NotchModel.rowHeight)
            }
            if let t = model.track { PlayerView(model: model, info: t).frame(height: NotchModel.playerHeight, alignment: .top) }
            if let m = model.meeting {
                HStack {
                    line("video", .green, m.title, m.when(at: model.now))
                    if let u = m.link { Button("Войти") { NSWorkspace.shared.open(u) } }
                    closeButton { model.hideMeeting() }
                }.frame(height: NotchModel.rowHeight)
            }
            if model.tasksOverflow {
                ScrollView { taskList }.frame(height: CGFloat(model.shownTasks) * NotchModel.rowHeight)
            } else { taskList }
            if let t = model.timer { timerRow(t).frame(height: NotchModel.rowHeight) }
            if let p = model.power {
                line(p.plugged ? "battery.100percent.bolt" : "battery.25percent", p.plugged ? .green : .red, "Заряд \(p.percent)%",
                     p.charging ? "Заряжается" : p.plugged ? "Питание подключено" : "Пора подключить зарядку")
                    .frame(height: NotchModel.rowHeight)
            }
            if let h = model.headphones { line("headphones", .white, h.name, h.detail).frame(height: NotchModel.rowHeight) }
            section.frame(height: model.sectionHeight, alignment: .top)
            if model.section == .chat, !model.chat.messages.isEmpty {
                ChatMessages(chat: model.chat, open: model.openHandoff, choose: model.chooseFolder).frame(height: NotchModel.chatSpace - 8).padding(.bottom, 8)
            }
            AskBar(model: model, chat: model.chat).frame(height: 44)
            HStack(spacing: 6) {
                tab(.timer, "Таймер", "timer")
                tab(.mirror, "Зеркало", "camera")
                tab(.note, "Дела", "checklist")
                Spacer(minLength: 0)
            }.frame(height: 40)
            if let v = model.volume { VolumeRow(model: model, value: v).frame(height: 34) }
            if let v = model.brightness { BrightnessRow(model: model, value: v).frame(height: 34) }
            Spacer(minLength: 0)
        }
        .buttonStyle(PillStyle())
        .padding(.horizontal, 18)
        .padding(.top, model.notchSize.height + 6)
        .overlay(alignment: .topTrailing) {
            Button { AppMenu.show() } label: {
                Image(systemName: "ellipsis").font(.system(size: 14)).foregroundStyle(.secondary)
                    .frame(width: 32, height: 26).contentShape(Rectangle())
            }.buttonStyle(.plain).padding(.trailing, 14).padding(.top, 4).accessibilityLabel("Меню")
        }
        .contentShape(Rectangle())
        .dropDestination(for: URL.self) { urls, _ in
            model.askAbout(urls.filter(\.isFileURL))
        }
    }

    private var taskList: some View {
        VStack(spacing: 0) { ForEach(model.tasks) { t in taskRow(t).frame(height: NotchModel.rowHeight) } }
    }

    private func tab(_ s: NotchModel.Section, _ title: String, _ icon: String) -> some View {
        Button { model.toggle(s) } label: {
            Label(title, systemImage: icon).labelStyle(TightLabel()).foregroundStyle(model.section == s ? .orange : .white)
        }
    }

    @ViewBuilder private var section: some View {
        switch model.section {
        case nil: EmptyView()
        case .timer:
            TimerRuler(model: model).padding(.bottom, 8)
        case .chat: EmptyView()
        case .keys: ShortcutsView(keys: model.shortcuts).padding(.bottom, 8)
        case .mirror: MirrorView(mirror: model.mirror).padding(.bottom, 8)
        case .note: TodoView(model: model, todos: model.todos, trello: model.trello).padding(.bottom, 8)
        }
    }

    private func line(_ icon: String, _ color: Color, agent: TaskKind? = nil, _ title: String, _ detail: String) -> some View {
        HStack(spacing: 12) {
            Group {
                if let agent { AgentMark(kind: agent, size: 24) } else { Image(systemName: icon).font(.system(size: 16)).foregroundStyle(color) }
            }.frame(width: 22)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.system(size: 13, weight: .medium)).lineLimit(1).truncationMode(.middle)
                Text(detail).font(.system(size: 12)).foregroundStyle(.secondary).monospacedDigit().lineLimit(1)
            }
            Spacer(minLength: 8)
        }.contentShape(Rectangle())
    }

    private func taskRow(_ t: TaskItem) -> some View {
        let status: String = switch t.state {
        case .running: elapsed(t)
        case .waiting: t.id.hasPrefix("trello-") ? "" : "ждёт вашего ответа"
        case .done: t.kind == .timer ? "" : "готово"
        case .failed: t.note ?? "не получилось"
        }
        return HStack {
            Button { model.open(t) } label: {
                line(icon(t), color(t), agent: t.kind.isAgent && t.state == .running ? t.kind : nil, t.title, [t.detail, status].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "))
            }.buttonStyle(RowStyle(enabled: t.link != nil || t.app != nil || t.id == "chat" || t.id == "screen" || t.id.hasPrefix("todo-") || t.id.hasPrefix("trello-")))
            closeButton { model.dismiss(t.id) }
        }
    }
    private func closeButton(_ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: "xmark").font(.system(size: 11)).foregroundStyle(.secondary)
                .frame(width: 28, height: 28).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityLabel("Убрать")
    }

    private func timerRow(_ t: Countdown) -> some View {
        HStack(spacing: 6) {
            line("timer", .orange, Countdown.text(t.left(at: model.now)),
                 t.isPaused ? "Пауза" : "Таймер")
            Button(t.isPaused ? "Дальше" : "Пауза") { model.toggleTimer() }
            Button("Стоп") { model.stopTimer() }
        }
    }

    private func elapsed(_ t: TaskItem) -> String { Countdown.text(max(0, model.now.timeIntervalSince(t.since)).rounded(.down)) }
    @ViewBuilder private func mark(_ t: TaskItem, _ size: CGFloat) -> some View {
        if t.kind.isAgent, t.state == .running { AgentMark(kind: t.kind, size: size) } else { Image(systemName: icon(t)).foregroundStyle(color(t)) }
    }
    private func icon(_ t: TaskItem) -> String {
        switch t.state {
        case .done: return t.id.hasPrefix("todo-") ? "bell" : "checkmark.circle"
        case .failed: return "exclamationmark.triangle"
        case .waiting: return "bell"
        case .running: return t.kind == .claude ? "sparkle" : t.kind == .download ? "arrow.down.circle" : "terminal"
        }
    }
    private func color(_ t: TaskItem) -> Color {
        switch t.state { case .done: .green; case .failed: .red; case .waiting: .orange; case .running: .blue }
    }
}

@MainActor
enum Snapshot {
    static func write(to path: String) {
        func demo(_ open: Bool, _ section: NotchModel.Section?, _ fill: Bool) -> NSImage {
            let m = NotchModel()
            if fill {
                m.apply(TaskEvent(id: "1", kind: .claude, title: "site", detail: "Claude Code", state: .running))
                if open { m.startTimer(25) }
                m.show(PlayerInfo(title: open ? "«Очень длинное название видео со страницы сайта, которое не помещается в две строки целиком» 26 серия" : "Название трека", artist: open ? "" : "Исполнитель", art: nil, duration: 221, position: 83,
                                  rate: 1, playing: true, at: Date(), received: Date()), nil)
            }
            if !open, !fill { m.preview(section == .timer ? .brightness : .volume, 0.66) }
            m.isOpen = open
            m.section = section
            if section == .note { m.todos.preview([Todo(id: "1", title: "Позвонить в банк", due: Date() + 3600, hasTime: true), Todo(id: "2", title: "Сайт: проверить форму заказа на телефоне, поправить отступы в меню и показать мне результат перед публикацией (нужно моё согласие)", due: nil, hasTime: false, chat: "Правки сайта", answer: .left("форма работает, отступы в меню ещё не поправлены")), Todo(id: "3", title: "Купить кабель", due: Date() + 86400, hasTime: false)]); if fill { m.todos.tick(m.todos.items[1]) }
                m.trello.preview([TrelloCard(id: "a1", title: "Смонтировать ролик для главной", board: "b", list: "l1", due: Date() + 7200), TrelloCard(id: "a2", title: "Согласовать обложку", board: "b", list: "l2")], [TrelloBoard(id: "b", name: "Контент", lists: [.init(id: "l1", name: "Сделать"), .init(id: "l2", name: "В работе")])]) }
            if section == .chat { m.chat.preview([.init(mine: true, text: "Как по-английски «чёлка» у макбука?"), .init(mine: false, text: "**Notch** — так называют вырез под камеру."), .init(mine: true, text: "Передай в сайт: поменять меню"), .init(mine: false, text: "Подготовил задачу.", tasks: [Handoff(project: nil, task: "Поменяй меню на главной странице.")])]) }
            let size = CGSize(width: NotchModel.width, height: open ? m.panelSize.height : 32 + m.chin)
            let h = NSHostingView(rootView: NotchView(model: m))
            h.safeAreaRegions = []
            let w = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: .borderless, backing: .buffered, defer: false)
            w.isReleasedWhenClosed = false
            w.contentView = h
            h.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date() + 0.5)
            let rep = h.bitmapImageRepForCachingDisplay(in: h.bounds)!
            h.cacheDisplay(in: h.bounds, to: rep)
            let i = NSImage(size: size)
            i.addRepresentation(rep)
            return i
        }
        let images = [demo(false, nil, true), demo(false, nil, false), demo(false, .timer, false), demo(true, .timer, true), demo(true, .chat, false), demo(true, .note, false), demo(true, .keys, false)]
        let r = ImageRenderer(content: VStack(spacing: 16) { ForEach(images.indices, id: \.self) { Image(nsImage: images[$0]) } }.background(.blue))
        r.scale = 2
        guard let cg = r.cgImage else { fatalError("no image") }
        try! NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: path))
    }
}
