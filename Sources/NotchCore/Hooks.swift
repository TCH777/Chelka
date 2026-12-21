import Foundation

/// An agent whose statuses Chelka can show, and the settings file its hooks live in.
public enum Agent: String, CaseIterable, Sendable {
    case claude, codex
    public var kind: TaskKind { self == .claude ? .claude : .codex }
    public var bundleID: String { self == .claude ? "com.anthropic.claudefordesktop" : "com.openai.codex" }
    public var file: String { self == .claude ? ".claude/settings.json" : ".codex/hooks.json" }
    var marker: String { "Chelka \(rawValue)-hook" }
    /// Codex trusts a hook by its exact text, so changing this asks the user to approve it again.
    var command: String {
        let p = "/Applications/Chelka.app/Contents/MacOS/Chelka"
        return "[ -x \(p) ] && \(p) \(rawValue)-hook || true"
    }
    var events: [String] {
        let common = ["UserPromptSubmit", "PostToolUse", "PermissionRequest", "Stop", "SessionEnd", "Interrupt"]
        return self == .codex ? common : common + ["PreToolUse", "PostToolUseFailure", "Notification", "StopFailure"]
    }

    public struct Unreadable: Error {}
    private func isOurs(_ h: Any) -> Bool { ((h as? [String: Any])?["command"] as? String)?.contains(marker) == true }
    private static func object(_ data: Data?) throws -> [String: Any] {
        guard let data, !data.allSatisfy({ [9, 10, 13, 32].contains($0) }) else { return [:] }
        guard let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw Unreadable() }
        return o
    }
    public func isConnected(_ data: Data?) -> Bool {
        guard let hooks = (try? Self.object(data))?["hooks"] as? [String: Any] else { return false }
        return events.allSatisfy { e in
            ((hooks[e] as? [[String: Any]]) ?? []).contains { (($0["hooks"] as? [Any]) ?? []).contains(where: isOurs) }
        }
    }
    /// The settings with our hooks added or taken out; everybody else's stay. Throws rather than guess at a file it cannot read.
    public func settings(from data: Data?, connected: Bool) throws -> Data {
        var root = try Self.object(data)
        if root["hooks"] != nil, !(root["hooks"] is [String: Any]) { throw Unreadable() }
        var hooks = root["hooks"] as? [String: Any] ?? [:]
        for (e, v) in hooks {
            guard let groups = v as? [[String: Any]] else {
                if events.contains(e) { throw Unreadable() }
                continue
            }
            let kept = groups.compactMap { g -> [String: Any]? in
                guard let hs = g["hooks"] as? [Any], hs.contains(where: isOurs) else { return g }
                var g = g
                let rest = hs.filter { !isOurs($0) }
                g["hooks"] = rest
                return rest.isEmpty ? nil : g
            }
            hooks[e] = kept.isEmpty && !groups.isEmpty ? nil : kept
        }
        if connected {
            for e in events {
                var g: [String: Any] = ["hooks": [["type": "command", "command": command, "timeout": ["SessionEnd", "Interrupt"].contains(e) ? 2 : 5] as [String: Any]]]
                if e == "PreToolUse" { g["matcher"] = "AskUserQuestion" }
                hooks[e] = (hooks[e] as? [[String: Any]] ?? []) + [g]
            }
        }
        root["hooks"] = hooks.isEmpty ? nil : hooks
        return try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
    }
}

public enum CodexHook {
    static let prefix = "codex://threads/"
    static func isThread(_ s: String) -> Bool { UUID(uuidString: s) != nil }
    public static func event(from data: Data, app: String?, title: (String) -> String?) -> TaskEvent? {
        guard let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any], j["agent_id"] as? String == nil,
              let name = j["hook_event_name"] as? String, let session = j["session_id"] as? String, isThread(session) else { return nil }
        let project = ((j["cwd"] as? String) ?? "").split(separator: "/").last.map(String.init)
        let states: [String: TaskState?] = ["UserPromptSubmit": .running, "PostToolUse": .running, "PermissionRequest": .waiting,
                                            "Stop": .done, "SessionEnd": nil, "Interrupt": nil]
        guard let state = states[name] else { return nil }
        let named = title(session)
        let inApp = app == nil || app == Agent.codex.bundleID
        return TaskEvent(id: "codex-" + session, kind: .codex, title: named ?? project ?? "Codex",
                         detail: named != nil && project != nil ? "Codex · \(project!)" : "Codex", state: state,
                         app: app ?? Agent.codex.bundleID, link: inApp ? prefix + session : nil, resume: name == "PostToolUse")
    }
}

/// Any local program can post a task, so only links to chats are ever opened.
public enum ChatLink {
    public static func url(_ s: String) -> URL? {
        s.hasPrefix(CodexHook.prefix) && CodexHook.isThread(String(s.dropFirst(CodexHook.prefix.count))) ? URL(string: s) : ClaudeChatRef.url(s)
    }
}
