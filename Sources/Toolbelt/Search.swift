import AppKit
import Carbon
import CoreServices
import SwiftUI

// The search box: one field that finds apps, files, System Settings panes, Toolbelt's own actions and snippets,
// and does sums, like Spotlight. Files come from the Spotlight index macOS already keeps, so nothing is
// crawled or stored here; apps are listed from the Applications folders each time the box opens.

/// One thing the search can open.
struct SearchResult: Identifiable {
    enum Icon {
        /// The Finder icon of a file or app.
        case file(String)
        case symbol(String, Color)
    }

    let id: String
    let section: SearchSection
    let title: String
    var subtitle = ""
    let icon: Icon
    var score: Double
    /// What Return does, for the footer.
    var actionLabel = "Open"
    /// A file or app on disk, for Show in Finder and Copy Path.
    var path: String?
    let run: @MainActor () -> Void

    /// Identity on screen: the same thing moving into Top Hit is a new row, not the old one carried over.
    var rowKey: String { "\(section.rawValue)|\(id)" }
}

enum SearchSection: Int, CaseIterable {
    case top, apps, settings, toolbelt, snippets, files, web

    var title: String {
        switch self {
        case .top: return "Top Hit"
        case .apps: return "Applications"
        case .settings: return "System Settings"
        case .toolbelt: return "Toolbelt"
        case .snippets: return "Snippets"
        case .files: return "Files"
        case .web: return "Web"
        }
    }

    /// The most rows a section shows.
    var limit: Int {
        switch self {
        case .top: return 1
        case .apps: return 6
        case .files: return 8
        default: return 4
        }
    }
}

struct SearchGroup: Identifiable {
    let section: SearchSection
    let results: [SearchResult]
    var id: Int { section.rawValue }
}

// MARK: Matching

enum Fuzzy {
    /// How well `query` matches `name`, from 0 (not at all) to 100 (exactly).
    static func score(_ query: String, _ name: String) -> Double {
        let q = query.lowercased().trimmingCharacters(in: .whitespaces)
        let n = name.lowercased()
        guard !q.isEmpty, !n.isEmpty else { return 0 }
        if n == q { return 100 }
        if n.hasPrefix(q) { return 90 - min(Double(n.count - q.count), 20) * 0.4 }
        let nameWords = words(name)
        if nameWords.contains(where: { $0.hasPrefix(q) }) { return 78 }
        let queryWords = q.split(separator: " ").map(String.init)
        if queryWords.count > 1, queryWords.allSatisfy({ part in nameWords.contains { $0.hasPrefix(part) } }) { return 76 }
        // "vsc" for Visual Studio Code.
        if q.count >= 2, !q.contains(" "), String(nameWords.compactMap(\.first)).hasPrefix(q) { return 72 }
        if n.contains(q) { return 60 }
        let letters = q.filter { $0 != " " }
        // Letters in order ("gchr" for Google Chrome), only once enough is typed to mean something.
        if letters.count >= 4, nameWords.first?.first == letters.first, isSubsequence(letters, of: n) { return 30 }
        return 0
    }

    /// The words in a name, split at spaces, punctuation and camel case ("PowerPoint" is power + point).
    static func words(_ name: String) -> [String] {
        var result: [String] = []
        var current = ""
        var previousWasLower = false
        for character in name {
            if character.isLetter || character.isNumber {
                if character.isUppercase && previousWasLower && !current.isEmpty {
                    result.append(current)
                    current = ""
                }
                current.append(character)
                previousWasLower = character.isLowercase
            } else {
                if !current.isEmpty { result.append(current) }
                current = ""
                previousWasLower = false
            }
        }
        if !current.isEmpty { result.append(current) }
        return result.map { $0.lowercased() }
    }

    private static func isSubsequence(_ needle: String, of haystack: String) -> Bool {
        var index = haystack.startIndex
        for character in needle {
            guard let found = haystack[index...].firstIndex(of: character) else { return false }
            index = haystack.index(after: found)
        }
        return true
    }
}

/// Learns what you pick, so the thing you usually open for "ch" comes first next time.
@MainActor
enum SearchMemory {
    private static let picksKey = "search.picks"
    private static let countsKey = "search.counts"
    private static var picks: [String: String] = UserDefaults.standard.dictionary(forKey: picksKey) as? [String: String] ?? [:]
    private static var counts: [String: Int] = UserDefaults.standard.dictionary(forKey: countsKey) as? [String: Int] ?? [:]

