import Foundation
import NovrinKit
import Observation

/// The key to hold.
public enum KeyChoice: Codable, Equatable, Sendable {
    case rightOption, rightCommand
    case combo(KeyCombo)

    @MainActor public var label: String {
        switch self {
        case .rightOption: "Right ⌥"
        case .rightCommand: "Right ⌘"
        case .combo(let c): c.label
        }
    }
}

public struct DictateSettings: Codable, Equatable, Sendable {
    public var key = KeyChoice.rightOption
    /// Nil until the user chooses: then the Mac's own language is used.
    public var language: String?
    public var dropsFillers = true
    public var obeysCommands = true
    public var endsWithSpace = true
    public var keepsHistory = false
    public var words: [String] = []
    public var replacements: [Replacement] = []

    public init() {}
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        key = try c.decodeIfPresent(KeyChoice.self, forKey: .key) ?? key
        language = try c.decodeIfPresent(String.self, forKey: .language)
        dropsFillers = try c.decodeIfPresent(Bool.self, forKey: .dropsFillers) ?? dropsFillers
        obeysCommands = try c.decodeIfPresent(Bool.self, forKey: .obeysCommands) ?? obeysCommands
        endsWithSpace = try c.decodeIfPresent(Bool.self, forKey: .endsWithSpace) ?? endsWithSpace
        keepsHistory = try c.decodeIfPresent(Bool.self, forKey: .keepsHistory) ?? keepsHistory
        words = try c.decodeIfPresent([String].self, forKey: .words) ?? words
        replacements = try c.decodeIfPresent([Replacement].self, forKey: .replacements) ?? replacements
    }
}

public struct PastText: Codable, Equatable, Identifiable, Sendable {
    public var id = UUID()
    public let text: String
    public let date: Date
    public init(text: String, date: Date) {
        self.text = text
        self.date = date
    }
}

/// Settings and history on disk. Without the history switched on, no text is ever written.
@MainActor @Observable public final class DictateStore {
    public private(set) var settings = DictateSettings()
    public private(set) var history: [PastText] = []
    public var problem: String?
    static let longestHistory = 100

    @ObservationIgnored private let settingsFile: JSONStore<DictateSettings>
    @ObservationIgnored private let historyFile: JSONStore<[PastText]>
    /// The file is there but cannot be read; saving would lose it.
    @ObservationIgnored private var settingsLocked = false
    @ObservationIgnored private var historyLocked = false

    public init(folder: AppFolder) {
        settingsFile = JSONStore(folder: folder, name: "settings.json")
        historyFile = JSONStore(folder: folder, name: "history.json")
        do {
            switch try settingsFile.load() {
            case .value(let v): settings = v
            case .missing: break
            case .damaged(let kept): problem = "The settings could not be read, so Dictate started again without them. The old file is kept as “\(kept.lastPathComponent)”."
            }
        } catch {
            settingsLocked = true
            problem = "The settings could not be opened. Changes to them will not be saved. \(error.localizedDescription)"
        }
        do {
            // A damaged history would stay on the disk where the delete button cannot see it, so it goes
            switch try historyFile.load() {
            case .value(let v): history = v
            case .missing: break
            case .damaged(let kept):
                try FileManager.default.removeItem(at: kept)
                problem = problem ?? "The history could not be read, so it was deleted."
            }
        } catch {
            historyLocked = true
            problem = problem ?? "The history could not be opened. \(error.localizedDescription)"
        }
    }

    public func update(_ change: (inout DictateSettings) -> Void) {
        var new = settings
        change(&new)
        guard new != settings else { return }
        settings = new
        guard !settingsLocked else { return }
        do { try settingsFile.save(new) } catch { problem = "The settings could not be saved. \(error.localizedDescription)" }
    }

    public func remember(_ text: String, at date: Date = Date()) {
        guard settings.keepsHistory, !historyLocked else { return }
        history.insert(PastText(text: text.trimmingCharacters(in: .whitespacesAndNewlines), date: date), at: 0)
        history = Array(history.prefix(Self.longestHistory))
        saveHistory()
    }

    public func forget(_ id: PastText.ID) {
        history.removeAll { $0.id == id }
        saveHistory()
    }

    /// The file itself goes, not only what is in it.
    public func forgetAll() {
        do {
            try FileManager.default.removeItem(at: historyFile.folder.file(historyFile.name))
        } catch CocoaError.fileNoSuchFile {
        } catch {
            problem = "The history could not be deleted. \(error.localizedDescription)"
            return
        }
        history = []
        historyLocked = false
    }

    private func saveHistory() {
        if history.isEmpty { return forgetAll() }
        do { try historyFile.save(history) } catch { problem = "The history could not be saved. \(error.localizedDescription)" }
    }

    public func cleaner(for language: String) -> Cleaner {
        Cleaner(language: language, dropsFillers: settings.dropsFillers, obeysCommands: settings.obeysCommands, endsWithSpace: settings.endsWithSpace,
                words: settings.words, replacements: settings.replacements)
    }
}
