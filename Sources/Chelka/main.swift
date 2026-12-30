import AppKit
import NotchCore

let taskChannel = Notification.Name("local.chelka.task")
let demoChannel = Notification.Name("local.chelka.demo-meeting")
let args = CommandLine.arguments

func post(_ e: TaskEvent) {
    guard let d = try? JSONEncoder().encode(e), let s = String(data: d, encoding: .utf8) else { return }
    DistributedNotificationCenter.default().postNotificationName(taskChannel, object: s, userInfo: nil,
                                                                 deliverImmediately: true)
}
let callerApp = ProcessInfo.processInfo.environment["__CFBundleIdentifier"]

/// The desktop app names its chat in the environment and keeps the title in its own session file.
func desktopChat() -> ClaudeChatRef? {
    guard let id = ProcessInfo.processInfo.environment["CLAUDE_CODE_HOST_SESSION_ID"], id.hasPrefix("local_"), !id.contains("/") else { return nil }
    let fm = FileManager.default
    let base = fm.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Claude/claude-code-sessions")
    func list(_ u: URL) -> [URL] { (try? fm.contentsOfDirectory(at: u, includingPropertiesForKeys: nil)) ?? [] }
    let file = list(base).flatMap(list).map { $0.appendingPathComponent(id + ".json") }.first { fm.fileExists(atPath: $0.path) }
    let j = file.flatMap { try? Data(contentsOf: $0) }.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
    let title = (j?["title"] as? String).flatMap { $0.isEmpty ? nil : String($0.prefix(80)) }
    return ClaudeChatRef(id: id, title: title)
}

switch args.dropFirst().first {
case "claude-hook":
    if let e = ClaudeHook.event(from: FileHandle.standardInput.readDataToEndOfFile(), app: callerApp, chat: desktopChat()) { post(e) }
    exit(0)
case "codex-hook":   // Codex takes any output for an answer, so it prints nothing
    if let e = CodexHook.event(from: FileHandle.standardInput.readDataToEndOfFile(), app: callerApp, title: Connections.codexTitle) { post(e) }
    exit(0)
case "connect", "disconnect":   // connect|disconnect <claude|codex>
    guard let a = args.dropFirst(2).first.flatMap(Agent.init) else { exit(64) }
    MainActor.assumeIsolated {
        do { try Connections.set(a, args[1] == "connect"); print(Connections.isOn(a) ? "on" : "off") } catch { print("не получилось: \(error)"); exit(1) }
    }
    exit(0)
case "post":   // post <running|waiting|done|failed|remove> <id> <title> [detail]
    guard args.count >= 5 else { exit(64) }
    post(TaskEvent(id: "cmd-" + args[3], kind: .command, title: args[4], detail: args.count > 5 ? args[5] : nil,
                   state: TaskState(rawValue: args[2]), app: callerApp))
    exit(0)
case "demo-meeting":
    DistributedNotificationCenter.default().postNotificationName(demoChannel, object: nil, userInfo: nil, deliverImmediately: true)
    exit(0)
case "login-item":   // login-item [on|off]
    MainActor.assumeIsolated { if ["on", "off"].contains(args.last) { AppMenu.setLogin(args.last == "on") }; print(AppMenu.loginEnabled ? "on" : "off") }
    exit(0)
case "cloud-setup":   // prints the script for the cloud environment
    MainActor.assumeIsolated { print(CloudWatcher.setupScript() ?? "") }
    exit(0)
case "windows-setup":   // prints the installer for a Windows PC; the BOM lets old PowerShell read Cyrillic
    MainActor.assumeIsolated { print("\u{FEFF}" + (CloudWatcher.setupScript("windows-setup.template", "ps1") ?? "")) }
    exit(0)
case "--trello-check":   // the whole path against a made-up Trello: no network, no Keychain
    MainActor.assumeIsolated { Trello.check() }
case "--player-check":   // what the notch shows for the current track; launched by `open` too
    MainActor.assumeIsolated {
        let c = PlayerController()
        c.onChange = { t, _ in print(t.map { "\($0.title) | \($0.artist) | \($0.app ?? "-") | \($0.playing)" } ?? "nothing"); fflush(stdout) }
        c.start()
        RunLoop.main.run(until: Date() + 3)
    }
    exit(0)
case "--screen-check":   // launched by `open`, so that the answer is about Chelka and not the terminal
    let f = NSTemporaryDirectory() + "chelka-check.png", p = Process(), e = Pipe()
    p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture"); p.arguments = ["-x", "-R0,0,8,8", f]; p.standardError = e
    try? p.run(); p.waitUntilExit()
    print("allowed", CGPreflightScreenCaptureAccess(), "file", FileManager.default.fileExists(atPath: f), String(decoding: e.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self))
    try? FileManager.default.removeItem(atPath: f)
    exit(0)
case "--snapshot" where args.count > 2:
    _ = NSApplication.shared
    MainActor.assumeIsolated { Snapshot.write(to: args[2]) }
    exit(0)
default: break
}

signal(SIGPIPE, SIG_IGN)
let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let controller = MainActor.assumeIsolated { NotchController() }
MainActor.assumeIsolated { controller.start() }
if let i = args.firstIndex(of: "--link-todos"), args.count > i + 2 {   // <file with [{"title"}]> <chat name>: never adds anything
    let list = (try? JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: args[i + 1])))) as? [[String: String]] ?? []
    let name = args[i + 2]
    MainActor.assumeIsolated {
        let todos = Todos()
        todos.ready { todos.reload() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
            MainActor.assumeIsolated {
                let titles = Set(list.compactMap { $0["title"] }), mine = todos.items.filter { titles.contains($0.title) && $0.chat == nil }
                print("open \(todos.items.count), linked \(mine.filter { todos.link($0, to: name) }.count) of \(mine.count)")
                exit(0)
            }
        }
    }
    app.run()
}
if !args.contains("--selftest"), !UserDefaults.standard.bool(forKey: "screen.asked") {   // once, not at every start
    UserDefaults.standard.set(true, forKey: "screen.asked")
    DispatchQueue.main.asyncAfter(deadline: .now() + 1) { Screenshot.askAccess() }
}
if !args.contains("--selftest") {
    MainActor.assumeIsolated {
        controller.model.chat.restore()
        controller.model.trello.start()
        VolumeKeys.shared.start()
        if !VolumeKeys.allowed, !UserDefaults.standard.bool(forKey: "volumeKeys.asked") {   // once; later from the menu
            UserDefaults.standard.set(true, forKey: "volumeKeys.asked")
            VolumeKeys.ask()
        }
    }
}
if args.contains("--selftest") { MainActor.assumeIsolated { controller.selfTest(chat: args.contains("--chat")) } }
app.run()