    static func record(query: String, id: String) {
        let q = query.lowercased().trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return }
        // Every start of what was typed points at this pick: "c", "ch", "chr"...
        var prefix = ""
        for character in q.prefix(16) {
            prefix.append(character)
            picks[prefix] = id
        }
        counts[id, default: 0] += 1
        if picks.count > 3000 { picks.removeAll() }
        if counts.count > 1000 { counts = counts.filter { $0.value > 1 } }
        UserDefaults.standard.set(picks, forKey: picksKey)
        UserDefaults.standard.set(counts, forKey: countsKey)
    }

    static func boost(query: String, id: String) -> Double {
        let q = query.lowercased().trimmingCharacters(in: .whitespaces)
        let picked: Double = picks[q] == id ? 30 : 0
        return picked + min(Double(counts[id] ?? 0) * 1.5, 10)
    }
}

/// Sums typed into the box: + - * / % ^ and brackets. Never runs anything but arithmetic.
enum Calculator {
    static func evaluate(_ text: String) -> Double? {
        var cleaned = text.replacingOccurrences(of: ",", with: "")
            .replacingOccurrences(of: "×", with: "*").replacingOccurrences(of: "÷", with: "/")
            .replacingOccurrences(of: "x", with: "*")
            .replacingOccurrences(of: " ", with: "")
        if cleaned.hasPrefix("=") { cleaned.removeFirst() }
        // Worth a row only when it's a sum, not a lone number.
        guard cleaned.contains(where: \.isNumber),
              cleaned.dropFirst().contains(where: { "+-*/%^".contains($0) }) || cleaned.contains("(") else { return nil }
        var parser = Parser(chars: Array(cleaned))
        guard let value = parser.expression(), parser.index == parser.chars.count, value.isFinite else { return nil }
        return value
    }

    static func format(_ value: Double, grouped: Bool) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.maximumFractionDigits = 10
        formatter.usesGroupingSeparator = grouped
        return formatter.string(from: NSNumber(value: value)) ?? String(value)
    }

    private struct Parser {
        let chars: [Character]
        var index = 0

        private var peek: Character? { index < chars.count ? chars[index] : nil }

        mutating func expression() -> Double? {
            guard var value = term() else { return nil }
            while let op = peek, op == "+" || op == "-" {
                index += 1
                guard let rhs = term() else { return nil }
                value = op == "+" ? value + rhs : value - rhs
            }
            return value
        }

        private mutating func term() -> Double? {
            guard var value = power() else { return nil }
            while let op = peek, op == "*" || op == "/" || op == "%" {
                index += 1
                guard let rhs = power() else { return nil }
                switch op {
                case "*": value *= rhs
                case "/": value /= rhs
                default: value = value.truncatingRemainder(dividingBy: rhs)
                }
            }
            return value
        }

        private mutating func power() -> Double? {
            guard let base = unary() else { return nil }
            guard peek == "^" else { return base }
            index += 1
            guard let exponent = power() else { return nil }
            return pow(base, exponent)
        }

        private mutating func unary() -> Double? {
            if peek == "-" { index += 1; return unary().map { -$0 } }
            if peek == "+" { index += 1; return unary() }
            return primary()
        }

        private mutating func primary() -> Double? {
            if peek == "(" {
                index += 1
                guard let value = expression(), peek == ")" else { return nil }
                index += 1
                return value
            }
            let start = index
            while let c = peek, c.isNumber || c == "." { index += 1 }
            guard index > start, let number = Double(String(chars[start..<index])) else { return nil }
            // "18%" is a percentage; "18 % 5" (a number after it) is a remainder.
            if peek == "%" {
                let next = index + 1 < chars.count ? chars[index + 1] : nil
                if next == nil || !(next!.isNumber || next == "(" || next == ".") {
                    index += 1
                    return number / 100
                }
            }
            return number
        }
    }
}

// MARK: Sources

struct AppEntry {
    let name: String
    let path: String
}

enum AppCatalog {
    private static let queue = DispatchQueue(label: "toolbelt.search-apps", qos: .userInitiated)

    /// Lists apps in the usual folders (and one folder down, like Utilities) off the main thread.
    static func scan(completion: @escaping @MainActor ([AppEntry]) -> Void) {
        queue.async {
            let home = FileManager.default.homeDirectoryForCurrentUser.path
            let roots = ["/Applications", "/System/Applications", home + "/Applications", "/System/Library/CoreServices/Applications"]
            var seen = Set<String>()
            var apps: [AppEntry] = []
            func add(_ path: String) {
                let resolved = (path as NSString).resolvingSymlinksInPath
                guard seen.insert(resolved).inserted else { return }
                var name = FileManager.default.displayName(atPath: path)
                if name.hasSuffix(".app") { name = String(name.dropLast(4)) }
                apps.append(AppEntry(name: name, path: path))
            }
            for root in roots {
                for entry in (try? FileManager.default.contentsOfDirectory(atPath: root)) ?? [] where !entry.hasPrefix(".") {
                    let path = root + "/" + entry
                    if entry.hasSuffix(".app") {
                        add(path)
                    } else {
                        var isFolder: ObjCBool = false
                        guard FileManager.default.fileExists(atPath: path, isDirectory: &isFolder), isFolder.boolValue else { continue }
                        for inner in (try? FileManager.default.contentsOfDirectory(atPath: path)) ?? [] where inner.hasSuffix(".app") {
                            add(path + "/" + inner)
                        }
                    }
                }
            }
            add("/System/Library/CoreServices/Finder.app")
            DispatchQueue.main.async { completion(apps) }
        }
    }
}

