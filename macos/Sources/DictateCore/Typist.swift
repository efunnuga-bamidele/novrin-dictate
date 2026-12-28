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
    public func place(in app: AppRef) async -> Place { await eyes.look(at: app) }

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

/// Asks another app about its window and field. The answer waits for that app, so this stays off the main thread.
private actor Eyes {
    private static let terminals: Set<String> = [
        "com.apple.Terminal", "com.googlecode.iterm2", "com.mitchellh.ghostty", "dev.warp.Warp-Stable", "net.kovidgoyal.kitty", "org.alacritty", "com.github.wez.wezterm", "co.zeit.hyper",
    ]

    private static func read(_ e: AXUIElement, _ name: String) -> CFTypeRef? {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(e, name as CFString, &value) == .success ? value : nil
    }
    private static func element(_ e: AXUIElement, _ name: String) -> AXUIElement? {
        guard let v = read(e, name), CFGetTypeID(v) == AXUIElementGetTypeID() else { return nil }
        return unsafeDowncast(v, to: AXUIElement.self)
    }

    func look(at app: AppRef) -> Place {
        let e = AXUIElementCreateApplication(app.pid)
        AXUIElementSetMessagingTimeout(e, 1)
        var place = Place(app: app, window: Self.element(e, kAXFocusedWindowAttribute).map(WindowToken.init))
        if let id = app.bundle, Self.terminals.contains(id) { place.takesLines = false }
        guard let field = Self.element(e, kAXFocusedUIElementAttribute) else { return place }
        AXUIElementSetMessagingTimeout(field, 1)
        place.isPassword = Self.read(field, kAXSubroleAttribute) as? String == kAXSecureTextFieldSubrole
        if let role = Self.read(field, kAXRoleAttribute) as? String, [kAXTextFieldRole, kAXComboBoxRole].contains(role) { place.takesLines = false }
        return place
    }
}
