import AppKit
import DictateCore
import NovrinUI
import SwiftUI

/// The small panel at the bottom of the screen. It never takes the keyboard, so the cursor stays where it is.
@MainActor final class PanelController {
    private final class Quiet: NSPanel {
        override var canBecomeKey: Bool { false }
        override var canBecomeMain: Bool { false }
    }
    private unowned let tool: DictateTool
    private var hiding: Task<Void, Never>?
    private var shown: Dictation.Phase = .idle
    /// Tests look at the panel without showing it.
    var isInvisible = false
    private(set) lazy var window: NSPanel = {
        let p = Quiet(contentRect: NSRect(x: 0, y: 0, width: 560, height: 300), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        p.title = "Dictate"
        p.level = .statusBar
        p.isReleasedWhenClosed = false
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = false
        p.hidesOnDeactivate = false
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle, .stationary]
        let host = NSHostingView(rootView: PanelView(tool: tool))
        host.sizingOptions = []     // the text must not resize the window
        p.contentView = host
        return p
    }()

    init(tool: DictateTool) { self.tool = tool }

    func follow() {
        let phase = withObservationTracking { tool.dictation.phase } onChange: { [weak self] in Task { @MainActor in self?.follow() } }
        guard phase != shown else { return }
        shown = phase
        tool.key.takeEscape(tool.dictation.isBusy)
        hiding?.cancel()
        guard phase != .idle else { return window.orderOut(nil) }
        // Clicks go through to the app below until there is something to click
        window.ignoresMouseEvents = tool.dictation.isBusy
        if !window.isVisible {
            let mouse = NSEvent.mouseLocation
            if let area = (NSScreen.screens.first { $0.frame.contains(mouse) } ?? .main)?.visibleFrame { window.setFrameOrigin(NSPoint(x: area.midX - window.frame.width / 2, y: area.minY + 24)) }
            window.alphaValue = isInvisible ? 0 : 1
            window.orderFrontRegardless()
        }
        guard case .telling(let message) = phase else { return }
        if !isInvisible { NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested, userInfo: [.announcement: message.words, .priority: NSAccessibilityPriorityLevel.high.rawValue]) }
        guard let stay = message.stays else { return }
        hiding = Task { [weak self] in
            try? await Task.sleep(for: stay)
            if !Task.isCancelled { self?.tool.dictation.dismiss() }
        }
    }
}

extension Message {
    var words: String {
        switch self {
        case .kept(let k): k.why
        case .needsMicrophone: "Dictate cannot hear you yet. Allow the microphone, then hold the key again."
        case .needsAccessibility: "Dictate may not type into other apps yet. Allow it under Accessibility, then hold the key again."
        case .needsSpeech: "Allow Speech Recognition, then hold the key again. It works on this Mac only."
        case .noLanguage: "The language is not installed on this Mac, so Dictate does not listen. Choose another one in Dictate's settings."
        case .password: "This is a password field. Dictate does not listen or type here."
        case .nothingHeard: "Nothing was understood. Hold the key while you speak."
        case .trouble(let what): what
        }
    }
    /// A kept text stays until the user has decided.
    var stays: Duration? {
        switch self {
        case .kept: nil
        case .nothingHeard, .password: .seconds(4)
        default: .seconds(10)
        }
    }
    var need: Need? {
        switch self {
        case .needsMicrophone: .microphone
        case .needsAccessibility: .accessibility
        case .needsSpeech: .speech
        default: nil
        }
    }
}

struct PanelView: View {
    let tool: DictateTool
    private var d: Dictation { tool.dictation }

    var body: some View {
        VStack {
            Spacer(minLength: 0)
            content
                .frame(maxWidth: 500, alignment: .leading)
                .padding(.horizontal, 20).padding(.vertical, 14)
                .background(Color(hex: 0x072A35).opacity(0.97), in: .rect(cornerRadius: 20, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(d.phase == .listening ? Palette.teal.bright.opacity(0.7) : Tone.edge, lineWidth: d.phase == .listening ? 1.5 : 1))
                .shadow(color: .black.opacity(0.35), radius: 12, y: 4)
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .foregroundStyle(.white)
        .environment(\.colorScheme, .dark)
        .environment(\.palette, .teal)
    }

    @ViewBuilder private var content: some View {
        switch d.phase {
        case .idle: EmptyView()
        case .listening: busy("Listening", hint: "Let go to type · Esc drops it")
        case .working: busy("One moment", hint: "Esc drops it")
        case .telling(let m): telling(m)
        }
    }

    private func busy(_ title: String, hint: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                if d.phase == .listening { Circle().fill(Color(hex: 0xFF5A52)).frame(width: 10, height: 10).accessibilityHidden(true) } else { ProgressView().controlSize(.mini) }
                Text(title).font(.system(size: 14, weight: .semibold))
                if let name = d.target?.name { Text(name).font(.system(size: 13)).foregroundStyle(Tone.secondary).lineLimit(1) }
                if d.phase == .listening { Loudness(level: d.level) }
                Spacer(minLength: 12)
                Text(hint).font(.system(size: 12)).foregroundStyle(Tone.tertiary).lineLimit(1).layoutPriority(1)
            }
            // The end is what the user looks at while speaking
            if !d.heard.isEmpty { Text(d.heard.count > 220 ? "…" + d.heard.suffix(220) : d.heard).font(.system(size: 16)).lineLimit(5).fixedSize(horizontal: false, vertical: true) }
        }
    }

    private func telling(_ m: Message) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Image(systemName: m == .nothingHeard ? "ear" : m == .password ? "lock.fill" : "exclamationmark.circle.fill").foregroundStyle(m == .nothingHeard ? Palette.teal.bright : Tone.warning).accessibilityHidden(true)
                Text(m.words).font(.system(size: 14, weight: .medium)).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            if case .kept(let k) = m { Text(k.text).font(.system(size: 15)).lineLimit(5).foregroundStyle(.white.opacity(0.9)).fixedSize(horizontal: false, vertical: true) }
            HStack(spacing: 8) {
                Spacer(minLength: 0)
                switch m {
                case .kept(let k):
                    Button("Keep for later") { d.dismiss() }.buttonStyle(.chip)
                    Button("Copy") { tool.copy(k.text); d.remove(k.id) }.buttonStyle(.chip)
                case .noLanguage:
                    Button("Settings") { d.dismiss(); tool.showSettings() }.buttonStyle(.chip)
                default:
                    if let need = m.need { Button("Allow…") { tool.ask(need) }.buttonStyle(.chip) }
                    Button("Close") { d.dismiss() }.buttonStyle(.chip)
                }
            }
        }
    }
}

/// Five bars that follow the voice.
private struct Loudness: View {
    let level: Float
    var body: some View {
        HStack(spacing: 3) {
            ForEach(0..<5, id: \.self) { n in
                Capsule().fill(Palette.teal.bright.opacity(level * 5 > Float(n) + 0.3 ? 1 : 0.25)).frame(width: 3, height: [7, 11, 15, 11, 7][n])
            }
        }
        .accessibilityHidden(true)
    }
}
