import AppKit
import Carbon
import Quartz
import SwiftUI
import WebKit

/// A file in one of the watched folders (Downloads, Desktop, ...). Nothing is moved or renamed:
/// the browser only reads the folders and sorts what it finds.
struct FileItem: Identifiable, Hashable {
    let url: URL
    let name: String
    /// Lowercased extension, "folder" for folders, or "other" when there is none.
    let kind: String
    let added: Date
    let modified: Date
    let size: Int
    let isFolder: Bool

    var id: String { url.path }
    var isHTML: Bool { kind == "html" || kind == "htm" }
    /// Pictures whose text is read so search can find them.
    var isImage: Bool { FileTextIndex.imageKinds.contains(kind) }
    /// Changes when the file's contents do, so text read from an older version isn't trusted.
    var stamp: String { "\(size)-\(Int(modified.timeIntervalSince1970))" }
}

@MainActor
enum FileScanner {
    /// Downloads still in progress and other leftovers that aren't worth listing.
    nonisolated private static let skipped: Set<String> = ["download", "crdownload", "part", "partial", "tmp", "localized"]
    private static let queue = DispatchQueue(label: "toolbelt.file-scan", qos: .userInitiated)

    /// Lists the top level of each folder, newest first, off the main thread.
    static func scan(_ folders: [URL], completion: @escaping ([FileItem]) -> Void) {
        queue.async {
            let keys: Set<URLResourceKey> = [.addedToDirectoryDateKey, .creationDateKey, .contentModificationDateKey,
                                             .fileSizeKey, .isDirectoryKey, .isPackageKey]
            var items: [FileItem] = []
            for folder in folders {
                let urls = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: Array(keys),
                                                                         options: [.skipsHiddenFiles])) ?? []
                for url in urls {
                    let ext = url.pathExtension.lowercased()
                    guard !skipped.contains(ext), let values = try? url.resourceValues(forKeys: keys) else { continue }
                    // An app or other package is one thing to the user, not a folder to look inside.
                    let isFolder = (values.isDirectory ?? false) && !(values.isPackage ?? false)
                    let added = values.addedToDirectoryDate ?? values.creationDate ?? values.contentModificationDate ?? .distantPast
                    items.append(FileItem(url: url, name: url.lastPathComponent,
                                          kind: isFolder ? "folder" : (ext.isEmpty ? "other" : ext),
                                          added: added, modified: values.contentModificationDate ?? added,
                                          size: values.fileSize ?? 0, isFolder: isFolder))
                }
            }
            items.sort { $0.added > $1.added }
            DispatchQueue.main.async { completion(items) }
        }
    }
}

@MainActor
final class FilesPanelModel: ObservableObject {
    @Published var items: [FileItem] = []
    @Published var query = ""
    /// The one extension shown, or nil for every type.
    @Published var kind: String?
    @Published var selectedID: String?
    /// The preview fills the window (Space), like Quick Look in Finder.
    @Published var expanded = false
    /// False while the window is closed, so previews let go of their files.
    @Published var active = false
    @Published var openCount = 0
    @Published var targetApp: String?

    /// Extensions present, the most common first.
    var kinds: [(kind: String, count: Int)] {
        Dictionary(grouping: items, by: \.kind).map { ($0.key, $0.value.count) }
            .sorted { $0.count != $1.count ? $0.count > $1.count : $0.kind < $1.kind }
    }

    var visible: [FileItem] {
        let query = query.trimmingCharacters(in: .whitespaces)
        return items.filter { item in
            guard kind == nil || item.kind == kind else { return false }
            if query.isEmpty || item.name.localizedCaseInsensitiveContains(query) { return true }
            // Words inside a picture count too.
            return FileTextIndex.shared.text(for: item)?.localizedCaseInsensitiveContains(query) ?? false
        }
    }

    var selected: FileItem? {
        let items = visible
        return items.first { $0.id == selectedID } ?? items.first
    }

