import Foundation
import Observation

/// Why a text was not typed.
public enum Reason: Equatable, Sendable {
    case otherApp(String), otherWindow(String), elsewhere(String), noAnswer(String), password, noAccessibility, tooLong, notSure, otherKey, interrupted, tooSlow, trouble(String)

    public var words: String {
        switch self {
        case .otherApp(let name): "You left \(name) while speaking, so nothing was typed."
        case .otherWindow(let name): "Another window of \(name) is in front now, so nothing was typed."
        case .elsewhere(let name): "The cursor was not in \(name) but in a panel of another app, so nothing was typed."
        case .noAnswer(let name): "\(name) did not answer, so Dictate could not check where the cursor is. Nothing was typed."
        case .notSure: "Dictate could not tell whether the key was still down, so it stopped listening and did not type."
        case .otherKey: "Another key was pressed, so Dictate stopped listening and did not type."
        case .password: "This is a password field. Dictate never types there."
        case .noAccessibility: "Dictate may not type into other apps yet. Allow it under Accessibility."
        case .tooLong: "Dictate stopped after five minutes and did not type."
        case .interrupted: "Listening was interrupted, so nothing was typed."
        case .tooSlow: "macOS took too long to finish. This is what it had understood."
        case .trouble(let what): "Something went wrong while listening. This is what was understood. \(what)"
        }
    }
}

public struct KeptText: Equatable, Identifiable, Sendable {
    public let id = UUID()
    public let text: String
    public let reason: Reason
    /// Typing had begun and was stopped.
    public var partly = false

    public var why: String {
        guard partly else { return reason.words }
        return switch reason {
        case .password: "A password field came up, so Dictate stopped in the middle of typing. This is the whole text."
        default: "Something else came to the front, so Dictate stopped in the middle of typing. This is the whole text."
        }
    }
}

/// What the user has to know. Nothing fails without one of these.
public enum Message: Equatable, Sendable {
    case kept(KeptText)
    case needsMicrophone, needsAccessibility, needsSpeech
    case noLanguage
    case password
    case nothingHeard
    case trouble(String)
}

/// One dictation after another: from the key going down to the text being typed or kept.
@MainActor @Observable public final class Dictation {
    public enum Phase: Equatable, Sendable { case idle, listening, working, telling(Message) }

    public private(set) var phase = Phase.idle
    /// Everything understood so far, before it is cleaned.
    public private(set) var heard = ""
    /// How loud it is, 0 to 1.
    public private(set) var level: Float = 0
    /// Where the text will go.
    public private(set) var target: AppRef?
    /// Texts that were not typed. Only in memory.
    public private(set) var waiting: [KeptText] = []
    /// The last text, typed or not. Only in memory.
    public private(set) var last: String?
    public private(set) var languages: [String] = []
    /// False until the Mac has answered which languages it has.
    public private(set) var knowsLanguages = false

    public let store: DictateStore
    @ObservationIgnored private let sound: any SoundSource
    @ObservationIgnored private let recogniser: any Recogniser
    @ObservationIgnored private let destination: any Destination
    @ObservationIgnored private let permissions: any Permissions
    @ObservationIgnored private let limits: Limits
    /// Whether the key is down according to the keyboard itself.
    @ObservationIgnored public var keyIsDown: @MainActor () -> Bool = { true }
    /// The key went up, or has to count as up, without anybody saying so.
    @ObservationIgnored public var keyWasLost: @MainActor () -> Void = {}

    public struct Limits: Sendable {
        public var look = Duration.milliseconds(100)
        public var longest = Duration.seconds(300)
        /// When the keyboard never said that the key is down.
        public var unsure = Duration.seconds(30)
        /// Another key within this time means a normal shortcut.
        public var shortcut = Duration.seconds(1)
        public var shortest = Duration.milliseconds(250)
        public var finish = Duration.seconds(15)
        public var betweenPieces = Duration.milliseconds(8)
        public init() {}
    }

    /// Counts up with every start and cancel, so that what belongs to an old one can tell.
    @ObservationIgnored private var run = 0
    @ObservationIgnored private var started = ContinuousClock.now
    /// Set when listening ended in a way after which nothing may be typed.
    @ObservationIgnored private var keepBecause: Reason?
    @ObservationIgnored private var tasks: [Task<Void, Never>] = []
    @ObservationIgnored private var finishing: Task<Void, Never>?
    /// The key went down again while the text before was still being made.
    @ObservationIgnored private var wantsNext = false

    public init(store: DictateStore, sound: any SoundSource, recogniser: any Recogniser, destination: any Destination, permissions: any Permissions, limits: Limits = Limits()) {
        self.store = store
        self.sound = sound
        self.recogniser = recogniser
        self.destination = destination
        self.permissions = permissions
        self.limits = limits
    }

