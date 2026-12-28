#if DEBUG
import AppKit
import DictateCore

/// `NOVRIN_SELFTEST=<empty folder>` drives the whole app with made-up recognition results. Exit code 0 when everything was right.
/// No microphone, no real keys, no other app, no real clipboard. Keys are told to the app's own key watcher, not to macOS.
@MainActor enum SelfTest {
    private static var bad = 0, checks = 0
    private static func say(_ what: String, _ ok: Bool) { checks += 1; if !ok { bad += 1 }; print(ok ? "ok  " : "BAD ", what); fflush(stdout) }
    private static func expect(_ what: String, _ check: () -> Bool) async {
        let end = Date().addingTimeInterval(4)
        while !check(), Date() < end { try? await Task.sleep(for: .milliseconds(10)) }
        say(what, check())
    }

    static func runIfAsked(_ app: AppDelegate) -> Bool {
        guard Demo.environment["NOVRIN_SELFTEST"] != nil else { return false }
        Task { try? await Task.sleep(for: .seconds(50)); say("done within a minute", false); exit(1) }
        Task {
            await run(app)
            Demo.cleanUp()
            print(bad == 0 ? "ok   all \(checks) checks" : "BAD  \(bad) of \(checks) wrong")
            exit(bad == 0 ? 0 : 1)
        }
        return true
    }

    private static func run(_ app: AppDelegate) async {
        let t = app.tool!, d = t.dictation, to = Demo.destination, panel = t.panel
        let option = NSEvent.ModifierFlags(rawValue: NSEvent.ModifierFlags.option.rawValue | 0x40)
        panel.isInvisible = true
        t.start(listens: false)
        await expect("it knows the languages") { d.language == "en-GB" }
        say("nothing real is used", Demo.board != .general && to.front?.pid == -1)

        // As the keyboard would tell it
        say("a single key can be chosen", t.key.set(.rightOption))
        t.key.flags(option)
        say("the microphone waits a moment", !Demo.sound.isOn)
        await expect("holding the key listens") { d.phase == .listening && Demo.sound.isOn }
        await expect("the panel is there") { panel.window.isVisible }
        say("the panel never takes the keyboard", !panel.window.canBecomeKey && !panel.window.isKeyWindow && panel.window.ignoresMouseEvents)
        await expect("it shows what it hears") { d.heard.hasPrefix("um the garden") }
        say("nothing is typed yet", to.text.isEmpty)
        t.key.flags([])
        say("letting go switches the microphone off at once", !Demo.sound.isOn && d.phase == .working)
        await expect("clean text is typed") { to.text == "The garden meeting is on Friday at ten. Please bring the plans? " }
        await expect("the panel goes") { d.phase == .idle && !panel.window.isVisible }
        say("the clipboard was not touched", Demo.board.pasteboardIsEmpty)
        app.copyLast()
        say("Copy Last Text copies", !Demo.board.pasteboardIsEmpty)

        to.clear()
        t.key.flags(option)
        try? await Task.sleep(for: .milliseconds(60))
        t.key.flags([])
        try? await Task.sleep(for: .milliseconds(300))
        say("a quick tap does nothing", d.phase == .idle && to.text.isEmpty)
        t.key.flags(option)
        t.key.flags(option.union(.shift))
        try? await Task.sleep(for: .milliseconds(300))
        say("a shortcut with that key does nothing", d.phase == .idle)
        t.key.flags([])
        t.key.flags(option)
        await expect("listening again") { d.phase == .listening }
        t.key.flags(option.union(.command))
        say("another key joins in, and all is dropped", d.phase == .idle && !Demo.sound.isOn)
        t.key.flags([])
        t.key.clear()

        // A shortcut, as macOS would tell it: 1 is the shortcut, 2 is Escape
        t.key.pressed(1, down: true); t.key.pressed(1, down: true)
        say("a shortcut listens", d.phase == .listening)
        t.key.pressed(2, down: true)
        say("Escape drops it", d.phase == .idle && !Demo.sound.isOn)
        t.key.pressed(1, down: false)
        try? await Task.sleep(for: .milliseconds(150))
        say("and nothing comes later", to.text.isEmpty && d.phase == .idle)

        func dictate(_ words: String, meanwhile: () -> Void = {}) async {
            Demo.recogniser.says = words
            t.key.pressed(1, down: true)
            try? await Task.sleep(for: .milliseconds(120))
            meanwhile()
            t.key.pressed(1, down: false)
            await expect("“\(words)” is done") { !d.isBusy }
        }
        await dictate("hello novrin new line kind regards")
        say("commands, words and replacements", to.text == "Hello Novrin\nKind regards, Sam ")

        to.clear()
        await dictate("for mail only") { to.front = InventedDestination.notes }
        say("another app gets nothing", to.text.isEmpty && d.waiting.map(\.text) == ["For mail only"])
        await expect("the panel can be clicked now") { panel.window.isVisible && !panel.window.ignoresMouseEvents }
        to.front = InventedDestination.mail
        await dictate("secret") { to.isPassword = true }
        say("a password field gets nothing", to.text.isEmpty && d.waiting.count == 2)
        to.isPassword = false
        to.secureTyping = true
        t.key.pressed(1, down: true)
        say("it does not listen while a password is typed", d.phase == .telling(.password) && !Demo.sound.isOn)
        t.key.pressed(1, down: false)
        to.secureTyping = false

        Demo.access.microphone = .refused
        t.key.pressed(1, down: true)
        say("a missing permission is said", d.phase == .telling(.needsMicrophone) && !Demo.sound.isOn && t.need == .microphone)
        t.key.pressed(1, down: false)
        t.ask(.microphone)
        await expect("and can be given") { t.need == nil && d.phase == .idle }

        say("no text was written to the disk", (try? FileManager.default.contentsOfDirectory(atPath: Demo.root!.path)) == ["settings.json"])
        t.store.update { $0.keepsHistory = true }
        await dictate("remember this")
        say("the history keeps it when asked", t.store.history.map(\.text) == ["Remember this"])
        d.forgetAll()
        say("and forgets it", t.store.history.isEmpty && d.waiting.isEmpty && d.last == nil && (try? FileManager.default.contentsOfDirectory(atPath: Demo.root!.path)) == ["settings.json"])

        let w = app.window
        w.setFrameAutosaveName("")
        w.alphaValue = 0
        w.orderFrontRegardless()
        for s in ["home", "words", "texts", "settings"] { app.navigation.section = s; try? await Task.sleep(for: .milliseconds(150)) }
        say("the window cannot get too small", w.contentMinSize == NSSize(width: 940, height: 620))
        t.stop()
    }
}

private extension NSPasteboard { var pasteboardIsEmpty: Bool { types?.isEmpty != false } }
#endif
