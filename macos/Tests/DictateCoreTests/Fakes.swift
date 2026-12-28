import AVFoundation
import Foundation
import NovrinKit
@testable import DictateCore

@MainActor final class FakeSound: SoundSource {
    var isOn = false, starts = 0
    var refuses: Error?
    var feed: AsyncStream<Sound>.Continuation?
    var ended: (@MainActor @Sendable () -> Void)?
    func start(level: @escaping @Sendable (Float) -> Void, ended: @escaping @MainActor @Sendable () -> Void) throws -> AsyncStream<Sound> {
        if let refuses { throw refuses }
        let (s, f) = AsyncStream.makeStream(of: Sound.self)
        feed = f
        self.ended = ended
        isOn = true
        starts += 1
        return s
    }
    func stop() { isOn = false; feed?.finish(); feed = nil }
}

/// Says what the test says, and the final text once the sound has ended.
final class FakeRecogniser: Recogniser, @unchecked Sendable {
    var installed = ["en-GB"]
    var final = "hello world"
    var partial = "hello"
    var fails: String?
    /// Never comes to an end, not even after the sound did.
    var hangs = false
    /// Gives up at once, with the key still down.
    var givesUp = false
    var used: [(language: String, hints: [String])] = []
    func languages() async -> [String] { installed }
    func hear(_ sound: AsyncStream<Sound>, language: String, hints: [String]) -> AsyncThrowingStream<String, Error> {
        used.append((language, hints))
        return AsyncThrowingStream { out in
            let t = Task { [self] in
                if !partial.isEmpty { out.yield(partial) }
                if !givesUp { for await _ in sound {} }
                if hangs { try? await Task.sleep(for: .seconds(60)) }
                if let fails { return out.finish(throwing: Trouble(errorDescription: fails)) }
                out.yield(final)
                out.finish()
            }
            out.onTermination = { _ in t.cancel() }
        }
    }
}
struct Trouble: LocalizedError { var errorDescription: String? }

@MainActor final class FakeDestination: Destination {
    static let mail = AppRef(pid: 10, name: "Mail"), notes = AppRef(pid: 20, name: "Notes")
    var front: AppRef? = mail
    var secureTyping = false
    var window: WindowToken? = WindowToken("window 1" as NSString)
    var isPassword = false, takesLines = true, isElsewhere = false, answered = true
    var slow: Duration?
    var asked = 0
    var typed: [(piece: Typing.Piece, app: AppRef)] = []
    var afterSend: (() -> Void)?
    var beforePlace: (() -> Void)?
    func place(in app: AppRef) async -> Place {
        asked += 1
        beforePlace?()
        if let slow { try? await Task.sleep(for: slow) }
        return Place(app: app, window: window, isPassword: isPassword, takesLines: takesLines, isElsewhere: isElsewhere, answered: answered)
    }
    func send(_ piece: Typing.Piece, to app: AppRef) { typed.append((piece, app)); afterSend?() }
    var text: String { typed.map { if case .text(let t) = $0.piece { t } else { "\n" } }.joined() }
}

@MainActor final class FakePermissions: Permissions {
    var microphone = Permission.given, speech = Permission.given, accessibility = true
}

@MainActor final class Desk {
    let sound = FakeSound(), recogniser = FakeRecogniser(), to = FakeDestination(), permissions = FakePermissions()
    let store: DictateStore, d: Dictation, folder: URL
    init(_ change: (inout Dictation.Limits) -> Void = { _ in }) async {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("novrin-dictate-test-\(UUID().uuidString)")
        store = DictateStore(folder: AppFolder(url: folder))
        store.update { $0.endsWithSpace = false }
        var l = Dictation.Limits()
        l.shortest = .zero
        l.look = .milliseconds(5)
        l.betweenPieces = .milliseconds(1)
        change(&l)
        d = Dictation(store: store, sound: sound, recogniser: recogniser, destination: to, permissions: permissions, limits: l)
        await d.refreshLanguages()
    }
    isolated deinit { try? FileManager.default.removeItem(at: folder) }

    func until(_ check: @MainActor () -> Bool) async -> Bool {
        let end = ContinuousClock.now + .seconds(5)
        while !check(), .now < end { try? await Task.sleep(for: .milliseconds(2)) }
        return check()
    }
    /// The key down, a moment, the key up, and everything after it.
    func dictate(meanwhile: () -> Void = {}) async -> Bool {
        d.keyDown()
        guard await until({ d.heard == recogniser.partial && to.asked > 0 }) else { return false }
        meanwhile()
        d.keyUp()
        return await until { !d.isBusy }
    }
    var kept: KeptText? { if case .telling(.kept(let k)) = d.phase { k } else { nil } }
}
