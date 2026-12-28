#if DEBUG
import AppKit
import DictateCore
import NovrinKit

/// Everything invented: with `NOVRIN_DEMO`, `NOVRIN_SNAPSHOT` or `NOVRIN_SELFTEST` the real microphone, recogniser, keys, apps, permissions and clipboard are not even made.
@MainActor enum Demo {
    static let environment = ProcessInfo.processInfo.environment
    static let sound = InventedSound(), recogniser = InventedRecogniser(), destination = InventedDestination(), access = InventedAccess()
    static let board = NSPasteboard(name: .init("org.novrin.dictate.demo.\(getpid())"))
    private(set) static var root: URL?

    static func tool() -> DictateTool? {
        guard ["NOVRIN_DEMO", "NOVRIN_SNAPSHOT", "NOVRIN_SELFTEST"].contains(where: { environment[$0] != nil }) else { return nil }
        let folder = environment["NOVRIN_SELFTEST"].map { URL(fileURLWithPath: $0, isDirectory: true) } ?? FileManager.default.temporaryDirectory.appendingPathComponent("novrin-dictate-demo-\(getpid())")
        root = folder
        var limits = Dictation.Limits()
        limits.shortest = .milliseconds(20)
        let t = DictateTool(folder: AppFolder(url: folder), sound: sound, recogniser: recogniser, destination: destination, access: access, board: board, limits: limits)
        t.dictation.keyIsDown = { true }
        t.store.update {
            $0.words = ["Novrin", "Lindqvist", "GitHub"]
            $0.replacements = [Replacement(from: "my address", to: "12 Garden Street, Newtown"), Replacement(from: "kind regards", to: "Kind regards, Sam")]
            $0.language = "en-GB"
        }
        return t
    }
    /// Only ever the folder made above.
    static func cleanUp() {
        board.releaseGlobally()
        if environment["NOVRIN_SELFTEST"] == nil, let root, root.lastPathComponent.hasPrefix("novrin-dictate-demo-") { try? FileManager.default.removeItem(at: root) }
    }

    /// `NOVRIN_DEMO=1`: one invented dictation after another, so that the panel can be looked at.
    static func play(_ tool: DictateTool) {
        Task {
            while true {
                try? await Task.sleep(for: .seconds(2))
                tool.dictation.keyDown()
                try? await Task.sleep(for: .seconds(4))
                tool.dictation.keyUp()
                try? await Task.sleep(for: .seconds(3))
                tool.dictation.dismiss()
            }
        }
    }
}

@MainActor final class InventedSound: SoundSource {
    private(set) var isOn = false
    private var feed: AsyncStream<Sound>.Continuation?
    func start(level: @escaping @Sendable (Float) -> Void, ended: @escaping @MainActor @Sendable () -> Void) throws -> AsyncStream<Sound> {
        let (s, f) = AsyncStream.makeStream(of: Sound.self)
        feed = f
        isOn = true
        level(0.7)
        return s
    }
    func stop() { isOn = false; feed?.finish(); feed = nil }
}

final class InventedRecogniser: Recogniser, @unchecked Sendable {
    // Set by the self-test between two dictations, never during one
    var says = "um the garden meeting is on Friday, uh, at ten. Please bring the plans question mark"
    var installed = ["en-GB", "en-US", "de-DE", "fr-FR"]
    func languages() async -> [String] { installed }
    func hear(_ sound: AsyncStream<Sound>, language: String, hints: [String]) -> AsyncThrowingStream<String, Error> {
        let words = says.split(separator: " ")
        return AsyncThrowingStream { out in
            let t = Task {
                let telling = Task { for n in words.indices { out.yield(words[...n].joined(separator: " ")); try await Task.sleep(for: .milliseconds(25)) } }
                for await _ in sound {}
                telling.cancel()
                out.yield(words.joined(separator: " "))
                out.finish()
            }
            out.onTermination = { _ in t.cancel() }
        }
    }
}

