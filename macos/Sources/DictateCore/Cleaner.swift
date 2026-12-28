import Foundation

public struct Replacement: Codable, Equatable, Identifiable, Sendable {
    public var id = UUID()
    public var from: String
    public var to: String
    public init(from: String, to: String) {
        self.from = from
        self.to = to
    }
}

/// Makes clean text out of what was heard. The order of the steps matters; see docs/design.md.
public struct Cleaner: Sendable {
    public var language: String
    public var dropsFillers: Bool
    public var obeysCommands: Bool
    public var endsWithSpace: Bool
    public var words: [String]
    public var replacements: [Replacement]

    public init(language: String, dropsFillers: Bool = true, obeysCommands: Bool = true, endsWithSpace: Bool = false, words: [String] = [], replacements: [Replacement] = []) {
        self.language = language
        self.dropsFillers = dropsFillers
        self.obeysCommands = obeysCommands
        self.endsWithSpace = endsWithSpace
        self.words = words
        self.replacements = replacements
    }

    /// Empty when nothing is left.
    public func clean(_ heard: String) -> String {
        var t = heard.replacingOccurrences(of: "\r\n", with: "\n")
        if dropsFillers { t = withoutFillers(t) }
        if obeysCommands { t = withCommands(t) }
        t = withOwnWords(t)
        t = tidy(t)
        t = withCapitals(t)
        if endsWithSpace, let last = t.last, !last.isWhitespace { t += " " }
        return t
    }

    // MARK: Languages

    private var code: String { String(language.prefix { $0 != "-" && $0 != "_" }).lowercased() }

    /// “um” is a word in German, so each language has only its own.
    private var fillers: String? {
        switch code {
        case "en": "u+m+|u+h+m*|e+rm+"
        case "de": "ä+h+m*|ö+h+m*"
        case "fr": "e+u+h+|h+e+u+"
        case "es", "it": "e+h+m+|u+h*m+"
        default: nil
        }
    }

    private struct Command { let words, gives: String }
    private var commands: [Command] {
        switch code {
        case "en": [.init(words: "new paragraph", gives: "\n\n"), .init(words: "new ?line", gives: "\n"), .init(words: "full stop", gives: "."), .init(words: "question mark", gives: "?"), .init(words: "exclamation (?:mark|point)", gives: "!")]
        case "de": [.init(words: "neuer absatz", gives: "\n\n"), .init(words: "neue zeile", gives: "\n"), .init(words: "fragezeichen", gives: "?"), .init(words: "ausrufe?zeichen", gives: "!")]
        case "fr": [.init(words: "nouveau paragraphe", gives: "\n\n"), .init(words: "(?:nouvelle|à la) ligne", gives: "\n"), .init(words: "point d['’]interrogation", gives: "?"), .init(words: "point d['’]exclamation", gives: "!")]
        case "es": [.init(words: "nuevo párrafo", gives: "\n\n"), .init(words: "nueva línea", gives: "\n"), .init(words: "signo de interrogación", gives: "?"), .init(words: "signo de exclamación", gives: "!")]
        case "it": [.init(words: "nuovo paragrafo", gives: "\n\n"), .init(words: "a capo|nuova riga", gives: "\n"), .init(words: "punto interrogativo", gives: "?"), .init(words: "punto esclamativo", gives: "!")]
        default: []
        }
    }

    /// After one of these, “new line” is something talked about and not a command.
    private var articles: Set<String> {
        switch code {
        case "en": ["a", "an", "the", "this", "that", "another", "each", "every", "any", "our", "my", "your", "his", "her", "their", "its", "no", "one", "brand", "whole", "with", "of", "to"]
        case "de": ["ein", "eine", "einen", "einem", "einer", "der", "die", "das", "den", "dem", "diese", "dieser", "diesen", "jede", "jeder", "kein", "keine", "unsere", "meine", "mein"]
        case "fr": ["un", "une", "le", "la", "les", "ce", "cette", "chaque", "de", "notre", "ma", "mon"]
        case "es": ["un", "una", "el", "la", "este", "esta", "cada", "de", "nuestra", "mi"]
        case "it": ["un", "una", "il", "la", "questo", "questa", "ogni", "di", "nostra", "mia"]
        default: []
        }
    }
    private var of: String { ["en": "of", "de": "von", "fr": "de", "es": "de", "it": "di"][code] ?? "of" }

