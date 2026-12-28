import AppKit
import DictateCore
import NovrinKit
import NovrinUI
import SwiftUI

struct HomePage: View {
    let tool: DictateTool
    @State private var trial = ""

    var body: some View {
        VStack(spacing: 0) {
            IntroPage(.dictate, title: "Dictate", tagline: "Hold a key, speak, let go. The text appears where your cursor is.", features: [
                "Right where you write", "Clean text, without um and uh", "Your own words and names", "Your voice never leaves this Mac",
            ]) {
                if tool.need == nil { ready } else { missing }
            }
            if let need = tool.need { GoButton("Allow") { tool.ask(need) }.accessibilityLabel("Allow \(need.title)").padding(.bottom, 18) }
        }
    }

    private var ready: some View {
        VStack(alignment: .leading, spacing: 10) {
            if tool.dictation.knowsLanguages, tool.dictation.language == nil {
                Text("The language is not installed on this Mac. Choose one in Settings.").font(.system(size: 14)).foregroundStyle(Tone.warning)
            } else if !tool.keyWorks {
                Text("\(tool.store.settings.key.label) is taken by another app. Choose another key in Settings.").font(.system(size: 14)).foregroundStyle(Tone.warning)
            } else {
                Text("Try it: click here, hold \(tool.store.settings.key.label) and speak.").font(.system(size: 14)).foregroundStyle(Tone.secondary)
            }
            TextField("Try it here", text: $trial, prompt: Text("Your text appears here"), axis: .vertical).lineLimit(2...3).textFieldStyle(.plain).font(.system(size: 15))
                .padding(12).background(.white.opacity(0.1), in: .rect(cornerRadius: 12)).overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Tone.edge))
        }
    }

    private var missing: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("macOS has to allow this first:").font(.system(size: 14)).foregroundStyle(Tone.secondary)
            ForEach(Need.allCases.filter { $0 != .speech || !tool.has(.speech) }) { need in
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Image(systemName: tool.has(need) ? "checkmark.circle.fill" : "circle").foregroundStyle(tool.has(need) ? Palette.teal.bright : Tone.warning).accessibilityLabel(tool.has(need) ? "Given" : "Missing")
                    VStack(alignment: .leading, spacing: 1) {
                        Text(need.title).font(.system(size: 14, weight: .semibold))
                        Text(need.use).font(.system(size: 13)).foregroundStyle(Tone.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                }
                .accessibilityElement(children: .combine)
            }
        }
    }
}

/// A page of cards that scrolls when the window is small.
struct Cards<Content: View>: View {
    @ViewBuilder let content: Content
    var body: some View {
        ScrollView { VStack(spacing: 14) { content }.frame(maxWidth: 680).padding(.horizontal, 40).padding(.bottom, 40).frame(maxWidth: .infinity) }
    }
}

private struct Field: View {
    let title: String, hint: String
    @Binding var text: String
    var enter: () -> Void = {}
    var body: some View {
        TextField(title, text: $text, prompt: Text(hint).foregroundStyle(.white.opacity(0.45))).textFieldStyle(.plain).font(.system(size: 14)).padding(.horizontal, 10).frame(height: 30)
            .background(.white.opacity(0.1), in: .rect(cornerRadius: 9)).overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(Tone.edge)).onSubmit(enter).accessibilityLabel(title)
    }
}

private struct RemoveButton: View {
    let what: String
    let action: () -> Void
    var body: some View {
        Button(action: action) { Image(systemName: "xmark").font(.system(size: 11, weight: .bold)).frame(width: 26, height: 26).contentShape(Rectangle()) }
            .buttonStyle(.plain).foregroundStyle(Tone.secondary).help("Remove").accessibilityLabel("Remove \(what)")
    }
}

struct WordsPage: View {
    let tool: DictateTool
    @State private var word = ""
    @State private var from = ""
    @State private var to = ""
    private var store: DictateStore { tool.store }