struct FileHit {
    let path: String
    let name: String
    let lastUsed: Date?
    /// Found by the words inside it rather than its name.
    let byContent: Bool
}

/// Asks the Spotlight index for files by name, and by the text inside them.
enum FileSearch {
    private static let queue = DispatchQueue(label: "toolbelt.search-files", qos: .userInitiated)

    static func run(_ query: String, contents: Bool, completion: @escaping @MainActor ([FileHit]) -> Void) {
        queue.async {
            let words = query.lowercased().split(separator: " ")
                .map { $0.filter { $0 != "\"" && $0 != "\\" && $0 != "*" && $0 != "'" } }
                .filter { !$0.isEmpty }
            guard !words.isEmpty else { DispatchQueue.main.async { completion([]) }; return }
            let byName = words.map { "kMDItemFSName == \"*\($0)*\"cd" }.joined(separator: " && ")
            var hits = search(byName, max: 60, byContent: false)
            if contents, query.count >= 3 {
                let byText = words.map { "kMDItemTextContent == \"\($0)*\"cdw" }.joined(separator: " && ")
                let known = Set(hits.map(\.path))
                hits += search(byText, max: 20, byContent: true).filter { !known.contains($0.path) }
            }
            DispatchQueue.main.async { completion(hits) }
        }
    }

    /// The folders searched: everything in your home folder except Library (caches and app data), plus iCloud Drive.
    private static var scopes: [String] {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        var folders = ((try? FileManager.default.contentsOfDirectory(atPath: home)) ?? [])
            .filter { !$0.hasPrefix(".") && $0 != "Library" }
            .map { home + "/" + $0 }
        let iCloud = home + "/Library/Mobile Documents/com~apple~CloudDocs"
        if FileManager.default.fileExists(atPath: iCloud) { folders.append(iCloud) }
        return folders
    }

    /// Folders full of build output and dependencies, never what you're looking for. Hidden folders are skipped too.
    private static let junk = ["/node_modules/", "/DerivedData/", "/Pods/", "/site-packages/"]

    private static func search(_ queryString: String, max: Int, byContent: Bool) -> [FileHit] {
        guard let query = MDQueryCreate(kCFAllocatorDefault, queryString as CFString, nil, nil) else { return [] }
        MDQuerySetMaxCount(query, max)
        MDQuerySetSearchScope(query, scopes as CFArray, 0)
        guard MDQueryExecute(query, CFOptionFlags(kMDQuerySynchronous.rawValue)) else { return [] }
        var hits: [FileHit] = []
        for index in 0..<MDQueryGetResultCount(query) {
            guard let raw = MDQueryGetResultAtIndex(query, index) else { continue }
            let item = Unmanaged<MDItem>.fromOpaque(raw).takeUnretainedValue()
            guard let path = MDItemCopyAttribute(item, kMDItemPath) as? String,
                  !junk.contains(where: path.contains), !path.contains("/."), !path.hasSuffix(".app") else { continue }
            let used = MDItemCopyAttribute(item, kMDItemLastUsedDate) as? Date
                ?? MDItemCopyAttribute(item, kMDItemContentModificationDate) as? Date
            hits.append(FileHit(path: path, name: (path as NSString).lastPathComponent, lastUsed: used, byContent: byContent))
        }
        return hits
    }
}

/// System Settings panes worth jumping to, with the words people search for them by.
private struct SettingsPane {
    let name: String
    let id: String
    let keywords: String