    func move(_ delta: Int) {
        let items = visible
        guard !items.isEmpty else { return }
        let current = items.firstIndex { $0.id == selectedID } ?? 0
        selectedID = items[min(max(current + delta, 0), items.count - 1)].id
    }

    func cycleKind(_ delta: Int) {
        let all: [String?] = [nil] + kinds.map { Optional($0.kind) }
        let index = all.firstIndex(of: kind) ?? 0
        kind = all[(index + delta + all.count) % all.count]
    }
}

/// The file browser: recent downloads and saved files, sorted by type, with a live preview. The same kind of
/// window as the clipboard history; Return pastes the selected file into the app in front.
@MainActor
final class FilesPanelController: NSObject, NSWindowDelegate {
    static let size = NSSize(width: 900, height: 560)

    private let model = FilesPanelModel()
    private let panel: PiePanel
    private var monitors: [Any] = []

    var contentView: NSView? { panel.contentView }
    var isVisible: Bool { panel.isVisible }

    override init() {
        panel = PiePanel(contentRect: NSRect(origin: .zero, size: Self.size),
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
        // No fade: switching between pop-ups swaps them in one step, with nothing on screen in between.
        panel.animationBehavior = .none
        panel.delegate = self

        let view = FilesView(model: model,
                             onPaste: { [weak self] in self?.paste() },
                             onSelect: { [weak self] id in self?.model.selectedID = id })
        let host = NSHostingView(rootView: view)
        host.sizingOptions = []
        let glass = NSGlassEffectView()
        glass.cornerRadius = 18
        glass.contentView = host
        panel.contentView = glass
    }

    func toggle() {
        if panel.isVisible { close() } else { open() }
    }

    func open() {
        AppDelegate.shared.closePopups(except: self)
        model.query = ""
        model.kind = nil
        model.expanded = false
        model.active = true
        model.selectedID = model.items.first?.id
        let openedOn = model.selectedID
        model.targetApp = NSWorkspace.shared.frontmostApplication?.localizedName
        model.openCount += 1
        // Show what was there last time straight away, then catch up with the folders.
        FileScanner.scan(Settings.fileFolders) { [weak self] items in
            guard let self else { return }
            // Unless the selection was moved while the folders were read, land on the newest file.
            let untouched = self.model.selectedID == openedOn
            self.model.items = items
            FileTextIndex.shared.index(items)
            if untouched || !items.contains(where: { $0.id == self.model.selectedID }) {
                self.model.selectedID = items.first?.id
            }
        }

        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main
        if let frame = screen?.visibleFrame {
            panel.setFrameOrigin(NSPoint(x: frame.midX - Self.size.width / 2,
                                         y: frame.midY - Self.size.height / 2 + frame.height * 0.04))
        }
        panel.makeKeyAndOrderFront(nil)
        startMonitoring()
    }

    /// For screenshots: selects the file called `name`, and with `expand` opens its preview up and presses →.
    func setUpForTesting(select name: String?, expand: Bool) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [model] in
            if let name, let item = model.items.first(where: { $0.name == name }) { model.selectedID = item.id }
            guard expand else { return }
            model.expanded = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { FileWebPreview.press("ArrowRight", code: 39) }
        }
    }

    func close() {
        guard panel.isVisible else { return }
        stopMonitoring()
        panel.orderOut(nil)
        model.active = false
        model.expanded = false
    }

    func windowDidResignKey(_ notification: Notification) {
        close()
    }

    // MARK: Actions

    private func paste() {
        guard let item = model.selected else { return }
        FileClip.write([item.url])
        close()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.06) { Keystroke.commandV() }
    }

    private func copyFile() {
        guard let item = model.selected else { return }
        FileClip.write([item.url])
        close()
    }

    private func copyPath() {
        guard let item = model.selected else { return }
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(item.url.path, forType: .string)
        close()
    }

    // MARK: Keys (monitors exist only while the window is open)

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

    /// True when the user has clicked into a web preview, which then owns the keyboard until Esc.
    private var webHasFocus: Bool {
        var view = panel.firstResponder as? NSView
        while let current = view {
            if current is WKWebView { return true }
            view = current.superview
        }
        return false
    }

    private func handleKey(_ event: NSEvent) -> Bool {
        let key = Int(event.keyCode)
        if webHasFocus {
            guard key == kVK_Escape else { return false }
            model.openCount += 1 // hands the keyboard back to the search field
            return true
        }
        if let editor = panel.firstResponder as? NSTextView, editor.hasMarkedText() { return false }
        let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
        let webSlides = model.selected?.isHTML == true && model.expanded
        switch key {
        case kVK_Escape:
            if model.expanded { model.expanded = false } else if model.query.isEmpty { close() } else { model.query = "" }
        case kVK_Space where flags.isEmpty && model.query.isEmpty:
            if model.selected != nil { model.expanded.toggle() }
        case kVK_DownArrow where flags.isEmpty, kVK_ANSI_N where flags == .control:
            model.move(1)
        case kVK_UpArrow where flags.isEmpty, kVK_ANSI_P where flags == .control:
            model.move(-1)
        case kVK_RightArrow where flags.isEmpty && webSlides:
            FileWebPreview.press("ArrowRight", code: 39)
        case kVK_LeftArrow where flags.isEmpty && webSlides:
            FileWebPreview.press("ArrowLeft", code: 37)
        case kVK_Return, kVK_ANSI_KeypadEnter:
            if flags == .command { copyFile() } else { paste() }
        case kVK_ANSI_C where flags == [.command, .shift]:
            copyPath()
        case kVK_ANSI_O where flags == .command:
            if let item = model.selected { close(); NSWorkspace.shared.open(item.url) }
        case kVK_ANSI_R where flags == .command:
            if let item = model.selected { close(); NSWorkspace.shared.activateFileViewerSelecting([item.url]) }
        case kVK_Tab where flags.isEmpty || flags == .shift:
            model.cycleKind(flags == .shift ? -1 : 1)
        default:
            return panel.performEditShortcut(event)
        }
        return true
    }
}

