import AppKit
import DictateCore
import NovrinKit
import Observation

/// Everything together: the key, the dictation, the panel. The parts come from outside, so that tests and pictures never make the real ones.
@MainActor @Observable final class DictateTool {
    let store: DictateStore
    let dictation: Dictation
    let access: any Access
    private(set) var keyWorks = true
    @ObservationIgnored let key = HoldKey()
    @ObservationIgnored private let board: NSPasteboard
    @ObservationIgnored private(set) lazy var panel = PanelController(tool: self)
    @ObservationIgnored private var looking: Timer?
    @ObservationIgnored private var observers: [(NotificationCenter, NSObjectProtocol)] = []
    /// The app's own window, for messages that need more room than the panel has.
    @ObservationIgnored var showSettings: () -> Void = {}

    init(folder: AppFolder, sound: any SoundSource, recogniser: any Recogniser, destination: any Destination, access: any Access, board: NSPasteboard, limits: Dictation.Limits = .init()) {
        store = DictateStore(folder: folder)
        self.access = access
        self.board = board
        dictation = Dictation(store: store, sound: sound, recogniser: recogniser, destination: destination, permissions: access, limits: limits)
        dictation.keyIsDown = { [key] in key.isDown }
        key.onDown = { [dictation, access] in access.refresh(); dictation.keyDown() }
        key.onUp = { [dictation] in dictation.keyUp() }
        key.onOther = { [dictation] in dictation.otherKey() }
        dictation.keyWasLost = { [key] in key.reset() }
        key.onEscape = { [dictation] in dictation.cancel() }
    }

    /// `listens` is false for tests and pictures: then no real key is watched.
    func start(listens: Bool = true) {
        Task { await dictation.refreshLanguages() }
        key.isDeaf = !listens
        panel.follow()
        guard listens else { return }
        keyWorks = key.set(store.settings.key)
        // Accessibility is given in System Settings, and macOS does not tell the app about it
        let t = Timer(timeInterval: 2, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.refresh() } }
        t.tolerance = 1
        RunLoop.main.add(t, forMode: .common)
        looking = t
        func on(_ center: NotificationCenter, _ name: Notification.Name) {
            observers.append((center, center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.dictation.interrupt() } }))
        }
        for n in [NSWorkspace.willSleepNotification, NSWorkspace.screensDidSleepNotification, NSWorkspace.sessionDidResignActiveNotification] { on(NSWorkspace.shared.notificationCenter, n) }
        on(DistributedNotificationCenter.default(), .init("com.apple.screenIsLocked"))
    }

    func stop() {
        dictation.cancel()
        key.takeEscape(false)
        key.clear()
        looking?.invalidate()
    }

    func refresh() {
        let had = access.accessibility
        access.refresh()
        guard access.accessibility != had else { return }
        key.watchModifiers()
        // Without it Right ⌥ is no longer noticed, so nothing would be said when it is held
        if had { dictation.warn(.needsAccessibility) }
    }

    func appBecameActive() {
        refresh()
        Task { await dictation.refreshLanguages() }
    }

    /// The first thing that is missing.
    var need: Need? {
        if access.microphone != .given { return .microphone }
        if access.speech != .given { return .speech }
        return access.accessibility ? nil : .accessibility
    }
    func has(_ n: Need) -> Bool {
        switch n {
        case .microphone: access.microphone == .given
        case .speech: access.speech == .given
        case .accessibility: access.accessibility
        }
    }
    func ask(_ n: Need) { Task { await access.ask(n); refresh(); if has(n) { dictation.dismiss() } } }

    /// Returns a message when macOS refuses the shortcut.
    @discardableResult func change(key new: KeyChoice) -> String? {
        if case .combo(let c) = new, HotKeys.isMacShortcut(c) { return "macOS uses \(c.label) itself" }
        guard key.set(new) else { return "\(new.label) is taken by another app" }
        keyWorks = true
        store.update { $0.key = new }
        return nil
    }

    /// The only place that touches the clipboard, and only on a click.
    func copy(_ text: String) {
        board.clearContents()
        board.setString(text, forType: .string)
    }

    static func openKeyboardSettings() { NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Keyboard-Settings.extension")!) }
    static func name(of language: String) -> String { Locale.current.localizedString(forIdentifier: language) ?? language }
}
