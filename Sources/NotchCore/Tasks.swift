import Foundation

public enum TaskState: String, Codable, Sendable { case running, waiting, done, failed }
public enum TaskKind: String, Codable, Sendable {
    case claude, codex, command, download, timer
    public var isAgent: Bool { self == .claude || self == .codex }
}

public struct TaskEvent: Codable, Equatable, Sendable {
    public var id: String
    public var kind: TaskKind
    public var title: String
    public var detail: String?
    public var state: TaskState?      // nil removes the task
    public var app: String?           // bundle id to bring forward on click
    public var link: String?          // chat to open on click
    public var note: String?          // why it failed
    public var resume: Bool           // work goes on: never restarts a finished or dismissed task
    public init(id: String, kind: TaskKind, title: String, detail: String? = nil,
                state: TaskState?, app: String? = nil, link: String? = nil, note: String? = nil, resume: Bool = false) {
        self.id = id; self.kind = kind; self.title = title; self.detail = detail
        self.state = state; self.app = app; self.link = link; self.note = note; self.resume = resume
    }
}

public struct TaskItem: Identifiable, Equatable, Sendable {
    public var id: String, kind: TaskKind, title: String, detail: String?, app: String?
    public var link: String?, note: String?
    public var state: TaskState
    public var since: Date, updated: Date
}

public struct TaskStore: Sendable {
    public static let keepFinished: TimeInterval = 120, keepClaude: TimeInterval = 600, stale: TimeInterval = 1800, notableAfter: TimeInterval = 10
    private var byID: [String: TaskItem] = [:]
    private var dismissed: Set<String> = []
    public init() {}

    /// Waiting for the user first, then running, then finished.
    public var items: [TaskItem] {
        func rank(_ s: TaskState) -> Int { s == .waiting ? 0 : s == .running ? 1 : 2 }
        return byID.values.sorted { (rank($0.state), $0.since, $0.id) < (rank($1.state), $1.since, $1.id) }
    }

    /// Returns true when the panel should open to show the change.
    public mutating func apply(_ e: TaskEvent, at now: Date) -> Bool {
        guard let state = e.state else { remove(e.id); return false }
        let old = byID[e.id]
        let active = old.map { $0.state == .running || $0.state == .waiting } ?? false
        // An unknown task is one that began before Chelka was started.
        if e.resume, !active, (old != nil && old!.state != .failed) || dismissed.contains(e.id) { return false }
        dismissed.remove(e.id)
        let finished = state == .done || state == .failed
        if state == .done, !active, e.kind.isAgent { return false }
        byID[e.id] = TaskItem(id: e.id, kind: e.kind, title: e.title, detail: e.detail, app: e.app ?? old?.app,
                              link: e.link ?? old?.link, note: e.note,
                              state: state, since: active ? old!.since : now, updated: now)
        switch state {
        case .running: return false
        case .waiting: return old?.state != .waiting
        case .failed: return true
        case .done: return !active || now.timeIntervalSince(old!.since) >= Self.notableAfter
        }
    }

    public mutating func remove(_ id: String) { byID[id] = nil; dismissed.insert(id) }

    /// Claude sends nothing when interrupted, so its silent tasks are dropped eventually.
    public mutating func expire(at now: Date) {
        byID = byID.filter { _, i in
            let age = now.timeIntervalSince(i.updated)
            switch i.state {
            case .done, .failed: return age < (i.kind.isAgent ? Self.keepClaude : Self.keepFinished)
            case .running, .waiting: return !i.kind.isAgent || age < Self.stale
            }
        }
    }
}

