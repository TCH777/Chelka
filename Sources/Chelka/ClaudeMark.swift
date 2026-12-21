import NotchCore
import SwiftUI

/// The mark of the agent a task belongs to.
struct AgentMark: View {
    private static let codex = NSWorkspace.shared.urlForApplication(withBundleIdentifier: Agent.codex.bundleID)
        .flatMap { NSImage(contentsOf: $0.appendingPathComponent("Contents/Resources/icon-codex-dark-color.png")) }
    var kind: TaskKind, size: CGFloat
    var body: some View {
        if kind == .claude { ClaudeMark(size: size) }
        else if let i = Self.codex { Image(nsImage: i).resizable().scaledToFit().frame(width: size * 1.25, height: size * 1.25).frame(width: size, height: size) }
        else { Image(systemName: "terminal").font(.system(size: size * 0.7)).foregroundStyle(.blue) }
    }
}

/// Claude's own mark, read from the installed Claude app rather than copied into this one.
struct ClaudeMark: View {
    static let clay = Color(red: 0.85, green: 0.47, blue: 0.34)
    private static let image: NSImage? = {
        let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.anthropic.claudefordesktop")
        let i = app.flatMap { NSImage(contentsOf: $0.appendingPathComponent("Contents/Resources/TrayIconTemplate@3x.png")) }
        i?.isTemplate = true
        return i
    }()
    var size: CGFloat, color = Self.clay
    var body: some View {
        if let i = Self.image { Image(nsImage: i).resizable().renderingMode(.template).scaledToFit().foregroundStyle(color).frame(width: size, height: size) }
        else { Image(systemName: "sparkle").font(.system(size: size * 0.75)).foregroundStyle(color) }
    }
}
