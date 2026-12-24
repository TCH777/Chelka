import AppKit
import NotchCore

/// A player embedded from another site reports only that site's address. The page's own name is the title of the browser window
/// in which it was started; it is remembered, since the person may go on to another tab.
@MainActor
final class PageNames {
    private var known: [String: String] = [:]

    func name(for t: PlayerInfo) -> String? {
        guard let app = t.app, PageTitle.browsers.contains(app) else { return nil }
        guard PageTitle.isAddress(t.title) else { return t.artist.isEmpty ? PageTitle.clean(t.title) : nil }
        let key = "\(app) \(t.id ?? "") \(t.title) \(Int(t.duration ?? 0))"
        if let n = known[key] { return n }
        guard let w = Self.window(of: app) else { return nil }
        if known.count > 50 { known = [:] }
        known[key] = PageTitle.clean(w)
        return known[key]
    }
    private static func window(of app: String) -> String? {
        guard AXIsProcessTrusted(), let r = NSRunningApplication.runningApplications(withBundleIdentifier: app).first else { return nil }
        func at(_ e: AXUIElement, _ n: String) -> CFTypeRef? {
            AXUIElementSetMessagingTimeout(e, 0.3)   // a busy browser must not hold up the notch
            var v: CFTypeRef?
            return AXUIElementCopyAttributeValue(e, n as CFString, &v) == .success ? v : nil
        }
        // The main window is given even when it is on another desktop. A full-screen video has a window without a title.
        let a = AXUIElementCreateApplication(r.processIdentifier)
        let main = at(a, kAXMainWindowAttribute).flatMap { CFGetTypeID($0) == AXUIElementGetTypeID() ? [$0 as! AXUIElement] : nil } ?? []
        return (main + (at(a, kAXWindowsAttribute) as? [AXUIElement] ?? [])).lazy.compactMap { at($0, kAXTitleAttribute) as? String }
            .first { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
    }
}