    static let all: [SettingsPane] = [
        .init(name: "Wi-Fi", id: "com.apple.wifi-settings-extension", keywords: "wifi wireless internet network"),
        .init(name: "Bluetooth", id: "com.apple.BluetoothSettings", keywords: "headphones airpods devices"),
        .init(name: "Network", id: "com.apple.Network-Settings.extension", keywords: "ethernet internet dns proxy"),
        .init(name: "VPN", id: "com.apple.NetworkExtensionSettingsUI.NESettingsUIExtension", keywords: "vpn"),
        .init(name: "Battery", id: "com.apple.Battery-Settings.extension", keywords: "power energy charging"),
        .init(name: "General", id: "com.apple.systempreferences.GeneralSettings", keywords: "general"),
        .init(name: "About This Mac", id: "com.apple.SystemProfiler.AboutExtension", keywords: "about serial model macos version"),
        .init(name: "Software Update", id: "com.apple.Software-Update-Settings.extension", keywords: "update upgrade macos"),
        .init(name: "Storage", id: "com.apple.settings.Storage", keywords: "disk space"),
        .init(name: "AirDrop & Handoff", id: "com.apple.AirDrop-Handoff-Settings.extension", keywords: "airdrop handoff airplay"),
        .init(name: "Login Items & Extensions", id: "com.apple.LoginItems-Settings.extension", keywords: "startup login items open at login"),
        .init(name: "Language & Region", id: "com.apple.Localization-Settings.extension", keywords: "language region locale"),
        .init(name: "Date & Time", id: "com.apple.Date-Time-Settings.extension", keywords: "date time clock timezone"),
        .init(name: "Sharing", id: "com.apple.Sharing-Settings.extension", keywords: "computer name file sharing screen sharing remote"),
        .init(name: "Time Machine", id: "com.apple.Time-Machine-Settings.extension", keywords: "backup"),
        .init(name: "Transfer or Reset", id: "com.apple.Transfer-Reset-Settings.extension", keywords: "erase reset"),
        .init(name: "Startup Disk", id: "com.apple.Startup-Disk-Settings.extension", keywords: "boot"),
        .init(name: "Accessibility", id: "com.apple.Accessibility-Settings.extension", keywords: "zoom voiceover contrast"),
        .init(name: "Appearance", id: "com.apple.Appearance-Settings.extension", keywords: "dark mode light accent color"),
        .init(name: "Control Center", id: "com.apple.ControlCenter-Settings.extension", keywords: "menu bar"),
        .init(name: "Desktop & Dock", id: "com.apple.Desktop-Settings.extension", keywords: "dock stage manager hot corners mission control windows"),
        .init(name: "Displays", id: "com.apple.Displays-Settings.extension", keywords: "monitor resolution brightness night shift screen"),
        .init(name: "Wallpaper", id: "com.apple.Wallpaper-Settings.extension", keywords: "background desktop picture"),
        .init(name: "Notifications", id: "com.apple.Notifications-Settings.extension", keywords: "alerts banners"),
        .init(name: "Sound", id: "com.apple.Sound-Settings.extension", keywords: "volume audio output input microphone speakers"),
        .init(name: "Focus", id: "com.apple.Focus-Settings.extension", keywords: "do not disturb"),
        .init(name: "Screen Time", id: "com.apple.Screen-Time-Settings.extension", keywords: "limits"),
        .init(name: "Lock Screen", id: "com.apple.Lock-Screen-Settings.extension", keywords: "screen saver sleep password"),
        .init(name: "Privacy & Security", id: "com.apple.settings.PrivacySecurity.extension", keywords: "permissions accessibility screen recording full disk access filevault"),
        .init(name: "Touch ID & Password", id: "com.apple.Touch-ID-Settings.extension", keywords: "fingerprint password"),
        .init(name: "Users & Groups", id: "com.apple.Users-Groups-Settings.extension", keywords: "accounts guest"),
        .init(name: "Internet Accounts", id: "com.apple.Internet-Accounts-Settings.extension", keywords: "email google accounts"),
        .init(name: "Keyboard", id: "com.apple.Keyboard-Settings.extension", keywords: "shortcuts dictation input sources key repeat"),
        .init(name: "Trackpad", id: "com.apple.Trackpad-Settings.extension", keywords: "gestures click scroll"),
        .init(name: "Mouse", id: "com.apple.Mouse-Settings.extension", keywords: "pointer scroll"),
        .init(name: "Printers & Scanners", id: "com.apple.Print-Scan-Settings.extension", keywords: "printer"),
        .init(name: "Spotlight", id: "com.apple.Spotlight-Settings.extension", keywords: "search"),
        .init(name: "Siri", id: "com.apple.Siri-Settings.extension", keywords: "apple intelligence"),
        .init(name: "Apple Account", id: "com.apple.systempreferences.AppleIDSettings", keywords: "icloud apple id"),
    ]
}

// MARK: Model

@MainActor
final class SearchModel: ObservableObject {
    @Published var query = ""
    @Published private(set) var groups: [SearchGroup] = []
    @Published var selectedID: String?
    /// Bumped each time the box opens, so the view can put the cursor back in the field.
    @Published var openCount = 0

    var apps: [AppEntry] = []
    var files: [FileHit] = []
    /// False until the arrow keys are used, so late file results can't pull the selection away from you.
    var userMoved = false

