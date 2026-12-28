import AppKit
import Carbon.HIToolbox
import DictateCore
import NovrinKit

/// Notices when the chosen key goes down and up. `novrin-kit` only knows “down”.
@MainActor final class HoldKey {
    var onDown: () -> Void = {}
    var onUp: () -> Void = {}
    /// Another key joined in: it was a normal shortcut.
    var onOther: () -> Void = {}
    var onEscape: () -> Void = {}

    /// A single key counts only after this time, so that typing @ or € with Right ⌥ does not switch on the microphone.
    static let patience = Duration.milliseconds(200)

    /// In demos, pictures and the self-test no real key is watched; those tell this class about keys themselves.
    var isDeaf = false

    private var choice: KeyChoice?
    private var single: SingleKey?
    private var monitors: [Any] = [], keyMonitors: [Any] = []
    private var waiting: Task<Void, Never>?
    private var isHeld = false
    private var combo: EventHotKeyRef?, escapes: [EventHotKeyRef] = []
    private var comboIsDown = false
    private static var handler: EventHandlerRef?
    private static weak var current: HoldKey?
    private static let signature: OSType = 0x4E56_4443   // NVDC
    private enum ID { static let combo: UInt32 = 1, escape: UInt32 = 2 }

    /// Returns false when macOS refuses the shortcut; the one before it then stays.
    func set(_ new: KeyChoice) -> Bool {
        Self.current = self
        if case .combo = new, new == choice, combo != nil { return true }
        if case .combo(let c) = new, !isDeaf {
            installHandler()
            guard let ref = register(c.keyCode, c.modifiers, ID.combo, exclusive: true) else { return false }
            clear()
            combo = ref
        } else {
            clear()
            switch new {
            case .rightOption: single = SingleKey(rightCommand: false)
            case .rightCommand: single = SingleKey(rightCommand: true)
            case .combo: break
            }
            watchModifiers()
        }
        choice = new
        return true
    }

    /// macOS gives these events only to apps allowed under Accessibility, so this runs again when that is given.
    func watchModifiers() {
        guard single != nil, !isDeaf else { return }
        monitors.forEach(NSEvent.removeMonitor)
        monitors = [
            NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged) { [weak self] e in self?.flags(e.modifierFlags) },
            NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { [weak self] e in self?.flags(e.modifierFlags); return e },
        ].compactMap { $0 }
    }

    func clear() {
        monitors.forEach(NSEvent.removeMonitor)
        monitors = []
        endSingle()
        single = nil
        if let combo { UnregisterEventHotKey(combo) }
        combo = nil
        comboIsDown = false
    }

    /// The key went up without anybody saying so. The next press starts afresh.
    func reset() {
        endSingle()
        single?.release()
        comboIsDown = false
    }

    /// Whether the keyboard itself says the key is down.
    var isDown: Bool {
        switch choice {
        case .rightOption: CGEventSource.flagsState(.combinedSessionState).contains(.maskAlternate)
        case .rightCommand: CGEventSource.flagsState(.combinedSessionState).contains(.maskCommand)
        case .combo(let c): CGEventSource.keyState(.combinedSessionState, key: c.keyCode)
        case nil: false
        }
    }

    // MARK: A single key

    func flags(_ flags: NSEvent.ModifierFlags) {
        switch single?.changed(flags) {
        case .down where !HotKeys.shared.suspended:
            // Only now, and only until the key is up again: did any other key go down? Which one is not looked at.
            isHeld = true
            if !isDeaf { keyMonitors = [
                NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] _ in self?.other() },
                NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in self?.other(); return e },
            ].compactMap { $0 } }
            waiting = Task { [weak self] in
                try? await Task.sleep(for: Self.patience)
                guard !Task.isCancelled, let self else { return }
                self.waiting = nil
                guard self.isDeaf || self.isDown else { return self.reset() }
                self.onDown()
            }
        case .up:
            let began = waiting == nil && isHeld
            endSingle()
            if began { onUp() }
        case .other: other()
        default: break
        }
    }

    private func other() {
        let began = waiting == nil && isHeld
        endSingle()
        if began { onOther() }
    }

    private func endSingle() {
        waiting?.cancel()
        waiting = nil
        isHeld = false
        keyMonitors.forEach(NSEvent.removeMonitor)
        keyMonitors = []
    }

    // MARK: Shortcuts

    /// While there is something to drop, Escape belongs to Dictate. With the modifiers of the key too, since those are still held.
    func takeEscape(_ on: Bool) {
        escapes.forEach { UnregisterEventHotKey($0) }
        escapes = []
        guard on, !isDeaf else { return }
        installHandler()
        var held: Set<UInt32> = [0]
        switch choice {
        case .combo(let c): held.insert(c.modifiers)
        case .rightOption: held.insert(UInt32(optionKey))
        case .rightCommand: held.insert(UInt32(cmdKey))
        case nil: break
        }
        escapes = held.compactMap { register(UInt16(kVK_Escape), $0, ID.escape, exclusive: false) }
    }

    private func register(_ key: UInt16, _ modifiers: UInt32, _ id: UInt32, exclusive: Bool) -> EventHotKeyRef? {
        var ref: EventHotKeyRef?
        let status = RegisterEventHotKey(UInt32(key), modifiers, EventHotKeyID(signature: Self.signature, id: id), GetEventDispatcherTarget(), OptionBits(exclusive ? kEventHotKeyExclusive : kEventHotKeyNoOptions), &ref)
        return status == noErr ? ref : nil
    }

    func pressed(_ id: UInt32, down: Bool) {
        switch id {
        case ID.escape: if down { onEscape() }
        case ID.combo:
            if down { guard !comboIsDown, !HotKeys.shared.suspended else { return }; comboIsDown = true; onDown() } else if comboIsDown { comboIsDown = false; onUp() }
        default: break
        }
    }

    private func installHandler() {
        guard Self.handler == nil else { return }
        var kinds = [kEventHotKeyPressed, kEventHotKeyReleased].map { EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32($0)) }
        InstallEventHandler(GetEventDispatcherTarget(), { _, event, _ in
            var key = EventHotKeyID()
            guard GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil, MemoryLayout<EventHotKeyID>.size, nil, &key) == noErr else { return OSStatus(eventNotHandledErr) }
            let (signature, id, down) = (key.signature, key.id, GetEventKind(event) == UInt32(kEventHotKeyPressed))
            return MainActor.assumeIsolated {
                guard signature == HoldKey.signature else { return OSStatus(eventNotHandledErr) }
                HoldKey.current?.pressed(id, down: down)
                return noErr
            }
        }, kinds.count, &kinds, nil, &Self.handler)
    }
}

private extension KeyCombo {
    var modifiers: UInt32 { UInt32((command ? cmdKey : 0) | (option ? optionKey : 0) | (control ? controlKey : 0) | (shift ? shiftKey : 0)) }
}
