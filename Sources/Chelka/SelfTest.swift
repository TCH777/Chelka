import AppKit
import NotchCore

/// Types into the real panel, then restores the volume and note. Run it the way the app normally starts, without
/// coming to the front: open -g -n -W --stdout result.txt build/Chelka.app --args --selftest
extension NotchController {
    private func showDemo() { model.showDemoMeeting() }
    func selfTest(chat: Bool) {
        ignoresMouse = true
        model.todos.inMemory = true
        Task { @MainActor in
            var failed = 0
            var step = "start"
            func check(_ name: String, _ ok: Bool) { step = name; print(ok ? "ok  " : "FAIL", name); if !ok { failed += 1 } }
            func wait(_ s: Double) async { try? await Task.sleep(for: .seconds(s)) }
            @MainActor func type(_ keys: [(String, UInt16)]) {
                for (c, code) in keys {
                    for t in [NSEvent.EventType.keyDown, .keyUp] {
                        if let e = NSEvent.keyEvent(with: t, location: .zero, modifierFlags: [], timestamp: 0,
                                                    windowNumber: panel?.windowNumber ?? 0, context: nil, characters: c,
                                                    charactersIgnoringModifiers: c, isARepeat: false, keyCode: code) { NSApp.sendEvent(e) }
                    }
                }
            }
            model.savesNotes = false   // never write test text to the Notes app
            await wait(1)
            func focus(_ at: String) {
                print("     focus \(at): active \(NSApp.isActive), front is us \(NSWorkspace.shared.frontmostApplication?.processIdentifier == ProcessInfo.processInfo.processIdentifier)")
            }
            focus("at start")
            var becameFront = false
            let watch = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { n in
                let a = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                if a?.processIdentifier == ProcessInfo.processInfo.processIdentifier { becameFront = true; print("     activated after step:", step) }
            }
            // Losing the keyboard while a field is open means someone clicked elsewhere during the test.
            let active = NotificationCenter.default.addObserver(forName: NSWindow.didResignKeyNotification, object: panel, queue: .main) { _ in
                MainActor.assumeIsolated {
                    if self.model.needsKeyboard { print("     keyboard taken by \(NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "?") after step:", step) }
                }
            }
            defer { NSWorkspace.shared.notificationCenter.removeObserver(watch); NotificationCenter.default.removeObserver(active) }
            let volume = model.volume, note = model.note, light = Brightness.get()
            if let volume {
                Volume.set(volume > 0.5 ? volume - 0.04 : volume + 0.04)
                await wait(0.3)
                check("volume change shows on the closed notch", model.flashing == .volume && !model.isOpen)
                Volume.set(volume)
                await wait(1.9)
                check("and goes away", model.flashing == nil)
                VolumeKeys.shared.press(.down, fine: true)
                await wait(0.2)
                check("volume key changes it a little", model.flashing == .volume && abs((Volume.get() ?? -1) - VolumeKey.down.next(from: volume, fine: true)) < 0.01)
                Volume.set(volume)
            }
            if let light {
                await wait(0.4)   // the volume put back above still has to show and must not cover this
                let key: VolumeKey = light > 0.5 ? .darker : .brighter
                VolumeKeys.shared.press(key, fine: true)
                await wait(0.2)
                check("brightness key changes it a little and shows", model.flashing == .brightness && abs((Brightness.get() ?? -1) - key.next(from: light, fine: true)) < 0.01)
                Brightness.set(light)
                await wait(1.9)
                check("brightness goes away", model.flashing == nil)
            }
            update { $0.hotkey() }
            await wait(0.5)
            check("opens", model.isOpen)
            if let volume {
                model.beginEdit(.volume)
                await wait(0.5)
                check("panel takes keyboard", panel?.isKeyWindow == true)
                type([("3", 20), ("1", 18), ("\r", 36)])
                await wait(0.3)
                check("typed volume 31, got \(Int(((Volume.get() ?? -1) * 100).rounded()))", abs((Volume.get() ?? -1) - 0.31) < 0.02)
                check("keyboard returned", !model.needsKeyboard && panel?.isKeyWindow == false)
                model.setVolume(volume)
                if volume > 0 {
                    model.toggleMute(); await wait(0.2)
                    let quiet = Volume.get() == 0 && model.volume == 0
                    model.toggleMute(); await wait(0.2)
                    check("speaker button mutes and brings the level back", quiet && abs((Volume.get() ?? -1) - volume) < 0.01)
                }
            }
            model.section = .note
            await wait(0.5)
            type([("z", 6)])
            await wait(0.2)
            check("typed into to-do", model.todos.draft == "z")
            model.todos.draft = "Проверка через 1 мин"
            type([("\r", 36)])
            await wait(0.3)
            check("to-do added with a time", model.todos.items.first?.title == "Проверка" && model.todos.items.first?.hasTime == true)
            check("due once", model.todos.nowDue(at: Date() + 90).count == 1 && model.todos.nowDue(at: Date() + 91).isEmpty)
            if let t = model.todos.items.first { model.todos.toggle(t) }
            check("ticked", model.todos.done.count == 1)
            model.note = note
            check("other files are not taken", !model.askAbout([URL(fileURLWithPath: "/etc/hosts")]))
            check("dropped picture goes to the chat", model.askAbout([URL(fileURLWithPath: "/System/Library/CoreServices/DefaultDesktop.heic")]) && model.section == .chat && model.chat.attachments.count == 1)
            model.chat.reset()
            model.section = nil
            model.section = .keys
            await wait(0.4)
            let oldKey = model.shortcuts.current[.chat]!
            model.shortcuts.record(.chat)
            if let e = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [.control, .option, .command], timestamp: 0,
                                        windowNumber: panel?.windowNumber ?? 0, context: nil, characters: "j",
                                        charactersIgnoringModifiers: "j", isARepeat: false, keyCode: 38) { NSApp.postEvent(e, atStart: true) }
            await wait(0.4)
            check("shortcut recorded: \(model.shortcuts.current[.chat]!.label)", model.shortcuts.current[.chat]!.label == "⌃⌥⌘J" && model.shortcuts.recording == nil)
            model.shortcuts.set(oldKey, for: .chat)
            check("shortcut restored: \(oldKey.label)", Shortcut.saved(.chat) == oldKey)
            model.section = .chat
            await wait(0.5)
            type([("4", 21)])
            await wait(0.2)
            check("typed into chat", model.chat.draft == "4")
            showDemo()
            await wait(0.3)
            check("example meeting shows", model.meeting?.title.contains("пример") == true)
            model.hideMeeting()
            check("meeting can be hidden", model.meeting == nil)
            if chat {
                model.chat.folder = model.chat.folder.deletingLastPathComponent().appendingPathComponent("chat-test")
                model.chat.draft = "Сколько будет 17 + 25? Только число."
                model.chat.send()
                for _ in 0..<40 where model.chat.busy { await wait(0.5) }
                check("Claude answered: \(model.chat.messages.last?.text ?? "")", model.chat.messages.last?.text.contains("42") == true)
                model.chat.draft = "Прибавь к этому числу 1. Только число."
                model.chat.quit()
                await wait(0.3)
                model.chat.send()
                for _ in 0..<40 where model.chat.busy { await wait(0.5) }
                check("remembers after restart: \(model.chat.messages.last?.text ?? "")", model.chat.messages.last?.text.contains("43") == true)
            }
            if chat {
                let first = model.chat.history().first
                model.chat.reset()
                if let first { model.chat.resume(first.id) }
                check("history opens: \(first?.title ?? "none")", model.chat.messages.count == 4)
                model.chat.reset()
                let sample = NSTemporaryDirectory() + "музыка"
                try? FileManager.default.createDirectory(atPath: sample, withIntermediateDirectories: true)
                defer { rmdir(sample) }   // only if empty
                model.chat.added = [sample]
                model.chat.draft = "Передай в проект музыка: сделай список треков по алфавиту. И скажи, какой сегодня год."
                model.chat.send()
                for _ in 0..<40 where model.chat.busy { await wait(0.5) }
                let m = model.chat.messages.last, h = m?.tasks.first
                check("task drafted: \(h?.project ?? "-") | \(h?.task ?? "-") | \(m?.text ?? "")", m?.tasks.count == 1 && h.flatMap { model.chat.path(of: $0) } != nil && m?.text.contains("@@") == false)
            }
            if chat {
                model.chat.reset()
                model.chat.draft = "Напомни завтра в 12 позвонить в банк."
                model.chat.send()
                for _ in 0..<40 where model.chat.busy { await wait(0.5) }
                check("assistant adds a to-do: \(model.todos.items.first?.title ?? "-") \(model.chat.messages.last?.todos.first?.due ?? "-")", model.todos.items.contains { $0.hasTime && $0.title.lowercased().contains("банк") })
                let list = ["Купить кабель «белый», 2 м", "Разобрать почту", "Оплатить хостинг"].enumerated().map { Todo(id: "c\($0.offset)", title: $0.element, due: nil, hasTime: false) }
                model.todos.preview(list)
                @MainActor func say(_ s: String) async { model.chat.draft = s; model.chat.send(); for _ in 0..<40 where model.chat.busy { await wait(0.5) } }
                await say("Что у меня с кабелем и почтой? Почту я разобрал только наполовину")
                check("question or half-done closes nothing: \(model.chat.messages.last?.text ?? "")", list.allSatisfy(model.todos.isOpen))
                await say("Кабель взял вчера")
                let m = model.chat.messages.last
                check("assistant closes what is done: \(m?.closed.map(\.title) ?? []) | \(m?.text ?? "")", m?.closed.map(\.id) == ["c0"] && !model.todos.isOpen(list[0]) && model.todos.isOpen(list[1]) && model.todos.isOpen(list[2]))
                if let m, let c = m.closed.first { model.chat.undoClosed(m.id, c.id) }
                check("and it can be taken back", model.todos.isOpen(list[0]) && model.chat.messages.last?.closed.first?.undone == true)
            }
            let minutes = model.timerMinutes
            model.onOpen()
            model.section = .timer
            await wait(0.6)
            model.timerMinutes = 25
            model.section = nil; await wait(0.3); model.section = .timer; await wait(0.6)
            for _ in 0..<9 { model.rulerScroll?(-10, true); await wait(0.02) }
            await wait(0.6)
            check("two fingers move the timer tape: \(model.timerMinutes)", model.timerMinutes == 35)
            model.rulerScroll?(1, false); await wait(0.5)
            check("wheel moves it by one mark: \(model.timerMinutes)", model.timerMinutes == 34)
            for _ in 0..<90 { model.rulerScroll?(40, true) }
            await wait(0.7)
            check("tape stops at ten seconds: \(model.timerMinutes * 60)", (model.timerMinutes * 60).rounded() == 10)
            if let w = panel, let h = w.contentView?.bounds.height {
                let r = model.rulerFrame
                func mouse(_ t: NSEvent.EventType, _ x: CGFloat, _ y: CGFloat? = nil) {
                    if let e = NSEvent.mouseEvent(with: t, location: NSPoint(x: x, y: h - (y ?? r.midY)), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                  windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) { w.sendEvent(e) }
                }
                print("     ruler \(r), window \(w.frame.size), hit \(w.contentView?.hitTest(NSPoint(x: r.midX, y: h - r.midY)).map { String(describing: Swift.type(of: $0)) } ?? "-")")
                mouse(.leftMouseDown, r.midX)
                for i in 1...10 { mouse(.leftMouseDragged, r.midX - CGFloat(i) * 9); await wait(0.03) }
                let at = model.timerMinutes
                await wait(0.3)
                mouse(.leftMouseUp, r.midX - 90)
                await wait(0.7)
                check("mouse drags the tape: \(at), rests on \(model.timerMinutes)", at == 6 && model.timerMinutes == 6)
                let before = TimerScale.step(minutes: model.timerMinutes)
                mouse(.leftMouseDown, r.midX + 45); mouse(.leftMouseUp, r.midX + 45)
                await wait(0.7)
                check("click brings that mark to the pointer", TimerScale.step(minutes: model.timerMinutes) == before + 5)
            }
            if let w = panel, let h = w.contentView?.bounds.height {
                let r = model.rulerFrame
                for t in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                    if let e = NSEvent.mouseEvent(with: t, location: NSPoint(x: r.maxX - 24, y: h - r.maxY - 23), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                  windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) { w.sendEvent(e) }
                }
                await wait(0.5)
                check("click on the time opens typing", model.timeDraft != nil && w.isKeyWindow)
                type([("8", 28), (":", 41), ("3", 20), ("0", 29), ("\r", 36)])
                await wait(0.5)
                check("typed 8:30, got \(Countdown.text(model.timerMinutes * 60))", model.timerMinutes == 8.5 && model.timeDraft == nil && !model.needsKeyboard)
                model.beginTimeEdit(); model.timeDraft = "чушь"; model.endTimeEdit(commit: true)
                check("nonsense keeps the time", model.timerMinutes == 8.5)
                model.beginTimeEdit(); model.timeDraft = "12"; model.section = nil
                check("closing keeps what was typed", model.timerMinutes == 12)
            }
            model.timerMinutes = minutes
            model.section = nil
            let own = Todo(id: "own", title: "Своё", due: nil, hasTime: false)
            model.todos.preview([own])
            model.todos.tick(own)
            check("own to-do closes at once", model.todos.done.contains("own") && model.todos.closing == nil)
            let extra = Todo(id: "extra", title: "Лишнее", due: nil, hasTime: false, chat: "Чат")
            model.todos.preview([extra])
            model.todos.remove(extra)
            check("deleted to-do can be taken back", model.todos.items.count == 1 && !model.todos.isOpen(extra))
            model.todos.keep(extra)
            check("and is open again", model.todos.isOpen(extra))
            model.todos.remove(extra)
            await wait(4.4)
            check("then it is gone", model.todos.items.isEmpty && model.todos.removing.isEmpty)
            if CommandLine.arguments.contains("--peer") {   // needs a chat named «Приёмник тест» that answers
                model.chat.folder = model.chat.folder.deletingLastPathComponent().appendingPathComponent("chat-test")
                model.chat.reset()
                model.chat.draft = "Спроси в чате приёмник, сколько будет 6 на 7"
                model.chat.send()
                for _ in 0..<60 where model.chat.busy { await wait(0.5) }
                let s = model.chat.messages.last?.sent.first
                check("sent to another chat: \(s?.to ?? "-") | \(s?.text ?? "-") | \(model.chat.messages.last?.text ?? "")", s?.ok == true && s?.to == "Приёмник тест")
                for _ in 0..<50 where model.chat.messages.count < 3 || model.chat.busy { await wait(0.5) }
                check("reply came back: \(model.chat.messages.last?.text ?? "")", model.chat.messages.count == 3 && model.chat.messages.last?.text.contains("42") == true)
                let before = model.todos.items.count
                model.chat.draft = "Спроси у приёмника план, а потом перенеси всё в дела"
                model.chat.send()
                for _ in 0..<70 where model.todos.items.count == before { await wait(0.5) }
                await wait(1)
                check("to-dos from a reply are saved: \(model.todos.items.map(\.title))", model.todos.items.count - before == 2)
                for _ in 0..<20 where model.chat.busy { await wait(0.5) }
                if let t = model.todos.items.first(where: { $0.chat != nil }) {
                    check("to-do knows its chat: \(t.chat ?? "")", t.chat == "Приёмник тест" && model.todos.items.filter { $0.chat != nil }.count == 2)
                    model.chat.draft = "недописанное"
                    model.todos.tick(t)
                    model.todos.close(t)
                    model.todos.reply(t)
                    check("closing needs a note", model.todos.closing == t.id && !model.todos.done.contains(t.id) && model.todos.sending.isEmpty)
                    model.todos.closeNote = "сделано, взял «белый» [2 м]"
                    model.todos.reply(t)
                    for _ in 0..<60 where model.todos.sending.contains(t.id) && model.todos.unsent.isEmpty { await wait(0.25) }
                    let s = model.chat.messages.last?.sent.first
                    check("chat is told word for word: \(s?.text ?? "-")", model.todos.items.first { $0.id == t.id }?.answer != nil && s?.ok == true && s?.text.hasPrefix(t.replied("сделано, взял «белый» [2 м]")) == true)
                    check("typed text is kept", model.chat.draft == "недописанное")
                    @MainActor func left(_ id: String) -> String? { if case .left(let w)? = model.todos.items.first(where: { $0.id == id })?.answer { w } else { nil } }
                    for _ in 0..<120 where left(t.id) == nil && model.todos.canHear(t) { await wait(0.25) }
                    check("chat's answer is in the to-do, still open: \(left(t.id) ?? "-")", left(t.id)?.contains("чек") == true && model.todos.isOpen(t))
                    check("it is shown as waiting for the person", model.tasks.first { $0.id == "todo-" + t.id }?.state == .waiting)
                    for _ in 0..<40 where model.chat.busy { await wait(0.25) }
                    if let now = model.todos.items.first(where: { $0.id == t.id }) {
                        model.todos.tick(now)
                        model.todos.close(now)
                        check("closing by hand is at once and needs no second note", model.todos.done.contains(t.id) && model.todos.sending.isEmpty)
                        check("nothing waits for the person any more", !model.tasks.contains { $0.id == "todo-" + t.id })
                    }
                    // The chat now reports the other one, to a process that nobody has typed into.
                    for _ in 0..<120 where model.todos.items.contains(where: { $0.chat != nil && !model.todos.done.contains($0.id) }) { await wait(0.25) }
                    check("chat closed its own to-do: \(model.tasks.first { $0.id.hasPrefix("todo-") }.map { "\($0.title), \($0.detail)" } ?? "-")",
                          model.tasks.contains { $0.id.hasPrefix("todo-") })
                    for _ in 0..<40 where model.chat.busy { await wait(0.25) }
                } else { check("to-do knows its chat", false) }
                let farm = Todo(id: "farm", title: "Запуск фермы, по моему сигналу", due: nil, hasTime: false, chat: "Приёмник тест")
                model.todos.preview([farm])
                model.chat.draft = "Передай в приёмник: ферму можно запускать"
                model.chat.send()
                for _ in 0..<60 where model.chat.busy { await wait(0.5) }
                let told = model.chat.messages.last { !$0.mine && !$0.sent.isEmpty }
                check("signal is sent, its to-do waits for the chat: \(told?.text ?? "-")", told?.sent.first?.ok == true && told?.closed.isEmpty == true && model.todos.items.first?.answer != nil)
                for _ in 0..<120 { if case .left? = model.todos.items.first?.answer { break }; await wait(0.25) }
                check("free-form answer lands in the to-do too: \(String(describing: model.todos.items.first?.answer))", { if case .left? = model.todos.items.first?.answer { true } else { false } }() && model.todos.items.first.map(model.todos.isOpen) == true)
                for _ in 0..<40 where model.chat.busy { await wait(0.25) }
                let lost = Todo(id: "lost", title: "Проверка", due: nil, hasTime: false, chat: "Нет такого чата 7")
                model.todos.preview([lost])
                model.todos.tick(lost)
                model.todos.closeNote = "готово"
                model.todos.reply(lost)
                for _ in 0..<120 where model.todos.unsent["lost"] == nil && !model.todos.done.contains("lost") { await wait(0.25) }
                print("     said:", model.chat.messages.last?.text ?? "")
                check("unreachable chat keeps the to-do and note", model.todos.unsent["lost"] == "готово" && model.todos.closeNote == "готово" && !model.todos.done.contains("lost"))
                model.todos.close(lost)
                check("closes at once when told to", model.todos.done.contains("lost"))
            }
            model.chat.reset()
            model.chat.draft = ""
            update { $0.hotkey() }
            await wait(0.3)
            check("closes", !model.isOpen && model.section == nil)
            focus("at end")
            check("never became the front app", !becameFront && NSWorkspace.shared.frontmostApplication?.processIdentifier != ProcessInfo.processInfo.processIdentifier)
            check("restored", model.note == note)
            check("battery readable: \(Battery.read().map { "\($0.percent)%" } ?? "none")", Battery.read() != nil)
            if let volume {
                Volume.set(volume)   // whatever happened above, the person gets their level back
                await wait(0.5)
                check("volume is back at \(Int((volume * 100).rounded()))", abs((Volume.get() ?? -1) - volume) < 0.01)
            }
            if let light {
                Brightness.set(light)
                await wait(0.3)
                check("brightness is back", abs((Brightness.get() ?? -1) - light) < 0.02)
            }
            fflush(stdout)
            exit(failed == 0 ? 0 : 1)
        }
    }
}
