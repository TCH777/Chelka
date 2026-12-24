import NotchCore
import SwiftUI

struct ChatMessages: View {
    @ObservedObject var chat: ClaudeChat
    var open: (Handoff) -> Void = { _ in }
    var choose: (Handoff) -> Void = { _ in }
    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Разговор с Claude").font(.system(size: 11)).foregroundStyle(.secondary)
                Spacer()
                Button("Новый чат") { chat.reset() }
            }.padding(.leading, 10).padding([.top, .trailing], 6)
            messages
        }.background(.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 12))
    }
    private var messages: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(chat.messages) { row($0) }
                    Color.clear.frame(height: 1).id("end")
                }.padding(10)
            }
            .onChange(of: chat.messages) { proxy.scrollTo("end", anchor: .bottom) }
            .onAppear { proxy.scrollTo("end", anchor: .bottom) }
        }
    }
    @ViewBuilder private func row(_ m: ClaudeChat.Message) -> some View {
        if m.mine {
            VStack(alignment: .trailing, spacing: 4) {
                if !m.images.isEmpty {
                    HStack { ForEach(m.images.indices, id: \.self) { i in
                        Image(nsImage: m.images[i]).resizable().scaledToFit().frame(maxWidth: 120, maxHeight: 60)
                            .clipShape(RoundedRectangle(cornerRadius: 6))
                    } }
                }
                if !m.text.isEmpty {
                    Text(m.text).textSelection(.enabled).padding(.horizontal, 10).padding(.vertical, 6)
                        .background(.white.opacity(0.16), in: RoundedRectangle(cornerRadius: 12))
                }
            }.frame(maxWidth: .infinity, alignment: .trailing).padding(.leading, 60)
        } else if m.text.isEmpty, m.tasks.isEmpty, m.todos.isEmpty, m.sent.isEmpty, m.closed.isEmpty {
            HStack(spacing: 8) { ProgressView().controlSize(.small); Text("Думает…").foregroundStyle(.secondary) }
        } else {
            VStack(alignment: .leading, spacing: 4) {
                Text(Self.markdown(m.text)).textSelection(.enabled).foregroundStyle(m.failed ? .orange : .white).lineSpacing(2)
                ForEach(m.sent.indices, id: \.self) { i in
                    VStack(alignment: .leading, spacing: 3) {
                        Label(m.sent[i].ok == false ? "Не отправлено в «\(m.sent[i].to)»" : m.sent[i].ok == nil ? "Отправляю в «\(m.sent[i].to)»" : "Отправлено в «\(m.sent[i].to)»",
                              systemImage: m.sent[i].ok == false ? "exclamationmark.triangle" : "paperplane").foregroundStyle(m.sent[i].ok == false ? .orange : .secondary)
                        Text(m.sent[i].text).textSelection(.enabled).lineSpacing(2)
                    }
                    .font(.system(size: 12)).padding(10).frame(maxWidth: .infinity, alignment: .leading)
                    .background(.white.opacity(0.1), in: RoundedRectangle(cornerRadius: 10))
                }
                ForEach(m.todos.indices, id: \.self) { i in
                    let t = m.todos[i], due = TodoText.iso(t.due)
                    Label("Дело: \(t.title)" + (due.map { ", " + TodoText.when($0.0, hasTime: $0.1, at: Date()) } ?? ""), systemImage: "checklist")
                        .font(.system(size: 12)).foregroundStyle(.secondary)
                }
                ForEach(m.closed, id: \.id) { c in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Label((c.undone ? "Возвращено: " : "Закрыто: ") + c.title, systemImage: c.undone ? "arrow.uturn.backward" : "checkmark.circle")
                            .foregroundStyle(.secondary)
                        if !c.undone { Button("Вернуть") { chat.undoClosed(m.id, c.id) } }
                    }.font(.system(size: 12))
                }
                if m.signIn { Button(chat.signingIn ? "Жду вход в браузере…" : "Войти") { chat.signIn() }.disabled(chat.signingIn) }
                if !m.added { Button("Добавить в дела") { chat.addTodos(m.id) } }
                ForEach(m.tasks.indices, id: \.self) { i in
                    VStack(alignment: .leading, spacing: 8) {
                        Text(m.tasks[i].task).font(.system(size: 12)).lineSpacing(2).textSelection(.enabled)
                        HStack(spacing: 6) {
                            Button(chat.chatLink(of: m.tasks[i]) != nil ? "Открыть чат «\(m.tasks[i].chat ?? "")»"
                                   : chat.path(of: m.tasks[i]) != nil ? "Открыть в «\(m.tasks[i].project ?? "")»" : "Новый чат Claude") { open(m.tasks[i]) }.lineLimit(1)
                            Button("Куда…") { choose(m.tasks[i]) }
                        }
                        if chat.chatLink(of: m.tasks[i]) != nil {
                            Text("Текст скопируется сам: в чате нажмите ⌘V и отправьте").font(.system(size: 11)).foregroundStyle(.secondary)
                        }
                    }
                    .padding(10).frame(maxWidth: .infinity, alignment: .leading)
                    .background(.white.opacity(0.1), in: RoundedRectangle(cornerRadius: 10))
                }
                if !m.text.isEmpty, !chat.busy || chat.messages.last != m {
                    Button {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(m.text, forType: .string)
                    } label: { Image(systemName: "doc.on.doc").font(.system(size: 11)).foregroundStyle(.secondary) }
                        .buttonStyle(.plain).help("Скопировать").accessibilityLabel("Скопировать ответ")
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
        }
    }
    static func markdown(_ s: String) -> AttributedString {
        (try? AttributedString(markdown: s, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(s)
    }
}

/// Always at hand: a click opens the chat, typing starts at once.
struct AskBar: View {
    @ObservedObject var model: NotchModel
    @ObservedObject var chat: ClaudeChat
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 8) {
            ClaudeMark(size: 20)
            ForEach(chat.attachments) { a in
                Button { chat.detach(a.id) } label: {
                    Image(nsImage: a.image).resizable().scaledToFill().frame(width: 30, height: 24)
                        .clipShape(RoundedRectangle(cornerRadius: 5))
                        .overlay(alignment: .topTrailing) { Image(systemName: "xmark.circle.fill").font(.system(size: 11)).foregroundStyle(.white, .gray).offset(x: 4, y: -4) }
                }.buttonStyle(.plain).accessibilityLabel("Убрать картинку")
            }
            if model.section == .chat {
                TextField("", text: $chat.draft, prompt: Text(chat.messages.isEmpty ? "Что спросить?" : "Продолжить разговор"))
                    .textFieldStyle(.plain).focused($focused)
                    .onSubmit { chat.send(); focused = true }
                    .onExitCommand { model.section = nil }
                    .onAppear { DispatchQueue.main.async { focused = true } }
            } else {
                Button { model.section = .chat } label: {
                    Text(chat.busy ? "Claude отвечает…" : "Спросить Claude").foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading).contentShape(Rectangle())
                }.buttonStyle(.plain)
            }
            if model.section == .chat {
                Button { AppMenu.showHistory(chat) } label: {
                    Image(systemName: "clock.arrow.circlepath").font(.system(size: 14)).frame(width: 28, height: 28).contentShape(Rectangle())
                }.buttonStyle(.plain).disabled(chat.busy).help("Прошлые чаты").accessibilityLabel("Прошлые чаты")
            }
            Button { model.screenshot() } label: {
                Image(systemName: "camera.viewfinder").font(.system(size: 15)).frame(width: 28, height: 28).contentShape(Rectangle())
            }.buttonStyle(.plain).help("Снимок области экрана").accessibilityLabel("Снимок области экрана")
            if model.section == .chat {
                Button { if chat.busy { chat.stop() } else { chat.send() } } label: {
                    Image(systemName: chat.busy ? "stop.fill" : "arrow.up").font(.system(size: 13, weight: .bold)).foregroundStyle(.black)
                        .frame(width: 26, height: 26).background(.orange, in: RoundedRectangle(cornerRadius: 8)).contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityLabel(chat.busy ? "Остановить" : "Отправить")
            }
        }
        .font(.system(size: 13)).padding(.leading, 12).padding(.trailing, 6).frame(height: 36)
        .background(.white.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
    }
}
