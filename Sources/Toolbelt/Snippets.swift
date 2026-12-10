import AppKit
import ApplicationServices
import Carbon

/// A saved piece of text. Typing its keyword anywhere replaces the keyword with the text.
struct Snippet: Codable, Identifiable, Hashable {
    var id = UUID()
    var name: String
    var text: String
    /// Optional. Empty means the snippet is only reachable from the snippet search.
    var keyword = ""

    func matches(_ query: String) -> Bool {
        [name, keyword, text].contains { $0.localizedCaseInsensitiveContains(query) }
    }
}

/// The saved snippets, in the order they're listed.
@MainActor
final class SnippetStore: ObservableObject {
    static let shared = SnippetStore()
    private static let key = "snippets"

    @Published var snippets: [Snippet] {
        didSet {
            save()
            SnippetExpander.shared.refresh()
        }
    }

    private init() {
        if let data = UserDefaults.standard.data(forKey: Self.key),
           let saved = try? JSONDecoder().decode([Snippet].self, from: data) {
            snippets = saved
        } else {
            snippets = []
        }
    }

    private func save() {
        if let data = try? JSONEncoder().encode(snippets) {
            UserDefaults.standard.set(data, forKey: Self.key)
        }
    }

    /// Adds the snippet, or replaces the one with the same id.
    func upsert(_ snippet: Snippet) {
        if let index = snippets.firstIndex(where: { $0.id == snippet.id }) {
            snippets[index] = snippet
        } else {
            snippets.append(snippet)
        }
    }

    func delete(_ id: UUID) {
        snippets.removeAll { $0.id == id }
    }

    /// Another snippet whose keyword is the same as this one or overlaps its start, if any.
    func conflict(for keyword: String, excluding id: UUID) -> Snippet? {
        guard !keyword.isEmpty else { return nil }
        // One keyword that starts with another would never get typed: the shorter fires first.
        return snippets.first { $0.id != id && !$0.keyword.isEmpty && ($0.keyword.hasPrefix(keyword) || keyword.hasPrefix($0.keyword)) }
    }
}

/// Fills in the placeholders a snippet can hold.
@MainActor
enum SnippetText {
    static let placeholders: [(String, String)] = [
        ("{clipboard}", "what's on the clipboard"),
        ("{date}", "today's date"),
        ("{time}", "the time now"),
        ("{datetime}", "date and time"),
        ("{day}", "the weekday"),
        ("{uuid}", "a new UUID"),
        ("{cursor}", "where the cursor ends up"),
    ]

    private static let maxCursorBack = 500

    /// The text to paste, and how many characters the cursor should move back afterwards for `{cursor}`.
    static func expand(_ text: String, clipboard: String?) -> (text: String, cursorBack: Int) {
        let now = Date()
        func format(date: DateFormatter.Style, time: DateFormatter.Style) -> String {
            DateFormatter.localizedString(from: now, dateStyle: date, timeStyle: time)
        }
        let weekday = DateFormatter()
        weekday.dateFormat = "EEEE"
        var result = text
        let values: [(String, () -> String)] = [
            ("{date}", { format(date: .medium, time: .none) }),
            ("{time}", { format(date: .none, time: .short) }),
            ("{datetime}", { format(date: .medium, time: .short) }),
            ("{day}", { weekday.string(from: now) }),
            ("{uuid}", { UUID().uuidString }),
        ]
        for (token, value) in values where result.contains(token) {
            result = result.replacingOccurrences(of: token, with: value())
        }
        // Mark the cursor before the clipboard goes in, so braces in copied text are left alone.
        var cursorBack = 0
        let marker = "\u{FFFC}toolbelt-cursor\u{FFFC}"
        if let range = result.range(of: "{cursor}") {
            result.replaceSubrange(range, with: marker)
            result = result.replacingOccurrences(of: "{cursor}", with: "")
        }
        result = result.replacingOccurrences(of: "{clipboard}", with: clipboard ?? "")
        if let range = result.range(of: marker) {
            cursorBack = result[range.upperBound...].count
            // Each step back is a key press, so a long tail (say a big clipboard after the cursor) isn't worth it.
            if cursorBack > maxCursorBack { cursorBack = 0 }
            result.removeSubrange(range)
        }
        return (result, cursorBack)
    }
}

