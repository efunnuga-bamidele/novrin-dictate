import Foundation

/// Text as key presses.
public enum Typing {
    public enum Piece: Equatable, Sendable { case text(String), lineBreak }

    /// macOS takes no more than this with one key press.
    static let longest = 20

    /// Never cuts a character in two. A tab would jump to the next field, so it becomes a space, and other control characters go.
    public static func pieces(_ text: String, takesLines: Bool) -> [Piece] {
        var out: [Piece] = [], run = ""
        func flush() { if !run.isEmpty { out.append(.text(run)); run = "" } }
        func add(_ c: Character) {
            if run.utf16.count + c.utf16.count > longest { flush() }
            run.append(c)
        }
        var afterBreak = false
        for c in text {
            if c.isNewline {
                if takesLines { flush(); out.append(.lineBreak) } else if !afterBreak { add(" ") }
                afterBreak = true
                continue
            }
            if afterBreak, !takesLines, c == " " { continue }
            afterBreak = false
            if c == "\t" { add(" ") } else if !c.unicodeScalars.allSatisfy({ $0.properties.generalCategory == .control }) { add(c) }
        }
        flush()
        return out
    }
}