    var body: some View {
        Cards {
            PageHead("Words", note: "Names Dictate should know, and short words that become longer text.").padding(.bottom, 8)
            Card("Your words") {
                Text("Write them the way they should appear, such as a name or a company.").font(.system(size: 13)).foregroundStyle(Tone.secondary)
                HStack(spacing: 8) {
                    Field(title: "New word", hint: "New word", text: $word, enter: addWord)
                    Button("Add", action: addWord).buttonStyle(.chip).disabled(word.isBlank)
                }
                ForEach(store.settings.words, id: \.self) { w in
                    HStack { Text(w).font(.system(size: 14, weight: .medium)).lineLimit(1); Spacer(); RemoveButton(what: w) { store.update { $0.words.removeAll { $0 == w } } } }
                }
            }
            Card("Replacements") {
                Text("When you say the left one, Dictate types the right one.").font(.system(size: 13)).foregroundStyle(Tone.secondary)
                HStack(spacing: 8) {
                    Field(title: "You say", hint: "You say", text: $from, enter: addReplacement)
                    Image(systemName: "arrow.right").foregroundStyle(Tone.tertiary).accessibilityHidden(true)
                    Field(title: "Dictate types", hint: "Dictate types", text: $to, enter: addReplacement)
                    Button("Add", action: addReplacement).buttonStyle(.chip).disabled(from.isBlank || to.isBlank)
                }
                ForEach(store.settings.replacements) { r in
                    HStack(spacing: 10) {
                        Text(r.from).font(.system(size: 14, weight: .medium)).lineLimit(1)
                        Image(systemName: "arrow.right").font(.system(size: 11)).foregroundStyle(Tone.tertiary).accessibilityLabel("becomes")
                        Text(r.to).font(.system(size: 14)).lineLimit(2)
                        Spacer()
                        RemoveButton(what: r.from) { store.update { $0.replacements.removeAll { $0.id == r.id } } }
                    }
                }
            }
        }
    }

    private func addWord() {
        let w = word.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !w.isEmpty else { return }
        store.update { s in s.words.removeAll { $0.lowercased() == w.lowercased() }; s.words.insert(w, at: 0) }
        word = ""
    }
    private func addReplacement() {
        guard !from.isBlank, !to.isBlank else { return }
        let r = Replacement(from: from.trimmingCharacters(in: .whitespacesAndNewlines), to: to.trimmingCharacters(in: .whitespacesAndNewlines))
        store.update { s in s.replacements.removeAll { $0.from.lowercased() == r.from.lowercased() }; s.replacements.insert(r, at: 0) }
        from = ""; to = ""
    }
}

private extension String { var isBlank: Bool { allSatisfy(\.isWhitespace) } }

struct TextsPage: View {
    let tool: DictateTool
    @State private var asks = false
    private var d: Dictation { tool.dictation }