// MARK: Views

struct FilesView: View {
    @ObservedObject var model: FilesPanelModel
    /// Redraws as text is read out of pictures, so a search fills in while it runs.
    @ObservedObject private var textIndex = FileTextIndex.shared
    let onPaste: () -> Void
    let onSelect: (String) -> Void
    @FocusState private var searching: Bool

    var body: some View {
        let items = model.visible
        let selected = items.first { $0.id == model.selectedID } ?? items.first
        VStack(spacing: 0) {
            searchBar
            Divider()
            if items.isEmpty {
                emptyState
            } else {
                HStack(spacing: 0) {
                    if !model.expanded {
                        list(items, selected: selected)
                            .frame(width: 320)
                        Divider()
                    }
                    if let selected, model.active {
                        FileDetail(item: selected, expanded: model.expanded)
                    }
                }
            }
            Divider()
            footer(selected)
        }
        .frame(width: FilesPanelController.size.width, height: FilesPanelController.size.height)
        .background(Color(nsColor: .windowBackgroundColor).opacity(0.5))
        .onAppear { focusSearch() }
        .onChange(of: model.openCount) { focusSearch() }
    }

    private func focusSearch() {
        // Off and on again, so it also takes the keyboard back from a preview.
        searching = false
        DispatchQueue.main.async { searching = true }
    }

