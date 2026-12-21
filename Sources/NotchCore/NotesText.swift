import Foundation

public enum NotesText {
    /// Notes takes HTML; the first line becomes the note's title.
    public static func html(_ s: String) -> String {
        s.components(separatedBy: "\n").map { line in
            let e = line.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
                .replacingOccurrences(of: ">", with: "&gt;")
            return "<div>\(e.isEmpty ? "<br>" : e)</div>"
        }.joined()
    }
    /// Arguments: note id or "", its text as last saved, new HTML. Prints id, separator, text as Notes stores it.
    /// A note changed or deleted in Notes since then is left alone and a new one is made.
    public static let script = """
    on run argv
        set oldID to item 1 of argv
        set oldText to item 2 of argv
        set newBody to item 3 of argv
        tell application id "com.apple.Notes"
            set n to missing value
            if oldID is not "" then
                try
                    set c to note id oldID
                    set folderName to name of container of c
                    considering case, diacriticals, punctuation, white space
                        if (plaintext of c) is oldText and folderName is not in {"Recently Deleted", "Недавно удаленные", "Недавно удалённые"} then set n to c
                    end considering
                end try
            end if
            if n is missing value then
                set n to make new note with properties {body:newBody}
            else
                set body of n to newBody
            end if
            return (id of n) & (character id 31) & (plaintext of n)
        end tell
    end run
    """
    public static func parse(_ out: String) -> (id: String, text: String)? {
        let t = out.hasSuffix("\n") ? String(out.dropLast()) : out
        guard let i = t.firstIndex(of: "\u{1F}"), i != t.startIndex else { return nil }
        return (String(t[..<i]), String(t[t.index(after: i)...]))
    }
}