    var flat: [SearchResult] { groups.flatMap(\.results) }

    var selected: SearchResult? {
        let all = flat
        return all.first { $0.id == selectedID } ?? all.first
    }

    func move(_ delta: Int) {
        let all = flat
        guard !all.isEmpty else { return }
        let current = all.firstIndex { $0.id == selectedID } ?? 0
        selectedID = all[min(max(current + delta, 0), all.count - 1)].id
        userMoved = true
    }

    /// Ranks everything against the query and groups it, the best match first.
    func rebuild() {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else {
            groups = []
            selectedID = nil
            return
        }
        var results: [SearchResult] = []

        if let value = Calculator.evaluate(q) {
            let text = Calculator.format(value, grouped: false)
            results.append(SearchResult(id: "calc", section: .top, title: "= " + Calculator.format(value, grouped: true),
                                        subtitle: q, icon: .symbol("equal", .orange), score: 1000, actionLabel: "Copy",
                                        run: {
                                            let pb = NSPasteboard.general
                                            pb.clearContents()
                                            pb.setString(text, forType: .string)
                                        }))
        }

        for app in apps {
            let score = Fuzzy.score(q, app.name)
            guard score > 0 else { continue }
            let id = "app:" + app.path
            results.append(SearchResult(id: id, section: .apps, title: app.name, icon: .file(app.path),
                                        score: score + 6 + SearchMemory.boost(query: q, id: id), path: app.path, run: {
                                            let config = NSWorkspace.OpenConfiguration()
                                            config.activates = true
                                            NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: app.path), configuration: config) { _, _ in }
                                        }))
        }

        for pane in SettingsPane.all {
            let score = max(Fuzzy.score(q, pane.name), Fuzzy.score(q, pane.keywords) * 0.75)
            guard score > 0 else { continue }
            let id = "setting:" + pane.id
            results.append(SearchResult(id: id, section: .settings, title: pane.name, subtitle: "System Settings",
                                        icon: .file("/System/Applications/System Settings.app"),
                                        score: score + SearchMemory.boost(query: q, id: id), run: {
                                            if let url = URL(string: "x-apple.systempreferences:" + pane.id) { NSWorkspace.shared.open(url) }
                                        }))
        }

        for action in BuiltinAction.allCases where action != .search {
            let score = max(Fuzzy.score(q, action.title), Fuzzy.score(q, action.detail) * 0.6)
            guard score > 0 else { continue }
            let id = "action:" + action.rawValue
            results.append(SearchResult(id: id, section: .toolbelt, title: action.title, subtitle: action.detail,
                                        icon: .symbol(action.symbol, .indigo), score: score + SearchMemory.boost(query: q, id: id),
                                        actionLabel: "Run", run: {
                                            // Let the box get out of the way first: some actions put up a crosshair or another window.
                                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { SliceRunner.perform(action) }
                                        }))
        }
        let settingsScore = max(Fuzzy.score(q, "Toolbelt Settings"), Fuzzy.score(q, "preferences") * 0.7)
        if settingsScore > 0 {
            results.append(SearchResult(id: "action:settings", section: .toolbelt, title: "Toolbelt Settings",
                                        subtitle: "Shortcuts, pie slices, snippets and more", icon: .symbol("gearshape.fill", .gray),
                                        score: settingsScore, run: { AppDelegate.shared.showSettings() }))
        }

        for snippet in SnippetStore.shared.snippets where snippet.matches(q) {
            let id = "snippet:" + snippet.id.uuidString
            let score = max(Fuzzy.score(q, snippet.name), Fuzzy.score(q, snippet.keyword), 40)
            results.append(SearchResult(id: id, section: .snippets, title: snippet.name.isEmpty ? "Snippet" : snippet.name,
                                        subtitle: snippet.text.replacingOccurrences(of: "\n", with: " "),
                                        icon: .symbol("text.quote", .green), score: score * 0.9 + SearchMemory.boost(query: q, id: id),
                                        actionLabel: "Paste", run: {
                                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.06) { SnippetPaster.paste(snippet) }
                                        }))
        }

        let home = FileManager.default.homeDirectoryForCurrentUser.path
        for hit in files {
            let nameScore = Fuzzy.score(q, hit.name)
            guard nameScore > 0 || hit.byContent else { continue }
            var recency: Double = 0
            if let used = hit.lastUsed {
                let age = -used.timeIntervalSinceNow
                recency = age < 86_400 ? 10 : age < 7 * 86_400 ? 6 : age < 30 * 86_400 ? 3 : 0
            }
            let id = "file:" + hit.path
            let base = hit.byContent ? 22 : nameScore * 0.8
            let folder = (hit.path as NSString).deletingLastPathComponent
            let shown = folder.hasPrefix(home) ? "~" + folder.dropFirst(home.count) : folder
            results.append(SearchResult(id: id, section: .files, title: hit.name,
                                        subtitle: (hit.byContent ? "Contains “\(q)” · " : "") + shown,
                                        icon: .file(hit.path), score: base + recency + SearchMemory.boost(query: q, id: id),
                                        path: hit.path, run: { NSWorkspace.shared.open(URL(fileURLWithPath: hit.path)) }))
        }

        if let url = Self.webAddress(q) {
            results.append(SearchResult(id: "web:open", section: .web, title: "Open " + url.absoluteString,
                                        icon: .symbol("safari", .blue), score: 70, run: { NSWorkspace.shared.open(url) }))
        }
        var components = URLComponents(string: "https://www.google.com/search")!
        components.queryItems = [URLQueryItem(name: "q", value: q)]
        if let url = components.url {
            results.append(SearchResult(id: "web:search", section: .web, title: "Search the web for “\(q)”",
                                        icon: .symbol("magnifyingglass", .blue), score: 1, run: { NSWorkspace.shared.open(url) }))
        }

        // The single best match goes on top, the way Spotlight shows a Top Hit.
        results.sort { $0.score > $1.score }
        var grouped: [SearchSection: [SearchResult]] = [:]
        if let best = results.first, best.score >= 50 || best.id == "calc" {
            grouped[.top] = [SearchResult(id: best.id, section: .top, title: best.title, subtitle: best.subtitle, icon: best.icon,
                                          score: best.score, actionLabel: best.actionLabel, path: best.path, run: best.run)]
            results.removeFirst()
        }
        for result in results where result.section != .top {
            if grouped[result.section, default: []].count < result.section.limit {
                grouped[result.section, default: []].append(result)
            }
        }
        // Calculator rows only ever sit on top.
        groups = SearchSection.allCases.compactMap { section in
            guard let items = grouped[section], !items.isEmpty else { return nil }
            return SearchGroup(section: section, results: items)
        }
        let all = flat
        if !userMoved || !all.contains(where: { $0.id == selectedID }) {
            selectedID = all.first?.id
        }
    }

    /// A typed web address such as "github.com/lame-o", or nil.
    private static func webAddress(_ text: String) -> URL? {
        guard !text.contains(" "), text.contains(".") else { return nil }
        let full = text.contains("://") ? text : "https://" + text
        guard let url = URL(string: full), let host = url.host, let tld = host.split(separator: ".").last,
              tld.count >= 2, tld.allSatisfy(\.isLetter) else { return nil }
        return url
    }
}