    private var searchBar: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(.secondary)
            TextField("Search files…", text: $model.query)
                .textFieldStyle(.plain)
                .font(.system(size: 17))
                .focused($searching)
            Picker("Type", selection: $model.kind) {
                Text("All Types").tag(String?.none)
                Divider()
                ForEach(model.kinds, id: \.kind) { entry in
                    Text("\(FileKind.label(entry.kind))  (\(entry.count))").tag(Optional(entry.kind))
                }
            }
            .labelsHidden()
            .pickerStyle(.menu)
            .fixedSize()
            .help("Show one type (Tab)")
        }
        .padding(.horizontal, 16)
        .frame(height: 52)
    }

    private var emptyState: some View {
        VStack(spacing: 8) {
            Image(systemName: model.items.isEmpty ? "folder" : "magnifyingglass")
                .font(.system(size: 30, weight: .light))
                .foregroundStyle(.tertiary)
            Text(model.items.isEmpty ? "No files" : "No matches")
                .font(.headline)
            Text(model.items.isEmpty ? "Files in the folders chosen in Settings show up here." : "Try another search or type.")
                .font(.callout)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func list(_ items: [FileItem], selected: FileItem?) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 1) {
                    ForEach(FileSection.group(items)) { section in
                        Text(section.title)
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 10)
                            .padding(.top, 8)
                            .padding(.bottom, 3)
                        ForEach(section.items) { item in
                            FileRow(item: item, selected: item.id == selected?.id)
                                .id(item.id)
                                .contentShape(Rectangle())
                                .onDrag { NSItemProvider(object: item.url as NSURL) }
                                .gesture(TapGesture(count: 2).onEnded { onSelect(item.id); onPaste() })
                                .simultaneousGesture(TapGesture().onEnded { onSelect(item.id) })
                        }
                    }
                }
                .padding(.horizontal, 8)
                .padding(.bottom, 8)
            }
            .onChange(of: model.selectedID) { _, id in
                if let id { proxy.scrollTo(id) }
            }
        }
    }

    private func footer(_ selected: FileItem?) -> some View {
        HStack(spacing: 14) {
            Image(systemName: "folder")
                .foregroundStyle(.secondary)
            Text("Files")
                .foregroundStyle(.secondary)
            Spacer()
            if let selected {
                if model.expanded && selected.isHTML {
                    KeyHint(label: "Slides", keys: ["←", "→"])
                }
                KeyHint(label: model.expanded ? "Smaller" : "Preview", keys: ["Space"])
                KeyHint(label: model.targetApp.map { "Paste to \($0)" } ?? "Paste", keys: ["↩"])
                KeyHint(label: "Copy", keys: ["⌘", "↩"])
                KeyHint(label: "Copy Path", keys: ["⌘", "⇧", "C"])
                KeyHint(label: "Open", keys: ["⌘", "O"])
                KeyHint(label: "Reveal", keys: ["⌘", "R"])
            }
        }
        .font(.system(size: 11.5))
        .lineLimit(1)
        .padding(.horizontal, 14)
        .frame(height: 36)
    }
}

enum FileKind {
    static func label(_ kind: String) -> String {
        switch kind {
        case "folder": return "Folders"
        case "other": return "No Extension"
        default: return kind.uppercased()
        }
    }
}

/// Files grouped by when they arrived.
private struct FileSection: Identifiable {
    let title: String
    var items: [FileItem]
    var id: String { title }

    static func group(_ items: [FileItem]) -> [FileSection] {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())
        let weekAgo = calendar.date(byAdding: .day, value: -7, to: today) ?? .distantPast
        let monthAgo = calendar.date(byAdding: .day, value: -30, to: today) ?? .distantPast
        var sections: [FileSection] = []
        for item in items {
            let title: String
            if calendar.isDateInToday(item.added) {
                title = "Today"
            } else if calendar.isDateInYesterday(item.added) {
                title = "Yesterday"
            } else if item.added >= weekAgo {
                title = "This Week"
            } else if item.added >= monthAgo {
                title = "This Month"
            } else {
                title = "Earlier"
            }
            if sections.last?.title == title {
                sections[sections.count - 1].items.append(item)
            } else {
                sections.append(FileSection(title: title, items: [item]))
            }
        }
        return sections
    }
}

private struct FileRow: View {
    let item: FileItem
    let selected: Bool
    @State private var icon: NSImage?