    public var isBusy: Bool { phase == .listening || phase == .working }

    // MARK: Languages

    public func refreshLanguages() async {
        languages = await recogniser.languages()
        knowsLanguages = true
    }

    /// The chosen one, or nil when it is not on this Mac.
    public var language: String? { Self.pick(store.settings.language, from: languages, preferred: Locale.preferredLanguages) }

    static func pick(_ chosen: String?, from installed: [String], preferred: [String]) -> String? {
        if let chosen { return installed.contains(chosen) ? chosen : nil }
        func base(_ s: String) -> Substring { s.prefix { $0 != "-" } }
        for p in preferred {
            if installed.contains(p) { return p }
            if let same = installed.first(where: { base($0) == base(p) }) { return same }
        }
        return installed.first
    }

    // MARK: The key

    public func keyDown() {
        if phase == .working { wantsNext = true }
        guard !isBusy else { return }
        wantsNext = false
        if let missing = whatIsMissing() { return tell(missing) }
        guard let app = destination.front, let language else { return }
        run += 1
        let id = run
        heard = ""
        level = 0
        target = app
        keepBecause = nil
        started = .now
        let stream: AsyncStream<Sound>
        do {
            stream = try sound.start(level: { [weak self] l in Task { @MainActor in if let self, self.run == id, self.phase == .listening { self.level = l } } },
                                     ended: { [weak self] in if let self, self.run == id { self.stop(keeping: .interrupted) } })
        } catch {
            sound.stop()
            return tell(.trouble(error.localizedDescription))
        }
        phase = .listening
        let place = Task { await destination.place(in: app) }
        tasks = [
            Task { [weak self] in await self?.follow(stream, language: language, place: place, id: id) },
            Task { [weak self] in await self?.watchKey(id) },
            Task { [weak self] in
                // Only the app can say that the field is a password field, and it may take a moment to answer
                if await place.value.isPassword, let self, self.run == id, self.isBusy { self.drop(); self.tell(.password) }
            },
        ]
    }

    public func keyUp() {
        wantsNext = false
        guard phase == .listening else { return }
        if ContinuousClock.now - started < limits.shortest { return drop() }
        stop(keeping: nil)
    }

    /// Escape: everything is dropped.
    public func cancel() { wantsNext = false; if isBusy { drop() } }

    /// Another key while a single key is held. At the start it is a normal shortcut; later it may be a slip, and nothing said is lost.
    public func otherKey() {
        wantsNext = false
        guard phase == .listening else { return }
        if ContinuousClock.now - started < limits.shortcut { drop() } else { stop(keeping: .otherKey) }
    }

    /// The Mac sleeps, the screen is locked, the user changes.
    public func interrupt() {
        wantsNext = false
        // Behind a lock screen nobody says that the key went up
        keyWasLost()
        // Too late to stop listening, but not to keep the text from being typed
        if phase == .working { keepBecause = keepBecause ?? .interrupted }
        stop(keeping: .interrupted)
    }

    private func whatIsMissing() -> Message? {
        if permissions.microphone != .given { return .needsMicrophone }
        if permissions.speech != .given { return .needsSpeech }
        if !permissions.accessibility { return .needsAccessibility }
        if !knowsLanguages { return .trouble("Dictate is still finding out which languages this Mac has. Try again in a moment.") }
        if language == nil { return .noLanguage }
        if destination.secureTyping { return .password }
        return nil
    }

    /// The microphone is off before anything else happens.
    private func stop(keeping reason: Reason?) {
        guard phase == .listening else { return }
        sound.stop()
        level = 0
        keepBecause = reason
        phase = .working
        let id = run
        finishing = Task { [weak self, limits] in
            try? await Task.sleep(for: limits.finish)
            guard !Task.isCancelled, let self, self.run == id, self.phase == .working else { return }
            let text = self.cleaned()
            self.drop()
            if text.isEmpty { self.tell(.trouble("macOS took too long to understand what was said. Try once more.")) } else { self.keep(text, .tooSlow) }
        }
    }

    private func drop() {
        sound.stop()
        run += 1
        tasks.forEach { $0.cancel() }
        tasks = []
        finishing?.cancel()
        finishing = nil
        level = 0
        phase = .idle
    }