// MARK: Window

/// A glass bar that drops a list of results under it as you type. The app in front stays active until
/// something is opened.
@MainActor
final class SearchPanelController: NSObject, NSWindowDelegate {
    static let width: CGFloat = 700
    static let barHeight: CGFloat = 56
    static let rowHeight: CGFloat = 42
    static let headerHeight: CGFloat = 26
    static let footerHeight: CGFloat = 32
    static let maxListHeight: CGFloat = 430

    private let model = SearchModel()
    private let panel: PiePanel
    private var monitors: [Any] = []
    private var queryWatch: Any?
    private var groupsWatch: Any?
    /// Where the top edge of the box sits while it's open, so it grows downward.
    private var top: CGFloat = 0
    private var fileWork: DispatchWorkItem?
    private var fileGeneration = 0

    var contentView: NSView? { panel.contentView }
    var isVisible: Bool { panel.isVisible }
    var debugState: String { "selected=\(model.selectedID ?? "nil") rows=" + model.flat.map(\.rowKey).joined(separator: ",") }

    override init() {
        panel = PiePanel(contentRect: NSRect(x: 0, y: 0, width: Self.width, height: Self.barHeight),
                         styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        super.init()
        panel.isFloatingPanel = true
        panel.level = .popUpMenu
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.animationBehavior = .none
        panel.delegate = self

        let view = SearchView(model: model,
                              onRun: { [weak self] id in self?.run(id) })
        let host = NSHostingView(rootView: view)
        host.sizingOptions = []
        host.autoresizingMask = [.width, .height]
        let glass = NSGlassEffectView()
        glass.cornerRadius = 22
        glass.contentView = host
        panel.contentView = glass

        queryWatch = model.$query.dropFirst().removeDuplicates().sink { [weak self] text in
            DispatchQueue.main.async { self?.queryChanged(text) }
        }
        groupsWatch = model.$groups.sink { [weak self] groups in self?.resize(for: groups) }
    }

    func toggle() {
        if panel.isVisible { close() } else { open() }
    }

    /// For screenshots: presses ↓ (or ↑ for negative counts) that many times once the results have arrived,
    /// a key repeat apart. "9,-9" goes down nine rows and back up.
    func moveForTesting(_ counts: [Int]) {
        let steps = counts.flatMap { Array(repeating: $0 > 0 ? 1 : -1, count: abs($0)) }
        for (index, step) in steps.enumerated() {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2 + Double(index) * 0.035) { [model] in model.move(step) }
        }
    }

