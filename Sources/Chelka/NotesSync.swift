import Foundation
import NotchCore

/// Keeps one note in the Notes app up to date with the text typed in the notch.
final class NotesSync: @unchecked Sendable {
    private let queue = DispatchQueue(label: "local.chelka.notes")   // all state below is used only here
    private let d = UserDefaults.standard

    func save(_ text: String, startNew: Bool, _ done: @escaping @MainActor @Sendable (Bool) -> Void) {
        queue.async { [self] in
            let p = Process(), out = Pipe(), err = Pipe()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
            p.arguments = ["-e", NotesText.script, d.string(forKey: "notes.id") ?? "",
                           d.string(forKey: "notes.text") ?? "", NotesText.html(text)]
            p.standardOutput = out
            p.standardError = err
            var ok = false
            if (try? p.run()) != nil {
                let o = out.fileHandleForReading.readDataToEndOfFile(), e = err.fileHandleForReading.readDataToEndOfFile()
                p.waitUntilExit()
                if p.terminationStatus == 0, let r = NotesText.parse(String(decoding: o, as: UTF8.self)) {
                    ok = true
                    d.set(startNew ? nil : r.id, forKey: "notes.id")
                    d.set(startNew ? nil : r.text, forKey: "notes.text")
                } else { NSLog("Chelka notes: %@", String(decoding: e.suffix(200), as: UTF8.self)) }
            }
            let result = ok
            Task { @MainActor in done(result) }
        }
    }
    func forget() { queue.async { [self] in d.removeObject(forKey: "notes.id"); d.removeObject(forKey: "notes.text") } }
}