    /// The second way to notice that the key went up. It believes “up” only after it has seen “down”, since not every keyboard tool tells macOS about its keys.
    private func watchKey(_ id: Int) async {
        var seen = keyIsDown()
        while true {
            try? await Task.sleep(for: limits.look)
            guard !Task.isCancelled, run == id, phase == .listening else { return }
            let down = keyIsDown()
            if seen, !down { keyWasLost(); return keyUp() }
            seen = seen || down
            let past = ContinuousClock.now - started
            if past >= limits.longest { keyWasLost(); return stop(keeping: .tooLong) }
            if !seen, past >= limits.unsure { keyWasLost(); return stop(keeping: .notSure) }
        }
    }

    // MARK: From sound to text

    private func cleaned() -> String { store.cleaner(for: language ?? "").clean(heard) }

    private func follow(_ stream: AsyncStream<Sound>, language: String, place: Task<Place, Never>, id: Int) async {
        var problem: String?
        do {
            for try await text in recogniser.hear(stream, language: language, hints: store.settings.words + store.settings.replacements.map(\.to)) {
                guard run == id else { return }
                heard = text
            }
        } catch { problem = error.localizedDescription }
        guard run == id, !Task.isCancelled else { return }
        // It gave up while the key was still held
        if phase == .listening { stop(keeping: nil); problem = problem ?? "The recogniser stopped early." }
        let text = store.cleaner(for: language).clean(heard)
        // From here on the time is the other app's, not the recogniser's
        finishing?.cancel()
        if text.isEmpty {
            drop()
            tell(problem.map(Message.trouble) ?? .nothingHeard)
            return next()
        }
        // What was said into a password field is not kept either
        let start = await place.value
        guard run == id else { return }
        if start.isPassword { drop(); return tell(.password) }
        if let reason = keepBecause ?? problem.map(Reason.trouble) { return keep(text, reason) }
        await deliver(text, to: start, id: id)
    }

    // MARK: From text to the other app

    private func deliver(_ text: String, to start: Place, id: Int) async {
        let app = start.app
        /// What can be asked without waiting. Asked again right before every piece.
        func refusal() -> Reason? {
            if !permissions.accessibility { return .noAccessibility }
            if destination.front?.pid != app.pid { return .otherApp(app.name) }
            if destination.secureTyping { return .password }
            return keepBecause
        }
        /// What only the other app knows.
        func refusal(_ now: Place) -> Reason? {
            if !now.answered { return .noAnswer(app.name) }
            if now.isPassword { return .password }
            return now.isElsewhere ? .elsewhere(app.name) : nil
        }
        if let reason = refusal() ?? refusal(start) { return keep(text, reason) }
        var now = await destination.place(in: app)
        guard run == id else { return }
        if let reason = refusal(now) { return keep(text, reason) }
        if let window = start.window, now.window != window { return keep(text, .otherWindow(app.name)) }
        let window = now.window
        for (n, piece) in Typing.pieces(text, takesLines: now.takesLines).enumerated() {
            if let reason = refusal() { return keep(text, reason, partly: n > 0) }
            destination.send(piece, to: app)
            try? await Task.sleep(for: limits.betweenPieces)
            guard run == id else { return }
            now = await destination.place(in: app)
            guard run == id else { return }
            // An app busy with the text gets a second chance to answer
            if !now.answered {
                now = await destination.place(in: app)
                guard run == id else { return }
            }
            if let reason = refusal(now) { return keep(text, reason, partly: true) }
            if let window, let other = now.window, other != window { return keep(text, .otherWindow(app.name), partly: true) }
        }
        drop()
        last = text
        store.remember(text)
        next()
    }

    /// Nobody has to press again because the text before took a moment.
    private func next() { if wantsNext, keyIsDown() { keyDown() } }

    private func keep(_ text: String, _ reason: Reason, partly: Bool = false) {
        // The message has to be seen first
        wantsNext = false
        drop()
        // Only line breaks: nothing worth waiting for
        if text.allSatisfy(\.isWhitespace) { return tell(.trouble(reason.words)) }
        let kept = KeptText(text: text.trimmingCharacters(in: .whitespacesAndNewlines), reason: reason, partly: partly)
        waiting.insert(kept, at: 0)
        last = kept.text
        store.remember(kept.text)
        tell(.kept(kept))
    }

    // MARK: Telling

    private func tell(_ message: Message) { phase = .telling(message) }
    /// Something the app noticed between two dictations.
    public func warn(_ message: Message) { if !isBusy { tell(message) } }
    public func dismiss() { if case .telling = phase { phase = .idle } }
    public func remove(_ id: KeptText.ID) {
        waiting.removeAll { $0.id == id }
        if case .telling(.kept(let k)) = phase, k.id == id { phase = .idle }
    }
    /// Also takes away the last text, when the user deletes everything.
    public func forgetAll() {
        waiting = []
        last = nil
        store.forgetAll()
        dismiss()
    }
}
