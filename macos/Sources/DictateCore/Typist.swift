import AppKit
import ApplicationServices
import Carbon.HIToolbox

/// Types into the app in front. Looks at which window and what kind of field it is, never at what is written there.
@MainActor public final class Typist: Destination {
    private let eyes = Eyes()
    public init() {}

    public var front: AppRef? {
        NSWorkspace.shared.frontmostApplication.map { AppRef(pid: $0.processIdentifier, name: $0.localizedName ?? "the app", bundle: $0.bundleIdentifier) }
    }
    public var secureTyping: Bool { IsSecureEventInputEnabled() }
    public func place(in app: AppRef) async -> Place {
        // Questions about Dictate's own window are answered on the thread that asks, and windows belong to the main one
        app.pid == getpid() ? Look.at(app) : await eyes.look(at: app)
    }

    public func send(_ piece: Typing.Piece, to app: AppRef) { for e in Self.events(piece) { e.postToPid(app.pid) } }

    /// The key's own code hardly matters: apps take the text that the event carries. Keys the user still holds do not count, since the flags are set here.
    public static func events(_ piece: Typing.Piece) -> [CGEvent] {
        let source = CGEventSource(stateID: .privateState)
        let (code, text, flags): (Int, String, CGEventFlags) = switch piece {
        case .text(let t): (0, t, [])
        case .lineBreak: (kVK_Return, "\r", .maskShift)
        }
        let units = Array(text.utf16)
        return [true, false].compactMap { down in
            let e = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(code), keyDown: down)
            e?.flags = flags
            e?.keyboardSetUnicodeString(stringLength: units.count, unicodeString: units)
            return e
        }
    }
}

/// The answer waits for the other app, so this stays off the main thread.
private actor Eyes {
    func look(at app: AppRef) -> Place { Look.at(app) }
}

/// Asks an app about its window and field.
enum Look {
    /// Where a line break could run a command: terminals, and editors that have one inside. A list of the known ones; nothing tells a terminal from another field.
    static func hasTerminal(_ bundle: String) -> Bool {
        bundle.hasPrefix("com.jetbrains.") || bundle.hasPrefix("com.microsoft.VSCode") || [
            "com.apple.Terminal", "com.googlecode.iterm2", "com.mitchellh.ghostty", "dev.warp.Warp-Stable", "net.kovidgoyal.kitty", "org.alacritty", "com.github.wez.wezterm", "co.zeit.hyper",
            "com.vscodium", "com.todesktop.230313mzl4w4u92", "com.exafunction.windsurf", "dev.zed.Zed",
            "com.google.android.studio", "com.anthropic.claudefordesktop", "com.openai.codex",
        ].contains(bundle)
    }

    /// Reads, and remembers whether an app was too slow. “There is none” is an answer.
    private struct Reader {
        var answered = true
        mutating func read(_ e: AXUIElement, _ name: String) -> CFTypeRef? {
            guard answered else { return nil }
            var value: CFTypeRef?
            let result = AXUIElementCopyAttributeValue(e, name as CFString, &value)
            if result == .cannotComplete { answered = false }
            return result == .success ? value : nil
        }
        mutating func element(_ e: AXUIElement, _ name: String) -> AXUIElement? {
            guard let v = read(e, name), CFGetTypeID(v) == AXUIElementGetTypeID() else { return nil }
            let found = unsafeDowncast(v, to: AXUIElement.self)
            AXUIElementSetMessagingTimeout(found, 1)
            return found
        }
    }

    private static func pid(_ e: AXUIElement) -> pid_t? {
        var pid: pid_t = 0
        return AXUIElementGetPid(e, &pid) == .success ? pid : nil
    }

    static func at(_ app: AppRef) -> Place {
        var r = Reader()
        let e = AXUIElementCreateApplication(app.pid)
        AXUIElementSetMessagingTimeout(e, 1)
        var place = Place(app: app, window: r.element(e, kAXFocusedWindowAttribute).map(WindowToken.init))
        if let id = app.bundle, hasTerminal(id) { place.takesLines = false }
        if let field = r.element(e, kAXFocusedUIElementAttribute) {
            place.isPassword = r.read(field, kAXSubroleAttribute) as? String == kAXSecureTextFieldSubrole
            if let role = r.read(field, kAXRoleAttribute) as? String, [kAXTextFieldRole, kAXComboBoxRole].contains(role) { place.takesLines = false }
        }
        place.answered = r.answered
        place.isElsewhere = keyboardIsElsewhere(than: app.pid)
        return place
    }

    /// A panel can take the keyboard while another app stays in front.
    private static func keyboardIsElsewhere(than pid: pid_t) -> Bool {
        var r = Reader()
        let all = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(all, 1)
        guard let field = r.element(all, kAXFocusedUIElementAttribute) else { return false }
        // The parts of a web page belong to a helper process, their window to the browser
        let owner = r.element(field, kAXWindowAttribute).flatMap(Self.pid) ?? Self.pid(field)
        guard let owner, owner != pid, let other = NSRunningApplication(processIdentifier: owner) else { return false }
        return other.activationPolicy != .prohibited
    }
}