    var body: some View {
        HStack(spacing: 9) {
            Image(nsImage: icon ?? Thumbnails.shared.image(for: item.url))
                .resizable()
                .scaledToFit()
                .frame(width: 24, height: 24)
            Text(item.name)
                .font(.system(size: 13))
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 0)
            if item.kind != "other" && !item.isFolder {
                Text(item.kind.uppercased())
                    .font(.system(size: 9.5, weight: .semibold, design: .rounded))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 5)
                    .frame(height: 16)
                    .background(RoundedRectangle(cornerRadius: 4, style: .continuous).fill(Color.primary.opacity(0.08)))
            }
        }
        .padding(.horizontal, 8)
        .frame(height: 36)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.primary.opacity(selected ? 0.12 : 0))
        )
        .onAppear {
            Thumbnails.shared.load(item.url) { icon = $0 }
        }
    }
}

/// The right side: a live preview, then facts about the file. Expanded, the preview takes everything.
private struct FileDetail: View {
    let item: FileItem
    let expanded: Bool

    var body: some View {
        VStack(spacing: 0) {
            Group {
                if item.isHTML {
                    // Scripts only run once the preview is opened up with Space; until then it's a still page.
                    FileWebPreview(url: item.url, live: expanded).id(item.id + (expanded ? "+live" : ""))
                } else {
                    QuickLookPreview(url: item.url)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .padding(expanded ? 8 : 12)
            if !expanded {
                Divider()
                VStack(spacing: 0) {
                    ForEach(Array(facts.enumerated()), id: \.offset) { index, fact in
                        if index > 0 { Divider().opacity(0.5) }
                        HStack {
                            Text(fact.0).foregroundStyle(.secondary).fixedSize()
                            Spacer(minLength: 16)
                            Text(fact.1).lineLimit(1).truncationMode(fact.0 == "Text in image" ? .tail : .middle)
                        }
                        .font(.system(size: 12))
                        .frame(height: 25)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 4)
            }
        }
    }

    private var facts: [(String, String)] {
        var rows: [(String, String)] = [("Name", item.name)]
        if let type = try? item.url.resourceValues(forKeys: [.localizedTypeDescriptionKey]).localizedTypeDescription {
            rows.append(("Kind", type))
        }
        if !item.isFolder {
            rows.append(("Size", ByteCountFormatter.string(fromByteCount: Int64(item.size), countStyle: .file)))
        }
        rows.append(("Added", Self.dates.string(from: item.added)))
        if let found = FileTextIndex.shared.text(for: item), !found.isEmpty {
            rows.append(("Text in image", found.replacingOccurrences(of: "\n", with: " ")))
        }
        rows.append(("Where", (item.url.deletingLastPathComponent().path as NSString).abbreviatingWithTildeInPath))
        return rows
    }

    private static let dates: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        formatter.doesRelativeDateFormatting = true
        return formatter
    }()
}

/// The same preview Finder shows when you press Space: PDFs, images, video, documents, text and the rest.
private struct QuickLookPreview: NSViewRepresentable {
    let url: URL

    func makeNSView(context: Context) -> QLPreviewView {
        let view = QLPreviewView(frame: .zero, style: .normal) ?? QLPreviewView()
        view.autostarts = false
        view.previewItem = url as NSURL
        return view
    }

    func updateNSView(_ view: QLPreviewView, context: Context) {
        if (view.previewItem as? NSURL) != (url as NSURL) { view.previewItem = url as NSURL }
    }

    static func dismantleNSView(_ view: QLPreviewView, coordinator: ()) {
        view.close()
    }
}

/// An HTML file drawn by WebKit. `live` turns scripts on, which slide decks need; without it the page is
/// drawn but nothing in it runs, since these are mostly files that came from the internet.
struct FileWebPreview: NSViewRepresentable {
    let url: URL
    let live: Bool
    /// The preview on screen, so arrow keys can be passed to it.
    @MainActor private static weak var current: WKWebView?

    /// Still previews load nothing from the network: only files on this Mac.
    private static let localOnlyRules = """
    [{"trigger": {"url-filter": ".*"}, "action": {"type": "block"}},
     {"trigger": {"url-filter": "^file:"}, "action": {"type": "ignore-previous-rules"}}]
    """

    final class Coordinator: NSObject, WKNavigationDelegate {
        var live = false

        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                     decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void) {
            // A still preview stays on the files it was given; no redirects off to a website.
            decisionHandler(live || action.request.url?.isFileURL == true ? .allow : .cancel)
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.defaultWebpagePreferences.allowsContentJavaScript = live
        let view = WKWebView(frame: .zero, configuration: configuration)
        context.coordinator.live = live
        view.navigationDelegate = context.coordinator
        Self.current = view
        // Pages may load what sits beside them (a deck's images and styles), as they would opened in a browser.
        let url = url
        let load = { [weak view] in _ = view?.loadFileURL(url, allowingReadAccessTo: url.deletingLastPathComponent()) }
        if live {
            load()
        } else {
            WKContentRuleListStore.default().compileContentRuleList(forIdentifier: "toolbelt-local-only",
                                                                     encodedContentRuleList: Self.localOnlyRules) { [weak view] rules, _ in
                // Without the rules nothing is loaded at all, rather than loading unguarded.
                guard let view, let rules else { return }
                view.configuration.userContentController.add(rules)
                load()
            }
        }
        return view
    }

    func updateNSView(_ view: WKWebView, context: Context) {
        Self.current = view
    }

    /// Sends a key press to the page, the way slide decks expect to hear the arrow keys.
    @MainActor
    static func press(_ key: String, code: Int) {
        let script = """
        (function () {
          for (const type of ['keydown', 'keyup']) {
            const event = new KeyboardEvent(type, { key: '\(key)', code: '\(key)', keyCode: \(code), which: \(code), bubbles: true, cancelable: true });
            (document.activeElement || document.body || document).dispatchEvent(event);
          }
        })();
        """
        current?.evaluateJavaScript(script, completionHandler: nil)
    }
}

/// Text read out of the pictures in the watched folders, kept between launches so each file is read once.
@MainActor
final class FileTextIndex: ObservableObject {
    static let shared = FileTextIndex()
    nonisolated static let imageKinds: Set<String> = ["png", "jpg", "jpeg", "heic", "heif", "tiff", "tif", "gif", "bmp", "webp"]
    private static let maxBytes = 40_000_000

    private struct Entry: Codable {
        var stamp: String
        var text: String
    }

    /// Bumped as files are read, so the browser redraws.
    @Published private(set) var version = 0
    private var entries: [String: Entry] = [:]
    private var pending: Set<String> = []
    private var saveScheduled = false
    private let fileURL: URL

    private init() {
        let folder = ShelfStore.shared.rootURL.appendingPathComponent("Files", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path)
        fileURL = folder.appendingPathComponent("image-text.json")
        if let data = try? Data(contentsOf: fileURL) {
            entries = (try? JSONDecoder().decode([String: Entry].self, from: data)) ?? [:]
        }
    }

    /// The text in a picture, or nil if it isn't one or hasn't been read yet.
    func text(for item: FileItem) -> String? {
        guard let entry = entries[item.id], entry.stamp == item.stamp else { return nil }
        return entry.text
    }

    /// Reads every picture that's new or has changed, newest first, and forgets files that are gone.
    func index(_ items: [FileItem]) {
        let paths = Set(items.map(\.id))
        let gone = entries.keys.filter { !paths.contains($0) }
        if !gone.isEmpty {
            gone.forEach { entries[$0] = nil }
            scheduleSave()
        }
        for item in items where item.isImage && item.size <= Self.maxBytes && text(for: item) == nil && !pending.contains(item.id) {
            pending.insert(item.id)
            ImageTextReader.read(item.url) { [weak self] text in
                guard let self else { return }
                self.pending.remove(item.id)
                self.entries[item.id] = Entry(stamp: item.stamp, text: text)
                self.version += 1
                self.scheduleSave()
            }
        }
    }

    /// A folder full of pictures finishes one after another; write them down in batches.
    private func scheduleSave() {
        guard !saveScheduled else { return }
        saveScheduled = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
            guard let self else { return }
            self.saveScheduled = false
            guard let data = try? JSONEncoder().encode(self.entries) else { return }
            try? data.write(to: self.fileURL, options: .atomic)
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: self.fileURL.path)
        }
    }
}
