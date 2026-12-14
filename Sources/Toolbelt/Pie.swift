import AppKit
import ApplicationServices
import Carbon

/// One wedge of the pie: an app, a file or folder, a website, a shell command, a text snippet or a built-in action.
struct PieSlice: Codable, Identifiable, Hashable {
    enum Kind: String, Codable, CaseIterable {
        case app, file, url, command, snippet, action
    }

    var id = UUID()
    var kind: Kind
    var name: String
    /// App or file path, URL string, shell command, snippet text, or a `BuiltinAction` raw value.
    var value: String

    var subtitle: String {
        switch kind {
        case .app: return "App"
        case .file: return (value as NSString).abbreviatingWithTildeInPath
        case .url: return value
        case .command: return value
        case .snippet: return "Snippet: " + value.replacingOccurrences(of: "\n", with: " ")
        case .action: return BuiltinAction(rawValue: value)?.detail ?? "Action"
        }
    }
}

enum BuiltinAction: String, CaseIterable {
    case grabFiles, pasteFiles, screenshotToClipboard, screenshotToShelf, windowToClipboard, latestScreenshot, newShelf, clipboardShelf, clipboardHistory, searchSnippets, browseFiles, localPorts, agentSessions, search

    var title: String {
        switch self {
        case .grabFiles: return "Grab Files"
        case .pasteFiles: return "Paste Files"
        case .screenshotToClipboard: return "Screenshot to Clipboard"
        case .screenshotToShelf: return "Screenshot to Shelf"
        case .windowToClipboard: return "Window to Clipboard"
        case .latestScreenshot: return "Latest Screenshot"
        case .newShelf: return "New Shelf"
        case .clipboardShelf: return "Clipboard to Shelf"
        case .clipboardHistory: return "Clipboard History"
        case .searchSnippets: return "Search Snippets"
        case .browseFiles: return "Browse Files"
        case .localPorts: return "Local Ports"
        case .agentSessions: return "Agent Sessions"
        case .search: return "Search"
        }
    }

    var detail: String {
        switch self {
        case .grabFiles: return "Put the files selected in Finder on a shelf and the clipboard"
        case .pasteFiles: return "Attach the grabbed files in the app in front"
        case .screenshotToClipboard: return "Select an area; it's ready to paste"
        case .screenshotToShelf: return "Select an area; it's copied and put on a shelf to drag"
        case .windowToClipboard: return "Click a window; it's ready to paste"
        case .latestScreenshot: return "Copy your newest screenshot and put it on a shelf"
        case .newShelf: return "Open an empty shelf"
        case .clipboardShelf: return "Open a shelf holding the clipboard"
        case .clipboardHistory: return "Search what you copied and paste it again"
        case .searchSnippets: return "Find a saved snippet and paste it"
        case .browseFiles: return "Recent downloads and saved files, by type, with previews"
        case .localPorts: return "See the dev servers running on this Mac, open them or kill them"
        case .agentSessions: return "See the Claude Code, Codex and Antigravity sessions that are running, go to one or kill it"
        case .search: return "Find apps, files and settings, like Spotlight"
        }
    }

    var symbol: String {
        switch self {
        case .grabFiles: return "hand.raised"
        case .pasteFiles: return "paperclip"
        case .screenshotToClipboard: return "camera.viewfinder"
        case .screenshotToShelf: return "photo.badge.plus"
        case .windowToClipboard: return "macwindow"
        case .latestScreenshot: return "clock.arrow.circlepath"
        case .newShelf: return "tray.and.arrow.down"
        case .clipboardShelf: return "doc.on.clipboard"
        case .clipboardHistory: return "clipboard"
        case .searchSnippets: return "text.quote"
        case .browseFiles: return "folder"
        case .localPorts: return "network"
        case .agentSessions: return "terminal"
        case .search: return "magnifyingglass"
        }
    }
}

/// The saved list of slices.
@MainActor
final class PieStore: ObservableObject {
    static let shared = PieStore()
    static let maxSlices = 10
    private static let key = "pieSlices"

    @Published var slices: [PieSlice] {
        didSet { save() }
    }

    private init() {
        if let data = UserDefaults.standard.data(forKey: Self.key),
           let saved = try? JSONDecoder().decode([PieSlice].self, from: data) {
            slices = saved
        } else {
            slices = Self.starterSlices()
        }
    }

    private func save() {
        if let data = try? JSONEncoder().encode(slices) {
            UserDefaults.standard.set(data, forKey: Self.key)
        }
    }