    var body: some View {
        Cards {
            PageHead("Texts", note: "What was not typed waits here until you copy it, remove it or quit Dictate.").padding(.bottom, 8)
            if !d.waiting.isEmpty {
                Card("Waiting for you") {
                    ForEach(d.waiting) { k in
                        VStack(alignment: .leading, spacing: 4) {
                            row(k.text) { tool.copy(k.text); d.remove(k.id) } remove: { d.remove(k.id) }
                            Text(k.why).font(.system(size: 12)).foregroundStyle(Tone.warning).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
            Card("History") {
                SettingRow("Keep the last 100 texts", note: "Off at first. The texts stay on this Mac. Sound is never kept.") {
                    Toggle("Keep the last 100 texts", isOn: Binding { tool.store.settings.keepsHistory } set: { on in tool.store.update { $0.keepsHistory = on } }).toggleStyle(.switch).labelsHidden()
                }
                if !tool.store.history.isEmpty {
                    ForEach(tool.store.history) { h in
                        VStack(alignment: .leading, spacing: 2) {
                            row(h.text) { tool.copy(h.text) } remove: { tool.store.forget(h.id) }
                            Text(h.date.formatted(date: .abbreviated, time: .shortened)).font(.system(size: 12)).foregroundStyle(Tone.tertiary)
                        }
                    }
                }
                if !tool.store.history.isEmpty || d.last != nil || !d.waiting.isEmpty {
                    HStack { Spacer(); Button("Delete All Texts…") { asks = true }.buttonStyle(.chip) }
                }
            }
        }
        .confirmationDialog("Delete all texts?", isPresented: $asks) {
            Button("Delete", role: .destructive) { d.forgetAll() }
        } message: { Text("The history, the waiting texts and the last text are deleted. This cannot be undone.") }
    }

    private func row(_ text: String, copy: @escaping () -> Void, remove: @escaping () -> Void) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Text(text).font(.system(size: 14)).lineLimit(4).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            Button("Copy", action: copy).buttonStyle(.chip)
            RemoveButton(what: "this text", action: remove)
        }
    }
}

struct SettingsPage: View {
    let tool: DictateTool
    @State private var atLogin = LoginItem.isOn
    @State private var loginProblem: String?
    @State private var keyProblem: String?
    private var store: DictateStore { tool.store }
    private func setting<T>(_ path: WritableKeyPath<DictateSettings, T>) -> Binding<T> { Binding { store.settings[keyPath: path] } set: { new in store.update { $0[keyPath: path] = new } } }
    private var combo: KeyCombo? { if case .combo(let c) = store.settings.key { c } else { nil } }

    var body: some View {
        Cards {
            PageHead("Settings").padding(.bottom, 8)
            Card("The key to hold") {
                SettingRow("One key", note: "Held alone. Shortcuts with this key still work.") {
                    HStack(spacing: 8) {
                        keyButton("Right ⌥", .rightOption)
                        keyButton("Right ⌘", .rightCommand)
                    }
                }
                SettingRow("Or your own shortcut", note: keyProblem ?? (tool.keyWorks ? "For keyboards without these keys." : "This shortcut is taken by another app.")) {
                    ShortcutField(combo) { tool.change(key: .combo($0)) }
                }
            }
            Card("Language") {
                SettingRow("You speak", note: "Only languages that are on this Mac are here.") {
                    if tool.dictation.languages.isEmpty { Text(tool.dictation.knowsLanguages ? "None installed" : "Looking…").foregroundStyle(Tone.warning) } else {
                        Picker("Language", selection: Binding { tool.dictation.language ?? "" } set: { new in store.update { $0.language = new } }) {
                            if tool.dictation.language == nil { Text("Choose one").tag("") }
                            ForEach(tool.dictation.languages.sorted { DictateTool.name(of: $0) < DictateTool.name(of: $1) }, id: \.self) { Text(DictateTool.name(of: $0)).tag($0) }
                        }
                        .labelsHidden().fixedSize()
                    }
                }
                SettingRow("Another language", note: "Dictate downloads nothing itself. In Keyboard settings, add the language under Dictation; macOS then installs it.") {
                    Button("Open Keyboard") { DictateTool.openKeyboardSettings() }.buttonStyle(.chip)
                }
            }
            Card("Clean text") {
                toggle("Leave out um and uh", "And what other languages say instead.", \.dropsFillers)
                toggle("Spoken commands", "New line, new paragraph, full stop, question mark, exclamation mark.", \.obeysCommands)
                toggle("A space at the end", "So that the next text does not stick to it.", \.endsWithSpace)
            }
            Card("Permissions") {
                ForEach(Need.allCases.filter { $0 != .speech || !tool.has(.speech) }) { need in
                    SettingRow(need.title, note: need.use) {
                        if tool.has(need) { Image(systemName: "checkmark.circle.fill").foregroundStyle(Palette.teal.bright).accessibilityLabel("Given") } else { Button("Allow…") { tool.ask(need) }.buttonStyle(.chip) }
                    }
                }
            }
            Card("General") {
                SettingRow("Open at login", note: loginProblem ?? "Dictate only works while it is running.") {
                    Toggle("Open at login", isOn: Binding(get: { atLogin }, set: setLogin)).toggleStyle(.switch).labelsHidden()
                }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in atLogin = LoginItem.isOn }
    }

    private func keyButton(_ title: String, _ choice: KeyChoice) -> some View {
        let on = store.settings.key == choice
        return Button { keyProblem = tool.change(key: choice) } label: { HStack(spacing: 6) { if on { Image(systemName: "checkmark").accessibilityHidden(true) }; Text(title) } }
            .buttonStyle(.chip).accessibilityAddTraits(on ? .isSelected : [])
    }
    private func toggle(_ title: String, _ note: String, _ path: WritableKeyPath<DictateSettings, Bool>) -> some View {
        SettingRow(title, note: note) { Toggle(title, isOn: setting(path)).toggleStyle(.switch).labelsHidden() }
    }
    private func setLogin(_ on: Bool) {
        loginProblem = nil
        do { try LoginItem.set(on) } catch { loginProblem = "macOS did not accept this: \(error.localizedDescription)" }
        if on, LoginItem.needsApproval { loginProblem = "Allow Novrin Dictate in Login Items to finish."; LoginItem.openSettings() }
        atLogin = LoginItem.isOn
    }
}