@MainActor final class InventedDestination: Destination {
    static let mail = AppRef(pid: -1, name: "Mail"), notes = AppRef(pid: -2, name: "Notes")
    var front: AppRef? = mail
    var secureTyping = false, isPassword = false, takesLines = true
    var window = WindowToken("A letter" as NSString)
    private(set) var text = ""
    func place(in app: AppRef) async -> Place { Place(app: app, window: window, isPassword: isPassword, takesLines: takesLines) }
    func send(_ piece: Typing.Piece, to app: AppRef) { if case .text(let t) = piece { text += t } else { text += "\n" } }
    func clear() { text = "" }
}

@MainActor @Observable final class InventedAccess: Access {
    var microphone = Permission.given
    var speech = Permission.given
    var accessibility = true
    private(set) var asked: [Need] = []
    func refresh() {}
    func ask(_ what: Need) async {
        asked.append(what)
        switch what {
        case .microphone: microphone = .given
        case .speech: speech = .given
        case .accessibility: accessibility = true
        }
    }
}

/// `NOVRIN_SNAPSHOT=out.png` draws one of the app's own windows, with invented text, into a file and quits. Nothing appears on the screen.
/// `NOVRIN_SCENE` is `home`, `allow`, `words`, `texts`, `settings`, `listening`, `working`, `kept`, `password` or `needs`; `NOVRIN_SIZE` is `smallest` or `1200x1300`.
@MainActor enum Snapshot {
    static func runIfAsked(_ app: AppDelegate) -> Bool {
        let e = Demo.environment
        guard let path = e["NOVRIN_SNAPSHOT"] else { return false }
        Task {
            let scene = e["NOVRIN_SCENE"] ?? "home", t = app.tool!, d = t.dictation
            t.panel.isInvisible = true
            t.start(listens: false)
            await d.refreshLanguages()
            if scene == "allow" { Demo.access.accessibility = false }
            if scene == "texts" {
                t.store.update { $0.keepsHistory = true }
                for (n, s) in ["Thank you for the flowers, they are lovely.", "Could we move the meeting to Friday?\nTen o’clock would be good.", "Bread, butter, two lemons and a bag of flour"].enumerated() { t.store.remember(s, at: Date(timeIntervalSince1970: 1_798_000_000 - Double(n) * 5000)) }
            }
            if ["texts", "kept"].contains(scene) {
                d.keyDown()
                try? await Task.sleep(for: .milliseconds(80))
                Demo.destination.front = InventedDestination.notes
                d.keyUp()
            }
            if scene == "needs" { Demo.access.microphone = .notAsked }
            if scene == "password" { Demo.destination.secureTyping = true }
            if ["listening", "working", "needs", "password"].contains(scene) { d.keyDown() }
            if ["listening", "working"].contains(scene) { try? await Task.sleep(for: .milliseconds(700)) }
            let isPanel = ["listening", "working", "kept", "needs", "password"].contains(scene)
            if !isPanel { app.navigation.section = scene == "allow" ? "home" : scene }
            let w = isPanel ? t.panel.window : app.window
            if !isPanel {
                w.setFrameAutosaveName("")
                let size = e["NOVRIN_SIZE"] == "smallest" ? [w.contentMinSize.width, w.contentMinSize.height] : (e["NOVRIN_SIZE"] ?? "1200x740").split(separator: "x").compactMap { Double($0) }
                if size.count == 2 { w.setContentSize(NSSize(width: size[0], height: size[1])) }
            }
            w.alphaValue = 0
            w.ignoresMouseEvents = true
            w.orderFrontRegardless()
            try? await Task.sleep(for: .seconds(1.2))
            if let view = w.contentView, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
                view.cacheDisplay(in: view.bounds, to: rep)
                try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
            }
            Demo.cleanUp()
            exit(0)
        }
        return true
    }
}
#endif