    func open(query: String = "") {
        AppDelegate.shared.closePopups(except: self)
        model.files = []
        model.query = query
        model.userMoved = false
        model.rebuild()
        model.openCount += 1
        AppCatalog.scan { [weak self] apps in
            guard let self else { return }
            // Running apps that live somewhere unusual count too.
            var known = Set(apps.map(\.path))
            var all = apps
            for running in NSWorkspace.shared.runningApplications where running.activationPolicy == .regular {
                guard let url = running.bundleURL, known.insert(url.path).inserted else { continue }
                all.append(AppEntry(name: running.localizedName ?? url.deletingPathExtension().lastPathComponent, path: url.path))
            }
            self.model.apps = all
            self.model.rebuild()
        }
        if !query.isEmpty { queryChanged(query) }

        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main
        if let frame = screen?.visibleFrame {
            top = frame.maxY - frame.height * 0.2
            panel.setFrame(NSRect(x: frame.midX - Self.width / 2, y: top - Self.barHeight, width: Self.width, height: Self.barHeight),
                           display: false)
            resize(for: model.groups)
        }
        panel.makeKeyAndOrderFront(nil)
        startMonitoring()
    }

    func close() {
        guard panel.isVisible else { return }
        stopMonitoring()
        fileWork?.cancel()
        fileGeneration += 1
        panel.orderOut(nil)
    }

    func windowDidResignKey(_ notification: Notification) {
        close()
    }

    private func queryChanged(_ text: String) {
        model.userMoved = false
        // Files found for the last few letters still count while the index is asked again.
        model.files = model.files.filter { !$0.byContent }
        model.rebuild()

        fileWork?.cancel()
        fileGeneration += 1
        let generation = fileGeneration
        let q = text.trimmingCharacters(in: .whitespaces)
        guard q.count >= 2, Settings.searchFiles else {
            model.files = []
            return
        }
        let work = DispatchWorkItem { [weak self] in
            FileSearch.run(q, contents: Settings.searchFileContents) { hits in
                guard let self, generation == self.fileGeneration else { return }
                self.model.files = hits
                self.model.rebuild()
            }
        }
        fileWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12, execute: work)
    }

    /// Grows or shrinks to fit the results, keeping the top edge where it is.
    private func resize(for groups: [SearchGroup]) {
        var height = Self.barHeight
        if !groups.isEmpty {
            let rows = CGFloat(groups.reduce(0) { $0 + $1.results.count })
            let list = min(CGFloat(groups.count) * Self.headerHeight + rows * Self.rowHeight + 10, Self.maxListHeight)
            height += 1 + list + 1 + Self.footerHeight
        }
        var frame = panel.frame
        guard abs(frame.height - height) > 0.5 else { return }
        if top == 0 { top = frame.maxY }
        frame.origin.y = top - height
        frame.size.height = height
        panel.setFrame(frame, display: true)
    }

    // MARK: Actions

    private func run(_ id: String? = nil) {
        if let id { model.selectedID = id }
        guard let result = model.selected else { return }
        SearchMemory.record(query: model.query, id: result.id)
        close()
        result.run()
    }

    private func reveal() {
        guard let path = model.selected?.path else { NSSound.beep(); return }
        SearchMemory.record(query: model.query, id: model.selected?.id ?? "")
        close()
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
    }

    private func copyPath() {
        guard let path = model.selected?.path else { NSSound.beep(); return }
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(path, forType: .string)
        close()
    }

    // MARK: Keys (monitors exist only while the box is open)

    private func startMonitoring() {
        stopMonitoring()
        if let keys = NSEvent.addLocalMonitorForEvents(matching: .keyDown, handler: { [weak self] event in
            guard let self, event.window === self.panel else { return event }
            return self.handleKey(event) ? nil : event
        }) { monitors.append(keys) }
        if let outside = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown], handler: { [weak self] _ in
            MainActor.assumeIsolated { self?.close() }
        }) { monitors.append(outside) }
    }

    private func stopMonitoring() {
        monitors.forEach(NSEvent.removeMonitor)
        monitors.removeAll()
    }

    private func handleKey(_ event: NSEvent) -> Bool {
        if let editor = panel.firstResponder as? NSTextView, editor.hasMarkedText() { return false }
        let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
        switch Int(event.keyCode) {
        case kVK_Escape:
            if model.query.isEmpty { close() } else { model.query = "" }
        case kVK_DownArrow where flags.isEmpty, kVK_ANSI_N where flags == .control:
            model.move(1)
        case kVK_UpArrow where flags.isEmpty, kVK_ANSI_P where flags == .control:
            model.move(-1)
        case kVK_Return, kVK_ANSI_KeypadEnter:
            if flags == .command { reveal() } else { run() }
        case kVK_ANSI_C where flags == [.command, .shift]:
            copyPath()
        default:
            return panel.performEditShortcut(event)
        }
        return true
    }
}