    /// The apps already on this Mac that people reach for most, plus the screenshot action.
    private static func starterSlices() -> [PieSlice] {
        let wanted = ["Claude", "Google Chrome", "Slack", "Ghostty", "Obsidian", "Spotify", "Finder"]
        var result: [PieSlice] = wanted.compactMap { name in
            let candidates = ["/Applications/\(name).app", "/System/Library/CoreServices/\(name).app"]
            guard let path = candidates.first(where: { FileManager.default.fileExists(atPath: $0) }) else { return nil }
            return PieSlice(kind: .app, name: name, value: path)
        }
        result.append(PieSlice(kind: .action, name: BuiltinAction.screenshotToClipboard.title, value: BuiltinAction.screenshotToClipboard.rawValue))
        return result
    }

    func add(_ slice: PieSlice) {
        guard slices.count < Self.maxSlices else { NSSound.beep(); return }
        slices.append(slice)
    }
}

/// Icons for slices, cached since the pie draws them every time it opens.
@MainActor
enum SliceIcon {
    private static var cache: [String: NSImage] = [:]

    static func image(for slice: PieSlice) -> NSImage {
        let key = slice.kind.rawValue + "|" + slice.value
        if let cached = cache[key] { return cached }
        let image: NSImage
        switch slice.kind {
        case .app, .file:
            image = NSWorkspace.shared.icon(forFile: slice.value)
        case .url:
            image = symbol("globe")
        case .command:
            image = symbol("terminal")
        case .snippet:
            image = symbol("text.quote")
        case .action:
            image = symbol(BuiltinAction(rawValue: slice.value)?.symbol ?? "bolt")
        }
        cache[key] = image
        return image
    }

    /// Whether the icon is a template symbol (tinted to match) rather than a full-color app or file icon.
    static func isSymbol(_ slice: PieSlice) -> Bool { slice.kind != .app && slice.kind != .file }

    private static func symbol(_ name: String) -> NSImage {
        let config = NSImage.SymbolConfiguration(pointSize: 22, weight: .medium)
        let image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(config) ?? NSImage()
        image.isTemplate = true
        return image
    }
}

/// Runs a slice.
@MainActor
enum SliceRunner {
    static func run(_ slice: PieSlice) {
        switch slice.kind {
        case .app:
            let config = NSWorkspace.OpenConfiguration()
            config.activates = true
            NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: slice.value), configuration: config) { _, error in
                if let error { NSLog("Toolbelt: couldn't open \(slice.value): \(error)") }
            }
        case .file:
            NSWorkspace.shared.open(URL(fileURLWithPath: slice.value))
        case .url:
            var text = slice.value.trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.contains("://") { text = "https://" + text }
            if let url = URL(string: text) { NSWorkspace.shared.open(url) } else { NSSound.beep() }
        case .command:
            runCommand(slice.value)
        case .snippet:
            paste(slice.value)
        case .action:
            guard let action = BuiltinAction(rawValue: slice.value) else { return }
            perform(action)
        }
    }

    static func perform(_ action: BuiltinAction) {
        let app = AppDelegate.shared!
        switch action {
        case .grabFiles: FileClip.grab()
        case .pasteFiles: FileClip.paste()
        case .screenshotToClipboard: Screenshots.capture(.area, toShelf: false)
        case .screenshotToShelf: Screenshots.capture(.area, toShelf: true)
        case .windowToClipboard: Screenshots.capture(.window, toShelf: false)
        case .latestScreenshot: Screenshots.latestToClipboardAndShelf()
        case .newShelf: app.newShelf()
        case .clipboardShelf: app.newShelfFromClipboard()
        case .clipboardHistory: app.clipboard.open()
        case .searchSnippets: app.snippets.open()
        case .browseFiles: app.files.open()
        case .localPorts: app.ports.open()
        case .agentSessions: app.ports.open(mode: .agents)
        case .search: app.search.open()
        }
    }

    /// Runs in a login shell so PATH matches Terminal. Output is dropped; a failure beeps.
    private static func runCommand(_ command: String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/zsh")
        process.arguments = ["-lc", command]
        process.currentDirectoryURL = FileManager.default.homeDirectoryForCurrentUser
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        process.terminationHandler = { finished in
            if finished.terminationStatus != 0 {
                DispatchQueue.main.async { NSSound.beep() }
            }
        }
        do { try process.run() } catch { NSSound.beep() }
    }

    /// Puts the text on the clipboard and, when Accessibility is allowed, pastes it into the app in front.
    private static func paste(_ text: String) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(text, forType: .string)
        Keystroke.commandV()
    }
}
