import AppKit
import Foundation
import Testing
@testable import DictateCore

@Suite struct CleanerTests {
    private func en(_ s: String, words: [String] = [], _ r: [(String, String)] = []) -> String { Cleaner(language: "en-GB", words: words, replacements: r.map(Replacement.init)).clean(s) }

    @Test(arguments: [
        ("um hello world", "Hello world"), ("Um, hello", "Hello"), ("this is, uh, a test", "This is a test"), ("I think, um. Then we go", "I think. Then we go"),
        ("Hello. Um. This is it", "Hello. This is it"), ("we uh need it", "We need it"), ("Well, um I see", "Well, I see"), ("I um, think so", "I think so"),
        ("umm uhh uhm erm yes", "Yes"), ("the drum and the summer", "The drum and the summer"), ("uh-huh, right", "Uh-huh, right"), ("She studies at UM now", "She studies at UM now"),
        ("um", ""), ("Um.", ""), ("Is it, uh?", "Is it?"),
    ]) func fillers(_ from: String, _ to: String) { #expect(en(from) == to) }

    @Test(arguments: [
        ("Hello world, new line this is.", "Hello world\nThis is."), ("It is done. New paragraph. Second, we go", "It is done.\n\nSecond, we go"),
        ("we need new tools full stop. We go", "We need new tools. We go"), ("Is that right question mark?", "Is that right?"), ("stop exclamation mark", "Stop!"),
        ("We have a new line of products", "We have a new line of products"), ("we start new line of work", "We start new line of work"), ("The new paragraph is good", "The new paragraph is good"),
        ("put a question mark there", "Put a question mark there"), ("three question marks", "Three question marks"), ("alpha newline beta New Line gamma", "Alpha\nBeta\nGamma"), ("one new line", "One new line"), ("new line", "\n"),
        ("he came to full stop at the lights", "He came to full stop at the lights"), ("the end of the period.", "The end of the period."),
    ]) func commands(_ from: String, _ to: String) { #expect(en(from) == to) }

    @Test(arguments: [
        ("hello. how are you? fine! good", "Hello. How are you? Fine! Good"), ("see novrin.org for more", "See novrin.org for more"), ("we met Dr. miller, i.e. the doctor", "We met Dr. miller, i.e. the doctor"),
        ("iPhone sales. iPhone is up", "iPhone sales. iPhone is up"), ("me@example.org is it", "me@example.org is it"), ("“hello” she said", "“Hello” she said"), ("wait… what", "Wait… What"),
        ("it costs 3.5 pounds", "It costs 3.5 pounds"), ("so am I. they know", "So am I. They know"),
    ]) func capitals(_ from: String, _ to: String) { #expect(en(from) == to) }

    @Test func ownWords() {
        #expect(en("i like novrin and NOVRIN", words: ["Novrin"]) == "I like Novrin and Novrin")
        #expect(en("npm is here", words: ["npm"]) == "npm is here")
        #expect(en("novrins", words: ["Novrin"]) == "Novrins")
        #expect(en("write c plus plus today", [("c plus plus", "C++")]) == "Write C++ today")
        #expect(en("omw now", [("omw", "on my way")]) == "on my way now")
    }
    @Test func replacementsDoNotChangeEachOther() {
        #expect(en("say cat and dog", [("cat", "dog"), ("dog", "cat")]) == "Say dog and cat")
        #expect(en("big apple pie", [("big apple", "New York"), ("big apple pie", "dessert"), ("apple", "pear")]) == "dessert")
        #expect(en("costs $1 a.b", [("a.b", "$1\\2")]) == "Costs $1 $1\\2")
        #expect(en("a  b", [("", "x"), (" ", "y")]) == "A b")
    }
    @Test func otherLanguages() {
        #expect(Cleaner(language: "de-DE").clean("ähm wir treffen uns um acht neue Zeile bis dann") == "Wir treffen uns um acht\nBis dann")
        #expect(Cleaner(language: "de-DE").clean("eine neue Zeile") == "Eine neue Zeile")
        #expect(Cleaner(language: "fr-FR").clean("euh bonjour à la ligne ça va ?") == "Bonjour\nÇa va ?")
        #expect(Cleaner(language: "es-ES").clean("hola nueva línea adiós") == "Hola\nAdiós")
        #expect(Cleaner(language: "it-IT").clean("ciao a capo come va") == "Ciao\nCome va")
        #expect(Cleaner(language: "ja-JP").clean("こんにちは。元気ですか") == "こんにちは。元気ですか")
    }
    @Test func switchedOff() {
        let c = Cleaner(language: "en-GB", dropsFillers: false, obeysCommands: false, endsWithSpace: true)
        #expect(c.clean("um new line yes") == "Um new line yes ")
        #expect(Cleaner(language: "en-GB", endsWithSpace: true).clean("yes new line") == "Yes\n")
        #expect(c.clean("") == "")
    }
    @Test func aLongTextIsQuick() {
        let start = ContinuousClock.now
        let long = String(repeating: "well um this is, uh, a sentence full stop. new line. ", count: 200)
        #expect(!en(long).lowercased().contains("uh"))
        #expect(ContinuousClock.now - start < .seconds(5))
    }
}

@Suite struct TypingTests {
    private func text(_ p: [Typing.Piece]) -> String { p.map { if case .text(let t) = $0 { t } else { "\n" } }.joined() }

    @Test func nothingIsLostOrCut() {
        let s = "Hello wörld 👩‍👩‍👧👩‍👩‍👧👩‍👩‍👧 e\u{301} “ß” 日本語のテキスト, and then some more words to cut."
        let p = Typing.pieces(s, takesLines: true)
        #expect(text(p) == s)
        for case .text(let t) in p { #expect(t.utf16.count <= 20 && !t.isEmpty) }
    }
    @Test func lineBreaks() {
        #expect(Typing.pieces("a\n\nb\r\nc", takesLines: true) == [.text("a"), .lineBreak, .lineBreak, .text("b"), .lineBreak, .text("c")])
        #expect(Typing.pieces("a\n\nb\n c", takesLines: false) == [.text("a b c")])
    }
    @Test func keysThatWouldDoSomething() {
        #expect(Typing.pieces("a\tb\u{1b}c\u{8}\u{7f}d\u{0}", takesLines: true) == [.text("a bcd")])
        #expect(Typing.pieces("", takesLines: true).isEmpty)
    }
    @MainActor @Test func theEventsCarryTheText() {
        let e = Typist.events(.text("Grüße 👋"))
        #expect(e.count == 2 && e.allSatisfy { $0.flags.isDisjoint(with: [.maskCommand, .maskControl, .maskAlternate, .maskShift]) })
        var length = 0, units = [UniChar](repeating: 0, count: 40)
        e[0].keyboardGetUnicodeString(maxStringLength: 40, actualStringLength: &length, unicodeString: &units)
        #expect(String(utf16CodeUnits: units, count: length) == "Grüße 👋")
        #expect(Typist.events(.lineBreak)[0].flags.contains(.maskShift))
    }
}

@Suite struct PiecesTests {
    @Test func finalPartsStay() {
        var p = Pieces()
        p.add("Good", final: false); p.add("Good morning", final: false)
        #expect(p.text == "Good morning")
        p.add("Good morning.", final: true); p.add(" Today", final: false)
        #expect(p.text == "Good morning. Today")
        p.add(" Today we go.", final: true)
        #expect(p.text == "Good morning. Today we go.")
    }
    @Test func theOlderRecogniserInBothItsWays() {
        var a = Pieces()       // starts again after a pause
        a.addWhole("Good morning", ends: true); a.addWhole("today", ends: false); a.addWhole("today we go", ends: true)
        #expect(a.text == "Good morning today we go")
        var b = Pieces()       // repeats everything
        b.addWhole("Good morning", ends: true); b.addWhole("Good morning today", ends: false); b.addWhole("Good morning today we go", ends: true)
        #expect(b.text == "Good morning today we go")
        var c = Pieces()       // repeats everything, with other commas
        c.addWhole("good morning everyone", ends: true); c.addWhole("Good morning, everyone. Today", ends: false)
        #expect(c.text == "Good morning, everyone. Today")
        var d = Pieces()
        d.addWhole("No", ends: true); d.addWhole("No I will stay", ends: true)
        #expect(d.text == "No No I will stay")
    }
}

/// Rules that hold for the code itself.
@Suite struct SourceTests {
    private var sources: [(name: String, text: String)] {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Sources")
        return FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil)!.compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" }.map { ($0.lastPathComponent, try! String(contentsOf: $0, encoding: .utf8)) }
    }
    @Test func nothingTalksToTheInternetOrDownloads() {
        #expect(sources.count > 8)
        for s in sources { for word in ["URLSession", "import Network", "NWConnection", "CFSocket", "NSURLConnection", "assetInstallationRequest", "downloadAndInstall", "WKWebView", "contentsOf: URL(string"] { #expect(!s.text.contains(word), "\(s.name): \(word)") } }
    }
    @Test func onlyOnePlaceListensAndNoneSavesSound() {
        for s in sources where s.name != "Microphone.swift" { for word in ["AVAudioEngine(", "installTap", "AVCaptureSession", "AVAudioRecorder"] { #expect(!s.text.contains(word), "\(s.name): \(word)") } }
        for s in sources { #expect(!s.text.contains("AVAudioFile"), "\(s.name)") }
    }
    @Test func theOlderRecogniserStaysOnTheMac() {
        let s = sources.first { $0.name == "LocalRecogniser.swift" }!.text
        #expect(s.components(separatedBy: "SFSpeechAudioBufferRecognitionRequest(").count == 2 && s.contains("request.requiresOnDeviceRecognition = true") && s.contains("recogniser.supportsOnDeviceRecognition else"))
    }
    @Test func theClipboardIsOnlyWritten() {
        for s in sources { for word in [".string(forType", ".data(forType", "pasteboardItems", "readObjects"] { #expect(!s.text.contains(word), "\(s.name): \(word)") } }
        // Nor does it press ⌘V
        #expect(!sources.first { $0.name == "Typist.swift" }!.text.contains("maskCommand"))
    }
}

@Suite struct SingleKeyTests {
    private let right = NSEvent.ModifierFlags(rawValue: NSEvent.ModifierFlags.option.rawValue | 0x40), left = NSEvent.ModifierFlags(rawValue: NSEvent.ModifierFlags.option.rawValue | 0x20)

    @Test func downAndUp() {
        var k = SingleKey(rightCommand: false)
        #expect(k.changed(right) == .down && k.changed(right) == nil && k.changed([]) == .up)
        #expect(k.changed(right) == .down && k.changed([]) == .up && k.changed([]) == nil && k.changed(right) == .down)
    }
    @Test func theLeftOneAndShortcutsAreNotIt() {
        var k = SingleKey(rightCommand: false)
        #expect(k.changed(left) == nil && k.changed([]) == nil)
        #expect(k.changed(right.union(.shift)) == nil && k.changed(right) == nil && k.changed([]) == nil && k.changed(right) == .down)
        #expect(k.changed(right.union(.command)) == .other && k.changed(right) == nil && k.changed([]) == nil && k.changed(right) == .down)
        #expect(k.changed(NSEvent.ModifierFlags(rawValue: right.rawValue | 0x20)) == .other)
    }
    @Test func rightCommand() {
        var k = SingleKey(rightCommand: true)
        #expect(k.changed(right) == nil && k.changed([]) == nil)
        #expect(k.changed(NSEvent.ModifierFlags(rawValue: NSEvent.ModifierFlags.command.rawValue | 0x10)) == .down)
    }
}
