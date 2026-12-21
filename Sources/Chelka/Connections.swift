import AppKit
import NotchCore
import SQLite3

@MainActor
enum Connections {
    static func file(_ a: Agent) -> URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(a.file).resolvingSymlinksInPath()
    }
    static func installed(_ a: Agent) -> Bool {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: a.bundleID) != nil
            || FileManager.default.fileExists(atPath: file(a).deletingLastPathComponent().path)
    }
    static func isOn(_ a: Agent) -> Bool { !hidden(a) && a.isConnected(try? Data(contentsOf: file(a))) }
    /// Also silences statuses from other computers and from chats that still run with the old settings.
    static func hidden(_ a: Agent) -> Bool { UserDefaults.standard.bool(forKey: "off." + a.rawValue) }

    static func set(_ a: Agent, _ on: Bool) throws {
        let f = file(a), fm = FileManager.default
        let old = fm.fileExists(atPath: f.path) ? try Data(contentsOf: f) : nil
        if on != a.isConnected(old) || !on {
            let new = try a.settings(from: old, connected: on)
            try fm.createDirectory(at: f.deletingLastPathComponent(), withIntermediateDirectories: true)
            let mode = (try? fm.attributesOfItem(atPath: f.path))?[.posixPermissions] ?? 0o600
            if let old {
                let copy = f.appendingPathExtension("before-chelka-switch")
                try old.write(to: copy, options: .atomic)
                try fm.setAttributes([.posixPermissions: mode], ofItemAtPath: copy.path)
            }
            if old != nil || on {
                try new.write(to: f, options: .atomic)
                try fm.setAttributes([.posixPermissions: mode], ofItemAtPath: f.path)
            }
        }
        UserDefaults.standard.set(!on, forKey: "off." + a.rawValue)
    }

    /// Codex keeps chat names in its own database, whose layout may change: then the folder name is shown.
    nonisolated static func codexTitle(_ id: String) -> String? {
        let dir = ProcessInfo.processInfo.environment["CODEX_HOME"].map { URL(fileURLWithPath: $0) }
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".codex")
        let all = (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []
        func version(_ n: String) -> Int? { n.hasPrefix("state_") && n.hasSuffix(".sqlite") ? Int(n.dropFirst(6).dropLast(7)) : nil }
        guard let n = all.filter({ version($0) != nil }).max(by: { version($0)! < version($1)! }) else { return nil }
        var db: OpaquePointer?, q: OpaquePointer?
        defer { sqlite3_finalize(q); sqlite3_close(db) }
        guard sqlite3_open_v2(dir.appendingPathComponent(n).path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else { return nil }
        sqlite3_busy_timeout(db, 300)
        guard sqlite3_prepare_v2(db, "select coalesce(nullif(name, ''), title) from threads where id = ?", -1, &q, nil) == SQLITE_OK else { return nil }
        sqlite3_bind_text(q, 1, id, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
        guard sqlite3_step(q) == SQLITE_ROW, let c = sqlite3_column_text(q, 0) else { return nil }
        let t = String(cString: c).split(whereSeparator: \.isNewline).first.map { String($0.prefix(80)).trimmingCharacters(in: .whitespaces) }
        return t?.isEmpty == false ? t : nil
    }
}
