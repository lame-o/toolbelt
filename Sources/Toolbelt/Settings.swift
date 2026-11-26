import Carbon
import Foundation

enum Settings {
    static let defaults = UserDefaults.standard

    /// Every rebindable shortcut, with its default.
    enum Shortcut: String, CaseIterable {
        case pie, grabFiles, pasteFiles, newShelf, clipboardShelf, screenshotToClipboard, screenshotToShelf

        var title: String {
            switch self {
            case .pie: return "Open the pie"
            case .grabFiles: return "Grab files selected in Finder"
            case .pasteFiles: return "Paste grabbed files"
            case .newShelf: return "New shelf"
            case .clipboardShelf: return "New shelf from clipboard"
            case .screenshotToClipboard: return "Screenshot to clipboard"
            case .screenshotToShelf: return "Screenshot to clipboard and shelf"
            }
        }

        var defaultCombo: KeyCombo? {
            switch self {
            case .pie: return KeyCombo(keyCode: kVK_ANSI_Grave, modifiers: optionKey)
            case .grabFiles: return KeyCombo(keyCode: kVK_ANSI_C, modifiers: optionKey | shiftKey)
            case .pasteFiles: return KeyCombo(keyCode: kVK_ANSI_V, modifiers: optionKey | shiftKey)
            case .newShelf: return KeyCombo(keyCode: kVK_ANSI_D, modifiers: optionKey | shiftKey)
            case .clipboardShelf: return nil
            case .screenshotToClipboard: return KeyCombo(keyCode: kVK_ANSI_S, modifiers: optionKey | shiftKey)
            case .screenshotToShelf: return KeyCombo(keyCode: kVK_ANSI_A, modifiers: optionKey | shiftKey)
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