    // MARK: Steps

    private static let edgeBefore = #"(?<![\p{L}\p{N}'’\-])"#, edgeAfter = #"(?![\p{L}\p{N}'’\-])"#
    private static let ends: Set<Character> = [".", "!", "?", "…"]
    private static let marks: Set<Character> = [",", ".", "!", "?", "…", ";", ":"]

    private static func regex(_ words: String) -> NSRegularExpression? {
        try? NSRegularExpression(pattern: edgeBefore + "(?:" + words + ")" + edgeAfter, options: .caseInsensitive)
    }

    /// Walks from match to match; `handle` gets what comes before and after and returns the new two parts, or nil to leave the match alone.
    private static func walk(_ text: String, _ words: String, _ handle: (_ before: String, _ match: String, _ after: String) -> (String, String)?) -> String {
        guard let regex = regex(words) else { return text }
        var done = "", rest = text
        while true {
            // Together, so that the edges are seen across the cut
            let whole = done + rest
            let from = NSRange(whole.index(whole.startIndex, offsetBy: done.count)..., in: whole)
            guard let m = regex.firstMatch(in: whole, options: [.withTransparentBounds, .withoutAnchoringBounds], range: from), let r = Range(m.range, in: whole) else { return whole }
            let before = String(whole[..<r.lowerBound]), after = String(whole[r.upperBound...])
            if let (b, a) = handle(before, String(whole[r]), after) { done = b; rest = a } else { done = String(whole[..<r.upperBound]); rest = after }
        }
    }

    private static func trimEnd(_ s: String, _ drop: (Character) -> Bool) -> String { var s = s; while let c = s.last, drop(c) { s.removeLast() }; return s }
    private static func isGap(_ c: Character) -> Bool { c == " " || c == "\u{A0}" || c == "\u{202F}" }

    private func withoutFillers(_ text: String) -> String {
        guard let fillers else { return text }
        return Self.walk(text, fillers) { before, match, after in
            if match.count > 1, match == match.uppercased() { return nil }     // UM, the university
            let b = Self.trimEnd(before, Self.isGap)
            let mark = after.prefix { Self.marks.contains($0) }
            let a = String(after.dropFirst(mark.count).drop(while: Self.isGap))
            let start = b.isEmpty || b.last!.isNewline || Self.ends.contains(b.last!)
            if start { return (b.isEmpty || b.last!.isNewline ? b : b + " ", a) }
            if let end = mark.first(where: { Self.ends.contains($0) }) { return (Self.trimEnd(b) { $0 == "," } + String(end) + (a.isEmpty || a.first!.isNewline ? "" : " "), a) }
            let both = b.last == "," && mark.first == ","
            return ((both ? String(b.dropLast()) : b) + (a.isEmpty ? "" : " "), a)
        }
    }

    private func withCommands(_ text: String) -> String {
        commands.reduce(text) { text, command in
            let breaks = command.gives.first == "\n"
            return Self.walk(text, command.words) { before, _, after in
                let b = Self.trimEnd(before, Self.isGap)
                let previous = b.split { !$0.isLetter }.last.map { $0.lowercased() } ?? ""
                if b.last?.isLetter == true, articles.contains(previous) { return nil }
                let mark = after.prefix { Self.marks.contains($0) }
                let a = String(after.dropFirst(mark.count).drop(while: Self.isGap))
                if breaks {
                    if mark.isEmpty, a.lowercased().hasPrefix(of + " ") { return nil }
                    return (Self.trimEnd(b) { $0 == "," } + command.gives, a)
                }
                guard b.contains(where: \.isLetter), b.last?.isNewline != true else { return nil }
                return (Self.trimEnd(b) { Self.marks.contains($0) || Self.isGap($0) } + command.gives + (a.isEmpty || a.first!.isNewline ? "" : " "), a)
            }
        }
    }