// MARK: Views

struct SearchView: View {
    @ObservedObject var model: SearchModel
    let onRun: (String) -> Void
    @FocusState private var searching: Bool

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 19, weight: .medium))
                    .foregroundStyle(.secondary)
                TextField("Search apps, files, settings…", text: $model.query)
                    .textFieldStyle(.plain)
                    .font(.system(size: 21))
                    .focused($searching)
            }
            .padding(.horizontal, 18)
            .frame(height: SearchPanelController.barHeight)

            if !model.groups.isEmpty {
                Divider()
                list
                Divider()
                footer
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .onAppear { focus() }
        .onChange(of: model.openCount) { focus() }
    }

    private func focus() {
        searching = false
        DispatchQueue.main.async { searching = true }
    }

    private var list: some View {
        let selected = model.selected?.id
        return ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(model.groups) { group in
                        Text(group.section.title)
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 12)
                            .frame(height: SearchPanelController.headerHeight, alignment: .bottomLeading)
                            .id("header|\(group.section.rawValue)")
                        ForEach(group.results, id: \.rowKey) { result in
                            SearchRow(result: result, selected: result.id == selected)
                                .contentShape(Rectangle())
                                .onTapGesture { onRun(result.id) }
                        }
                    }
                }
                .padding(.horizontal, 8)
                .padding(.bottom, 10)
            }
            .onChange(of: model.selectedID) { old, id in
                // Rows are known by section and id (see rowKey), so scroll by that, not the bare id. Going up onto
                // the first row of a section brings its title along, so "Top Hit" shows again at the top.
                guard id != nil, let selected = model.selected else { return }
                let all = model.flat
                let movingUp = (all.firstIndex { $0.id == id } ?? 0) < (all.firstIndex { $0.id == old } ?? 0)
                if movingUp, let group = model.groups.first(where: { $0.section == selected.section }), group.results.first?.id == selected.id {
                    proxy.scrollTo("header|\(group.section.rawValue)")
                } else {
                    proxy.scrollTo(selected.rowKey)
                }
            }
        }
    }

    private var footer: some View {
        HStack(spacing: 14) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            Text("Search").foregroundStyle(.secondary)
            Spacer()
            if let selected = model.selected {
                KeyHint(label: selected.actionLabel, keys: ["↩"])
                if selected.path != nil {
                    KeyHint(label: "Show in Finder", keys: ["⌘", "↩"])
                    KeyHint(label: "Copy Path", keys: ["⌘", "⇧", "C"])
                }
            }
        }
        .font(.system(size: 11.5))
        .lineLimit(1)
        .padding(.horizontal, 14)
        .frame(height: SearchPanelController.footerHeight)
    }
}

private struct SearchRow: View {
    let result: SearchResult
    let selected: Bool

    var body: some View {
        HStack(spacing: 11) {
            icon.frame(width: 28, height: 28)
            VStack(alignment: .leading, spacing: 1) {
                Text(result.title)
                    .font(.system(size: result.id == "calc" ? 16 : 13.5, weight: result.id == "calc" ? .semibold : .regular))
                    .lineLimit(1)
                if !result.subtitle.isEmpty {
                    Text(result.subtitle)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
            Spacer(minLength: 8)
            if selected {
                Text(result.actionLabel)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 10)
        .frame(height: SearchPanelController.rowHeight)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(Color.primary.opacity(selected ? 0.12 : 0))
        )
    }

    @ViewBuilder private var icon: some View {
        switch result.icon {
        case .file(let path):
            Image(nsImage: SearchIcons.icon(path)).resizable().scaledToFit()
        case .symbol(let name, let tint):
            IconTile(symbol: name, tint: tint, size: 24)
        }
    }
}

@MainActor
enum SearchIcons {
    private static let cache = NSCache<NSString, NSImage>()

    static func icon(_ path: String) -> NSImage {
        if let cached = cache.object(forKey: path as NSString) { return cached }
        let image = NSWorkspace.shared.icon(forFile: path)
        cache.setObject(image, forKey: path as NSString)
        return image
    }
}
