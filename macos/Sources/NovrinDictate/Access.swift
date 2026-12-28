import AppKit
import AVFoundation
import DictateCore
import Observation
import Speech

/// What macOS allows. Asks only when the user clicks.
@MainActor protocol Access: Permissions {
    func refresh()
    func ask(_ what: Need) async
}

enum Need: String, CaseIterable, Identifiable {
    case microphone, speech, accessibility
    var id: String { rawValue }
    var title: String {
        switch self {
        case .microphone: "Microphone"
        case .speech: "Speech Recognition"
        case .accessibility: "Accessibility"
        }
    }
    var use: String {
        switch self {
        case .microphone: "To hear you, only while you hold the key."
        case .speech: "To turn speech into text, on this Mac only."
        case .accessibility: "To notice the key in every app, and to type the text there."
        }
    }
    /// The page in System Settings.
    var page: URL {
        let name = switch self {
        case .microphone: "Privacy_Microphone"
        case .speech: "Privacy_SpeechRecognition"
        case .accessibility: "Privacy_Accessibility"
        }
        return URL(string: "x-apple.systempreferences:com.apple.preference.security?\(name)")!
    }
}

@MainActor @Observable final class MacAccess: Access {
    private(set) var microphone = Permission.notAsked
    private(set) var speech = Permission.given
    private(set) var accessibility = false

    init() { refresh() }

    func refresh() {
        let m: Permission = switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: .given
        case .notDetermined: .notAsked
        default: .refused
        }
        if m != microphone { microphone = m }
        // Apple's newer recognisers never send the voice away, so macOS does not ask for them
        if #unavailable(macOS 26) {
            let s: Permission = switch SFSpeechRecognizer.authorizationStatus() {
            case .authorized: .given
            case .notDetermined: .notAsked
            default: .refused
            }
            if s != speech { speech = s }
        }
        let a = AXIsProcessTrusted()
        if a != accessibility { accessibility = a }
    }

    func ask(_ what: Need) async {
        switch what {
        case .microphone:
            if microphone == .notAsked { _ = await AVCaptureDevice.requestAccess(for: .audio) } else { NSWorkspace.shared.open(what.page) }
        case .speech:
            if speech == .notAsked { await withCheckedContinuation { c in SFSpeechRecognizer.requestAuthorization { @Sendable _ in c.resume() } } } else { NSWorkspace.shared.open(what.page) }
        case .accessibility:
            // Shows macOS's own question the first time, and puts the app into the list
            _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
            NSWorkspace.shared.open(what.page)
        }
        refresh()
    }
}
