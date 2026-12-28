import AppKit
import DictateCore
import NovrinKit
import NovrinUI
import SwiftUI

@MainActor @Observable final class Navigation { var section = "home" }

struct RootView: View {
    let tool: DictateTool
    @Bindable var navigation: Navigation
    private let sections = [
        AppSection("home", "Dictate", emblem: .dictate, palette: .teal),
        AppSection("words", "Words", emblem: .words, palette: .orange),
        AppSection("texts", "Texts", emblem: .texts, palette: .blue),
        AppSection("settings", "Settings", emblem: .settings, palette: .indigo, atBottom: true),
    ]

    var body: some View {
        Shell(sections, current: $navigation.section) { id in
            VStack(spacing: 10) {
                if let problem = tool.store.problem {
                    HStack(spacing: 14) {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Tone.warning).accessibilityHidden(true)
                        Text(problem).font(.system(size: 13, weight: .medium)).fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                        Button("Dismiss") { tool.store.problem = nil }.buttonStyle(.chip)
                    }
                    .padding(.horizontal, 14).padding(.vertical, 8).background(.white.opacity(0.1), in: .rect(cornerRadius: 12)).padding(.horizontal, 8)
                }
                switch id {
                case "words": WordsPage(tool: tool)
                case "texts": TextsPage(tool: tool)
                case "settings": SettingsPage(tool: tool)
                default: HomePage(tool: tool)
                }
            }
        }
    }
}

@MainActor final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, NSMenuDelegate {
    let navigation = Navigation()
    private(set) var tool: DictateTool!
    private var status: NSStatusItem?
    private(set) lazy var window: NSWindow = {
        let w = AppWindow.make(title: "Novrin Dictate", content: RootView(tool: tool, navigation: navigation))
        w.delegate = self
        return w
    }()

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.mainMenu = MainMenu.make(app: "Novrin Dictate")
        #if DEBUG
        if let invented = Demo.tool() {
            tool = invented
            tool.showSettings = { [weak self] in self?.open("settings") }
            if SelfTest.runIfAsked(self) || Snapshot.runIfAsked(self) { return }
            tool.start(listens: false)
            makeStatusItem()
            Demo.play(tool)
            return showWindow()
        }
        #endif
        tool = DictateTool(folder: AppFolder(app: "Novrin Dictate"), sound: Microphone(), recogniser: LocalRecogniser(), destination: Typist(), access: MacAccess(), board: .general)
        tool.showSettings = { [weak self] in self?.open("settings") }
        makeStatusItem()
        tool.start()
        let event = NSAppleEventManager.shared().currentAppleEvent
        let atLogin = event?.eventID == kAEOpenApplication && event?.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue == keyAELaunchedAsLogInItem
        if !atLogin || tool.store.problem != nil || tool.need != nil || !tool.keyWorks { showWindow() }
    }

    func applicationDidBecomeActive(_ notification: Notification) { tool?.appBecameActive() }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool { showWindow(); return true }
    func applicationWillTerminate(_ notification: Notification) { tool?.stop() }

    /// The Dock icon is there while the window is.
    func windowWillClose(_ notification: Notification) { NSApp.setActivationPolicy(.accessory) }

    @objc private func showWindow() {
        NSApp.setActivationPolicy(.regular)
        window.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }
    private func open(_ section: String) { navigation.section = section; showWindow() }

    // MARK: Menu bar

    private func makeStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        let menu = NSMenu()
        menu.delegate = self
        item.menu = menu
        status = item
        followListening()
    }

    /// Red while the microphone is on.
    private func followListening() {
        let on = withObservationTracking { tool.dictation.phase == .listening } onChange: { [weak self] in Task { @MainActor in self?.followListening() } }
        let image = NSImage(systemSymbolName: on ? "mic.fill" : "mic", accessibilityDescription: on ? "Novrin Dictate is listening" : "Novrin Dictate")
        status?.button?.image = on ? image?.withSymbolConfiguration(.init(paletteColors: [.systemRed])) : image
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let line = tool.need.map { "\($0.title) is not allowed yet" } ?? (tool.dictation.knowsLanguages && tool.dictation.language == nil ? "The language is not installed" : "Hold \(tool.store.settings.key.label) and speak")
        menu.addItem(withTitle: line, action: nil, keyEquivalent: "").isEnabled = false
        menu.addItem(.separator())
        let last = menu.addItem(withTitle: "Copy Last Text", action: tool.dictation.last == nil ? nil : #selector(copyLast), keyEquivalent: "")
        last.target = self
        menu.addItem(withTitle: "Open Novrin Dictate", action: #selector(showWindow), keyEquivalent: "").target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
    }
    @objc func copyLast() { if let t = tool.dictation.last { tool.copy(t) } }
}

IconExport.runIfAsked(emblem: .dictate, palette: .teal)
let delegate = AppDelegate()
NSApplication.shared.delegate = delegate
NSApp.setActivationPolicy(.accessory)
NSApp.run()
