import Carbon
import Foundation

enum Settings {
    static let defaults = UserDefaults.standard

    /// Every rebindable shortcut, with its default.
    enum Shortcut: String, CaseIterable {
        case pie, search, grabFiles, pasteFiles, newShelf, clipboardShelf, screenshotToClipboard, screenshotToShelf, clipboardHistory, snippets, files, ports

        var title: String {
            switch self {
            case .pie: return "Open the pie"
            case .search: return "Open search"
            case .grabFiles: return "Grab files selected in Finder"
            case .pasteFiles: return "Paste grabbed files"
            case .newShelf: return "New shelf"
            case .clipboardShelf: return "New shelf from clipboard"
            case .screenshotToClipboard: return "Screenshot to clipboard"
            case .screenshotToShelf: return "Screenshot to clipboard and shelf"
            case .clipboardHistory: return "Open clipboard history"
            case .snippets: return "Search snippets"
            case .files: return "Browse files"
            case .ports: return "Show local ports"
            }
        }

        var defaultCombo: KeyCombo? {
            switch self {
            case .pie: return KeyCombo(keyCode: kVK_ANSI_Grave, modifiers: optionKey)
            case .search: return KeyCombo(keyCode: kVK_Space, modifiers: optionKey)
            case .grabFiles: return KeyCombo(keyCode: kVK_ANSI_C, modifiers: optionKey | shiftKey)
            case .pasteFiles: return KeyCombo(keyCode: kVK_ANSI_V, modifiers: optionKey | shiftKey)
            case .newShelf: return KeyCombo(keyCode: kVK_ANSI_D, modifiers: optionKey | shiftKey)
            case .clipboardShelf: return nil
            case .screenshotToClipboard: return KeyCombo(keyCode: kVK_ANSI_S, modifiers: optionKey | shiftKey)
            case .screenshotToShelf: return KeyCombo(keyCode: kVK_ANSI_A, modifiers: optionKey | shiftKey)
            case .clipboardHistory: return KeyCombo(keyCode: kVK_ANSI_V, modifiers: optionKey)
            case .snippets: return KeyCombo(keyCode: kVK_ANSI_S, modifiers: optionKey)
            case .files: return KeyCombo(keyCode: kVK_ANSI_F, modifiers: optionKey)
            case .ports: return KeyCombo(keyCode: kVK_ANSI_P, modifiers: optionKey)
            }
        }

        var key: String { "shortcut." + rawValue }
    }

    static func register() {
        defaults.register(defaults: [
            "shakeEnabled": true,
            "notchEnabled": true,
            "shakeSensitivity": 1,
            "removeAfterDrag": false,
            "historyLimit": 50,
            "copyNewScreenshots": true,
            "shelfNewScreenshots": false,
            "clipboardHistoryEnabled": true,
            "clipboardRetentionDays": 30,
            "snippetExpansionEnabled": true,
            "searchFiles": true,
            "searchFileContents": true,
        ])
    }

    static func combo(_ shortcut: Shortcut) -> KeyCombo? {
        guard let saved = defaults.string(forKey: shortcut.key) else { return shortcut.defaultCombo }
        return saved.isEmpty ? nil : KeyCombo(string: saved) // empty string = turned off
    }

    static func setCombo(_ combo: KeyCombo?, for shortcut: Shortcut) {
        defaults.set(combo?.string ?? "", forKey: shortcut.key)
    }

    static var shakeEnabled: Bool { defaults.bool(forKey: "shakeEnabled") }
    static var notchEnabled: Bool { defaults.bool(forKey: "notchEnabled") }
    static var removeAfterDrag: Bool { defaults.bool(forKey: "removeAfterDrag") }
    static var historyLimit: Int { max(10, defaults.integer(forKey: "historyLimit")) }
    static var copyNewScreenshots: Bool { defaults.bool(forKey: "copyNewScreenshots") }
    static var shelfNewScreenshots: Bool { defaults.bool(forKey: "shelfNewScreenshots") }
    static var clipboardHistoryEnabled: Bool { defaults.bool(forKey: "clipboardHistoryEnabled") }
    /// The folders the file browser lists. Downloads and Desktop until changed.
    static var fileFolders: [URL] {
        get {
            if let saved = defaults.stringArray(forKey: "fileFolders") { return saved.map { URL(fileURLWithPath: $0, isDirectory: true) } }
            let home = FileManager.default.homeDirectoryForCurrentUser
            return [home.appendingPathComponent("Downloads", isDirectory: true), home.appendingPathComponent("Desktop", isDirectory: true)]
        }
        set { defaults.set(newValue.map(\.path), forKey: "fileFolders") }
    }

    static var snippetExpansionEnabled: Bool { defaults.bool(forKey: "snippetExpansionEnabled") }
    static var searchFiles: Bool { defaults.bool(forKey: "searchFiles") }
    static var searchFileContents: Bool { defaults.bool(forKey: "searchFileContents") }
    /// How long unpinned clipboard entries are kept; 0 keeps them until the entry cap.
    static var clipboardRetentionDays: Int { max(0, defaults.integer(forKey: "clipboardRetentionDays")) }

    /// Direction changes needed, and how far (in points) each swing must travel.
    static var shakeThresholds: (reversals: Int, travel: CGFloat) {
        switch defaults.integer(forKey: "shakeSensitivity") {
        // Tuned for a trackpad, where long swings are awkward mid-drag.
        case 0: return (3, 30)
        case 2: return (2, 14)
        default: return (2, 22)
        }
    }

    static var didFirstLaunch: Bool {
        get { defaults.bool(forKey: "didFirstLaunch") }
        set { defaults.set(newValue, forKey: "didFirstLaunch") }
    }
}
