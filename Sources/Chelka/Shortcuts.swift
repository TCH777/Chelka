import AppKit
import Carbon.HIToolbox
import SwiftUI

struct Shortcut: Equatable {
    enum Action: Int, CaseIterable { case panel = 1, chat = 2, screenshot = 3 }
    var code: UInt32, mods: UInt32

    static func saved(_ a: Action) -> Shortcut {
        if let v = UserDefaults.standard.array(forKey: "shortcut.\(a.rawValue)") as? [Int], v.count == 2, v[0] >= 0, v[1] >= 0 {
            return Shortcut(code: UInt32(v[0]), mods: UInt32(v[1]))
        }
        return Shortcut(code: UInt32([.panel: kVK_ANSI_N, .chat: kVK_ANSI_C, .screenshot: kVK_ANSI_S][a]!), mods: UInt32(controlKey | optionKey))
    }
    func save(_ a: Action) { UserDefaults.standard.set([Int(code), Int(mods)], forKey: "shortcut.\(a.rawValue)") }

    /// Without Control, Option or Command a plain key would stop working everywhere; F-keys are fine alone.
    init?(_ e: NSEvent) {
        let f = e.modifierFlags
        var m = 0
        if f.contains(.control) { m |= controlKey }
        if f.contains(.option) { m |= optionKey }
        if f.contains(.shift) { m |= shiftKey }
        if f.contains(.command) { m |= cmdKey }
        guard m & (controlKey | optionKey | cmdKey) != 0 || Self.functionKeys[Int(e.keyCode)] != nil else { return nil }
        code = UInt32(e.keyCode)
        mods = UInt32(m)
    }
    init(code: UInt32, mods: UInt32) { self.code = code; self.mods = mods }

    var label: String {
        let m = Int(mods)
        return (m & controlKey != 0 ? "⌃" : "") + (m & optionKey != 0 ? "⌥" : "") + (m & shiftKey != 0 ? "⇧" : "")
            + (m & cmdKey != 0 ? "⌘" : "") + (Self.functionKeys[Int(code)] ?? Self.special[Int(code)] ?? Self.letter(code))
    }
    private static let functionKeys = [kVK_F1: "F1", kVK_F2: "F2", kVK_F3: "F3", kVK_F4: "F4", kVK_F5: "F5", kVK_F6: "F6", kVK_F7: "F7",
                                       kVK_F8: "F8", kVK_F9: "F9", kVK_F10: "F10", kVK_F11: "F11", kVK_F12: "F12", kVK_F13: "F13",
                                       kVK_F14: "F14", kVK_F15: "F15", kVK_F16: "F16", kVK_F17: "F17", kVK_F18: "F18", kVK_F19: "F19"]
    private static let special = [kVK_Space: "Пробел", kVK_Return: "↩", kVK_Tab: "⇥", kVK_Delete: "⌫", kVK_UpArrow: "↑",
                                  kVK_DownArrow: "↓", kVK_LeftArrow: "←", kVK_RightArrow: "→"]
    /// The Latin letter on the key, whatever layout is active now.
    private static func letter(_ code: UInt32) -> String {
        guard let s = TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue(),
              let p = TISGetInputSourceProperty(s, kTISPropertyUnicodeKeyLayoutData) else { return "?" }
        let data = Unmanaged<CFData>.fromOpaque(p).takeUnretainedValue() as Data
        var dead: UInt32 = 0, n = 0, c = [UniChar](repeating: 0, count: 4)
        data.withUnsafeBytes { b in
            _ = UCKeyTranslate(b.bindMemory(to: UCKeyboardLayout.self).baseAddress!, UInt16(code), UInt16(kUCKeyActionDisplay), 0,
                               UInt32(LMGetKbdType()), OptionBits(kUCKeyTranslateNoDeadKeysBit), &dead, 4, &n, &c)
        }
        return n > 0 ? String(utf16CodeUnits: c, count: n).uppercased() : "?"
    }
}

@MainActor
final class Shortcuts: ObservableObject {
    @Published private(set) var current = Dictionary(uniqueKeysWithValues: Shortcut.Action.allCases.map { ($0, Shortcut.saved($0)) })
    @Published private(set) var recording: Shortcut.Action?
    @Published private(set) var problem: String?
    var onPress: (Shortcut.Action) -> Void = { _ in }
    private var refs: [Shortcut.Action: EventHotKeyRef] = [:]
    private var monitor: Any?

    func start() {
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, ctx in
            var id = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
                              MemoryLayout<EventHotKeyID>.size, nil, &id)
            let me = Unmanaged<Shortcuts>.fromOpaque(ctx!).takeUnretainedValue(), n = Int(id.id)
            MainActor.assumeIsolated { if let a = Shortcut.Action(rawValue: n) { me.onPress(a) } }
            return noErr
        }, 1, &spec, Unmanaged.passUnretained(self).toOpaque(), nil)
        Shortcut.Action.allCases.forEach { register($0) }
    }

    @discardableResult private func register(_ a: Shortcut.Action) -> Bool {
        if let r = refs.removeValue(forKey: a) { UnregisterEventHotKey(r) }
        guard let s = current[a] else { return false }
        var r: EventHotKeyRef?
        let status = RegisterEventHotKey(s.code, s.mods, EventHotKeyID(signature: 0x4348_4C4B, id: UInt32(a.rawValue)),
                                         GetApplicationEventTarget(), 0, &r)
        refs[a] = r
        if status != noErr { NSLog("Chelka shortcut %@ status %d", s.label, status) }
        return status == noErr
    }

    /// Our own shortcuts are released meanwhile, so that they can be pressed too.
    func record(_ a: Shortcut.Action) {
        cancel()
        refs.values.forEach { UnregisterEventHotKey($0) }
        refs = [:]
        problem = nil
        recording = a
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
            MainActor.assumeIsolated { self?.pressed(e) }
            return nil
        }
    }
    private func pressed(_ e: NSEvent) {
        guard let a = recording else { return }
        if Int(e.keyCode) == kVK_Escape { cancel(); return }
        guard let s = Shortcut(e) else { problem = "Добавьте ⌃, ⌥ или ⌘"; return }
        if current.contains(where: { $0.key != a && $0.value == s }) { problem = "\(s.label) уже занято другим действием"; return }
        set(s, for: a)
    }
    func set(_ s: Shortcut, for a: Shortcut.Action) {
        let old = current[a]
        current[a] = s
        problem = nil
        if register(a) { s.save(a) } else { problem = "\(s.label) занято системой или другой программой"; current[a] = old }
        cancel()
    }
    func cancel() {
        guard recording != nil else { return }
        recording = nil
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        Shortcut.Action.allCases.forEach { register($0) }
    }
}

struct ShortcutsView: View {
    @ObservedObject var keys: Shortcuts
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            row(.chat, "Спросить Claude")
            row(.screenshot, "Снимок экрана для Claude")
            row(.panel, "Открыть чёлку")
            Text(keys.problem ?? (keys.recording == nil ? "Нажмите на сочетание, чтобы заменить его" : "Нажмите новое сочетание. Esc — отмена"))
                .font(.system(size: 11)).foregroundStyle(keys.problem == nil ? Color.secondary : .orange)
        }
    }
    private func row(_ a: Shortcut.Action, _ title: String) -> some View {
        HStack {
            Text(title).font(.system(size: 13))
            Spacer()
            Button { keys.recording == a ? keys.cancel() : keys.record(a) } label: {
                Text(keys.recording == a ? "Жду клавиши…" : keys.current[a]?.label ?? "").foregroundStyle(keys.recording == a ? .orange : .white)
            }
        }
    }
}