/// Pastes a snippet into the app in front and then puts the clipboard back the way it was.
@MainActor
enum SnippetPaster {
    static func paste(_ snippet: Snippet) {
        ClipboardWatcher.shared.flush()
        let pb = NSPasteboard.general
        let expanded = SnippetText.expand(snippet.text, clipboard: pb.string(forType: .string))
        guard AXIsProcessTrusted() else {
            // Can't press ⌘V yet: leave the text on the clipboard so a manual ⌘V works, and ask for access.
            write(expanded.text)
            Keystroke.commandV()
            return
        }
        // A clipboard from another device would have to be fetched to be saved; that one isn't put back.
        let remote = (pb.types ?? []).contains { $0.rawValue == "com.apple.is-remote-clipboard" }
        let saved: [[(NSPasteboard.PasteboardType, Data)]] = remote ? [] : (pb.pasteboardItems ?? []).map { item in
            item.types.compactMap { type in item.data(forType: type).map { (type, $0) } }
        }
        write(expanded.text)
        let written = pb.changeCount
        Keystroke.commandV {
            // Let the app take the paste before anything else happens.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                if expanded.cursorBack > 0 { Keystroke.tap(kVK_LeftArrow, count: expanded.cursorBack) }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                // Only if the snippet is still what's there: anything copied in the meantime stays.
                guard !saved.isEmpty, pb.changeCount == written else { return }
                pb.clearContents()
                pb.writeObjects(saved.map { pairs in
                    let item = NSPasteboardItem()
                    for (type, data) in pairs { item.setData(data, forType: type) }
                    return item
                })
                ClipboardWatcher.shared.skipCurrentChange()
            }
        }
    }

    /// Puts the snippet on the clipboard without pasting.
    static func copy(_ snippet: Snippet) {
        ClipboardWatcher.shared.flush()
        let pb = NSPasteboard.general
        write(SnippetText.expand(snippet.text, clipboard: pb.string(forType: .string)).text)
    }

    private static func write(_ text: String) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(text, forType: .string)
        // A snippet isn't something that was copied, so keep it out of the clipboard history.
        ClipboardWatcher.shared.skipCurrentChange()
    }
}

/// Watches typing for snippet keywords and swaps them for their text. It only listens while at least one
/// snippet has a keyword and the setting is on, and it remembers nothing but the last few characters typed.
/// macOS delivers other apps' keys only to apps allowed under Accessibility.
@MainActor
final class SnippetExpander {
    static let shared = SnippetExpander()
    private static let bufferLimit = 64

    private var monitors: [Any] = []
    private var observer: NSObjectProtocol?
    private var trustTimer: Timer?
    private var buffer = ""
    private var keywords: [(keyword: String, id: UUID)] = []
    /// True while Toolbelt's own keystrokes are going out, so they aren't read back as typing.
    private var expanding = false

    /// Starts or stops listening to match Settings and the saved snippets.
    func refresh() {
        stop()
        keywords = SnippetStore.shared.snippets
            .filter { !$0.keyword.isEmpty }
            .map { ($0.keyword, $0.id) }
            .sorted { $0.keyword.count > $1.keyword.count } // the longest match wins
        guard Settings.snippetExpansionEnabled, !keywords.isEmpty else { return }
        guard AXIsProcessTrusted() else {
            // No access yet: look again now and then, and start as soon as it's granted.
            let timer = Timer(timeInterval: 3, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated {
                    if AXIsProcessTrusted() { self?.refresh() }
                }
            }
            timer.tolerance = 1
            RunLoop.main.add(timer, forMode: .common)
            trustTimer = timer
            return
        }
        if let keys = NSEvent.addGlobalMonitorForEvents(matching: .keyDown, handler: { [weak self] event in
            MainActor.assumeIsolated { self?.typed(event) }
        }) { monitors.append(keys) }
        // A click moves the cursor, so whatever was typed before no longer sits in front of it.
        if let clicks = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown], handler: { [weak self] _ in
            MainActor.assumeIsolated { self?.buffer = "" }
        }) { monitors.append(clicks) }
        observer = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification,
                                                                     object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.buffer = "" }
        }
    }

    private func stop() {
        monitors.forEach(NSEvent.removeMonitor)
        monitors.removeAll()
        if let observer { NSWorkspace.shared.notificationCenter.removeObserver(observer) }
        observer = nil
        trustTimer?.invalidate()
        trustTimer = nil
        buffer = ""
    }

    private func typed(_ event: NSEvent) {
        guard !expanding else { return }
        let flags = event.modifierFlags.intersection([.command, .control])
        guard flags.isEmpty else { buffer = ""; return }
        if Int(event.keyCode) == kVK_Delete {
            // ⌥⌫ takes out a whole word, so what's left in front of the cursor is no longer known.
            if event.modifierFlags.contains(.option) { buffer = "" } else if !buffer.isEmpty { buffer.removeLast() }
            return
        }
        guard let characters = event.characters, characters.count == 1, let scalar = characters.unicodeScalars.first,
              !CharacterSet.controlCharacters.contains(scalar), !(0xF700...0xF8FF).contains(scalar.value) else {
            // Return, Tab, Esc, arrows and the like end the run of typing.
            buffer = ""
            return
        }
        buffer.append(characters)
        if buffer.count > Self.bufferLimit { buffer.removeFirst(buffer.count - Self.bufferLimit) }
        guard let match = keywords.first(where: { buffer.hasSuffix($0.keyword) }),
              let snippet = SnippetStore.shared.snippets.first(where: { $0.id == match.id }) else { return }
        buffer = ""
        expanding = true
        // Rub out the keyword, then paste the text in its place.
        Keystroke.tap(kVK_Delete, count: match.keyword.count)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { SnippetPaster.paste(snippet) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in self?.expanding = false }
    }
}