    private func withOwnWords(_ text: String) -> String {
        var to: [String: String] = [:]
        func key(_ s: String) -> String { s.split(whereSeparator: \.isWhitespace).joined(separator: " ").lowercased() }
        for w in words where !key(w).isEmpty { to[key(w)] = w.trimmingCharacters(in: .whitespacesAndNewlines) }
        for r in replacements where !key(r.from).isEmpty { to[key(r.from)] = r.to }
        guard !to.isEmpty else { return text }
        let all = to.keys.sorted { ($0.count, $0) > ($1.count, $1) }.map { NSRegularExpression.escapedPattern(for: $0).replacingOccurrences(of: " ", with: #"\s+"#) }
        guard let regex = try? NSRegularExpression(pattern: #"(?<![\p{L}\p{N}])(?:"# + all.joined(separator: "|") + #")(?![\p{L}\p{N}])"#, options: .caseInsensitive) else { return text }
        var out = "", at = text.startIndex
        for m in regex.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
            guard let r = Range(m.range, in: text) else { continue }
            out += text[at..<r.lowerBound] + (to[key(String(text[r]))] ?? String(text[r]))
            at = r.upperBound
        }
        return out + text[at...]
    }

    /// One space between words, none around line breaks or at the ends.
    private func tidy(_ text: String) -> String {
        var out = text.replacingOccurrences(of: #"[ \t]+"#, with: " ", options: .regularExpression)
        out = out.replacingOccurrences(of: #" *\n *"#, with: "\n", options: .regularExpression)
        if code == "en" { out = out.replacingOccurrences(of: #" +([,.!?;:])(?=\s|$)"#, with: "$1", options: .regularExpression) }
        return out.trimmingCharacters(in: CharacterSet(charactersIn: " "))
    }

    private static let shortForms: Set<String> = ["mr", "mrs", "ms", "dr", "prof", "st", "vs", "etc", "approx", "ca", "bzw", "usw", "evtl", "inkl"]

    private func withCapitals(_ text: String) -> String {
        let own = Set((words + replacements.map(\.to)).flatMap { $0.split(whereSeparator: \.isWhitespace) }.map(String.init))
        var out = "", raise = true
        var i = text.startIndex
        while i < text.endIndex {
            let c = text[i]
            if c.isWhitespace {
                if c.isNewline { raise = true }
                out.append(c)
                i = text.index(after: i)
                continue
            }
            let end = text[i...].firstIndex(where: \.isWhitespace) ?? text.endIndex
            var token = String(text[i..<end])
            let core = token.trimmingCharacters(in: .punctuationCharacters)
            let keeps = own.contains(core) || core.dropFirst().contains(where: \.isUppercase) || core.contains { "@/.:".contains($0) }
            if raise, let first = token.firstIndex(where: { $0.isLetter || $0.isNumber }) {
                if !keeps { token.replaceSubrange(first...first, with: String(token[first]).uppercased(with: Locale(identifier: language))) }
                raise = false
            }
            let bare = Self.trimEnd(token) { "\"”’')»".contains($0) }
            if let last = bare.last, Self.ends.contains(last) {
                let word = bare.dropLast().lowercased().filter { $0.isLetter || $0 == "." }
                let short = last == "." && (word.contains(".") && !core.contains("@") && core.count < 6 || word.count == 1 && word != "i" || Self.shortForms.contains(word))
                raise = !short
            }
            out += token
            i = end
        }
        return out
    }
}