/// The desktop app's chat a hook came from.
public struct ClaudeChatRef: Sendable {
    public var id: String, title: String?
    public init(id: String, title: String?) { self.id = id; self.title = title }
    static let prefix = "claude://claude.ai/epitaxy/"
    public static func url(_ s: String) -> URL? {
        guard let (p, _) = [(prefix, "local_"), (remote, "session_"), (remote, "cse_")].first(where: { s.hasPrefix($0.0 + $0.1) }),
              s.dropFirst(p.count).allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") }) else { return nil }
        return URL(string: s)
    }
    /// Chats on other computers and in the cloud.
    static let remote = "claude://claude.ai/code/"
    public static func link(in pasted: String) -> String? {
        guard let r = pasted.range(of: #"(session|cse|local)_[A-Za-z0-9_-]+"#, options: .regularExpression) else { return nil }
        let id = String(pasted[r])
        return (id.hasPrefix("local_") ? prefix : remote) + id
    }
}

public enum ClaudeHook {
    public static func event(from data: Data, app: String?, chat: ClaudeChatRef? = nil) -> TaskEvent? {
        guard let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let name = j["hook_event_name"] as? String, let session = j["session_id"] as? String else { return nil }
        let folder = ((j["cwd"] as? String) ?? "").split(separator: "/").last.map(String.init)
        let project = folder.flatMap { $0.hasPrefix("scratch-") ? nil : $0 }
        func make(_ s: TaskState?, note: String? = nil, resume: Bool = false) -> TaskEvent {
            TaskEvent(id: "claude-" + session, kind: .claude, title: chat?.title ?? project ?? "Claude Code",
                      detail: chat?.title != nil ? (project ?? "Claude Code") : project == nil ? nil : "Claude Code",
                      state: s, app: app, link: chat.map { ClaudeChatRef.prefix + $0.id }, note: note, resume: resume)
        }
        switch name {
        case "UserPromptSubmit": return make(.running)
        case "PostToolUse", "PostToolUseFailure": return make(.running, resume: true)
        case "PermissionRequest": return make(.waiting)
        case "PreToolUse": return j["tool_name"] as? String == "AskUserQuestion" ? make(.waiting) : nil
        case "Notification":
            let type = j["notification_type"] as? String
            return type == "permission_prompt" || type == "elicitation_dialog" ? make(.waiting) : nil
        case "Stop": return make(.done)
        case "StopFailure":
            return make(.failed, note: ClaudeError.describe(j["error"] as? String ?? "", message: j["last_assistant_message"] as? String))
        case "SessionEnd", "Interrupt": return make(nil)
        default: return nil
        }
    }
}

/// Compares listings of the Downloads folder.
public struct DownloadTracker: Sendable {
    static let partial = [".crdownload", ".download", ".part"]
    private var known: Set<String>, active: Set<String> = []
    public init(initial: Set<String>) { known = initial }

    static func stem(_ n: String) -> String? { partial.first { n.hasSuffix($0) }.map { String(n.dropLast($0.count)) } }

    public mutating func update(_ names: Set<String>) -> [TaskEvent] {
        var out: [TaskEvent] = []
        let added = names.subtracting(known)
        var arrived = added.filter { Self.stem($0) == nil && !$0.hasPrefix(".") }.sorted()
        for p in active.subtracting(names).sorted() {
            active.remove(p)
            let stem = Self.stem(p)!
            var final: String?
            if names.contains(stem) { final = stem; arrived.removeAll { $0 == stem } }
            else if !arrived.isEmpty { final = arrived.removeFirst() }
            out.append(TaskEvent(id: "download-" + p, kind: .download, title: final ?? stem, detail: "Загрузка",
                                 state: final == nil ? nil : .done))
        }
        for p in added.filter({ Self.stem($0) != nil }).sorted() {
            active.insert(p)
            let stem = Self.stem(p)!
            let unnamed = p.hasSuffix(".crdownload") && stem.rangeOfCharacter(from: .decimalDigits) != nil && !stem.contains(".")
            out.append(TaskEvent(id: "download-" + p, kind: .download, title: unnamed ? "Файл" : stem,
                                 detail: "Загрузка", state: .running))
        }
        known = names
        return out
    }
}
