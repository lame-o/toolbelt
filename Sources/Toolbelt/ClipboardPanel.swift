import AppKit
import Carbon
import ImageIO
import SwiftUI

/// Which kinds of entry the history window lists.
enum ClipFilter: String, CaseIterable, Identifiable {
    case all, text, images, files, links, colors

    var id: String { rawValue }

    var title: String {
        switch self {
        case .all: return "All Types"
        case .text: return "Text"
        case .images: return "Images"
        case .files: return "Files"
        case .links: return "Links"
        case .colors: return "Colors"
        }
    }

    func allows(_ kind: ClipEntry.Kind) -> Bool {
        switch self {
        case .all: return true
        case .text: return kind == .text
        case .images: return kind == .image
        case .files: return kind == .files
        case .links: return kind == .link
        case .colors: return kind == .color
        }
    }
}

@MainActor
final class ClipPanelModel: ObservableObject {
    @Published var query = ""
    @Published var filter: ClipFilter = .all
    @Published var selectedID: UUID?
    /// Bumped each time the window opens, so the view can put the cursor back in the search field.
    @Published var openCount = 0
    /// The app a paste will go to.
    @Published var targetApp: String?

    var visible: [ClipEntry] {
        let query = query.trimmingCharacters(in: .whitespaces)
        return ClipStore.shared.ordered.filter { filter.allows($0.kind) && (query.isEmpty || $0.matches(query)) }
    }

    var selected: ClipEntry? {
        let entries = visible
        return entries.first { $0.id == selectedID } ?? entries.first
    }

    func move(_ delta: Int) {
        let entries = visible
        guard !entries.isEmpty else { return }
        let current = entries.firstIndex { $0.id == selectedID } ?? 0
        selectedID = entries[min(max(current + delta, 0), entries.count - 1)].id
    }
}

/// The clipboard history window: search on top, what was copied on the left, a preview on the right.
/// Return pastes the selected entry into the app in front, which stays active the whole time.
@MainActor
final class ClipboardPanelController: NSObject, NSWindowDelegate {
    static let size = NSSize(width: 780, height: 500)

    private let model = ClipPanelModel()
    private let panel: PiePanel
    private var monitors: [Any] = []

    var isVisible: Bool { panel.isVisible }
    var contentView: NSView? { panel.contentView }
    var firstResponderDescription: String { panel.firstResponder.map { String(describing: type(of: $0)) } ?? "none" }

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

        let view = ClipboardView(model: model, store: ClipStore.shared,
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
        guard Settings.clipboardHistoryEnabled else {
            AppDelegate.shared.showSettings(tab: .clipboard)
            return
        }
        AppDelegate.shared.closePopups(except: self)
        model.query = ""
        model.filter = .all
        model.selectedID = ClipStore.shared.ordered.first?.id
        model.targetApp = NSWorkspace.shared.frontmostApplication?.localizedName
        model.openCount += 1

        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main
        if let frame = screen?.visibleFrame {
            // A little above the middle, where launchers sit.
            panel.setFrameOrigin(NSPoint(x: frame.midX - Self.size.width / 2,
                                         y: frame.midY - Self.size.height / 2 + frame.height * 0.06))
        }
        panel.makeKeyAndOrderFront(nil)
        startMonitoring()
    }

    /// Fills in the search field, for tests.
    func search(_ query: String) {
        model.query = query
    }

    func close() {
        guard panel.isVisible else { return }
        stopMonitoring()
        panel.orderOut(nil)
    }

    func windowDidResignKey(_ notification: Notification) {
        close()
    }

    // MARK: Actions

    private func paste(plain: Bool = false) {
        guard let entry = model.selected, ClipStore.shared.copyToClipboard(entry, plain: plain) else { return }
        close()
        // Give the app in front a beat to take the keyboard back.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.06) { Keystroke.commandV() }
    }

    private func copyOnly() {
        guard let entry = model.selected, ClipStore.shared.copyToClipboard(entry) else { return }
        close()
    }

    private func deleteSelected() {
        let entries = model.visible
        guard let entry = model.selected, let index = entries.firstIndex(where: { $0.id == entry.id }) else { return }
        let next = index + 1 < entries.count ? entries[index + 1] : (index > 0 ? entries[index - 1] : nil)
        ClipStore.shared.delete(entry.id)
        model.selectedID = next?.id
    }

    // MARK: Keys (monitors exist only while the window is open)

    private func startMonitoring() {
        stopMonitoring()
        if let keys = NSEvent.addLocalMonitorForEvents(matching: .keyDown, handler: { [weak self] event in
            guard let self, event.window === self.panel else { return event }
            return self.handleKey(event) ? nil : event
        }) { monitors.append(keys) }
        // Clicking anywhere else closes it, like a menu.
        if let outside = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown], handler: { [weak self] _ in
            MainActor.assumeIsolated { self?.close() }
        }) { monitors.append(outside) }
    }

    private func stopMonitoring() {
        monitors.forEach(NSEvent.removeMonitor)
        monitors.removeAll()
    }

    private func handleKey(_ event: NSEvent) -> Bool {
        // While an input method is composing, every key belongs to it.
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
            if flags == .command { copyOnly() } else { paste(plain: flags == .shift) }
        case kVK_ANSI_P where flags == [.command, .shift]:
            if let entry = model.selected { ClipStore.shared.togglePin(entry.id); model.selectedID = entry.id }
        case kVK_ANSI_X where flags == .control:
            deleteSelected()
        case kVK_Tab where flags.isEmpty || flags == .shift:
            let all = ClipFilter.allCases
            let index = all.firstIndex(of: model.filter) ?? 0
            model.filter = all[(index + (flags == .shift ? all.count - 1 : 1)) % all.count]
        default:
            return panel.performEditShortcut(event)
        }
        return true
    }
}

// MARK: Views

struct ClipboardView: View {
    @ObservedObject var model: ClipPanelModel
    @ObservedObject var store: ClipStore
    let onPaste: () -> Void
    let onSelect: (UUID) -> Void
    @FocusState private var searching: Bool

    var body: some View {
        let entries = model.visible
        let selected = entries.first { $0.id == model.selectedID } ?? entries.first
        VStack(spacing: 0) {
            searchBar
            Divider()
            if entries.isEmpty {
                emptyState
            } else {
                HStack(spacing: 0) {
                    list(entries, selected: selected)
                        .frame(width: 300)
                    Divider()
                    if let selected {
                        ClipDetail(entry: selected, query: model.query.trimmingCharacters(in: .whitespaces))
                            .id(selected.id)
                    }
                }
            }
            Divider()
            footer(hasSelection: selected != nil)
        }
        .frame(width: ClipboardPanelController.size.width, height: ClipboardPanelController.size.height)
        // Enough of a backing that long text stays readable over whatever is behind the glass.
        .background(Color(nsColor: .windowBackgroundColor).opacity(0.5))
        .onAppear { focusSearch() }
        .onChange(of: model.openCount) { focusSearch() }
    }

    private func focusSearch() {
        DispatchQueue.main.async { searching = true }
    }

    private var searchBar: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(.secondary)
            TextField("Type to filter entries…", text: $model.query)
                .textFieldStyle(.plain)
                .font(.system(size: 17))
                .focused($searching)
            Picker("Type", selection: $model.filter) {
                ForEach(ClipFilter.allCases) { Text($0.title).tag($0) }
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
            Image(systemName: store.entries.isEmpty ? "clipboard" : "magnifyingglass")
                .font(.system(size: 30, weight: .light))
                .foregroundStyle(.tertiary)
            Text(store.entries.isEmpty ? "Nothing copied yet" : "No matches")
                .font(.headline)
            Text(store.entries.isEmpty ? "Copy something and it shows up here." : "Try another search or type.")
                .font(.callout)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func list(_ entries: [ClipEntry], selected: ClipEntry?) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 1) {
                    ForEach(ClipSection.group(entries)) { section in
                        Text(section.title)
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 10)
                            .padding(.top, 8)
                            .padding(.bottom, 3)
                        ForEach(section.entries) { entry in
                            ClipRow(entry: entry, selected: entry.id == selected?.id)
                                .id(entry.id)
                                .contentShape(Rectangle())
                                .gesture(TapGesture(count: 2).onEnded { onSelect(entry.id); onPaste() })
                                .simultaneousGesture(TapGesture().onEnded { onSelect(entry.id) })
                        }
                    }
                }
                .padding(.horizontal, 8)
                .padding(.bottom, 8)
            }
            .onChange(of: model.selectedID) { _, id in
                if let id { proxy.scrollTo(id) }
            }
            .onChange(of: model.openCount) {
                if let first = entries.first { proxy.scrollTo(first.id, anchor: .bottom) }
            }
        }
    }

    private func footer(hasSelection: Bool) -> some View {
        HStack(spacing: 14) {
            Image(systemName: "clipboard")
                .foregroundStyle(.secondary)
            Text("Clipboard History")
                .foregroundStyle(.secondary)
            Spacer()
            if hasSelection {
                KeyHint(label: model.targetApp.map { "Paste to \($0)" } ?? "Paste", keys: ["↩"])
                KeyHint(label: "Copy", keys: ["⌘", "↩"])
                KeyHint(label: "Plain Text", keys: ["⇧", "↩"])
                KeyHint(label: "Pin", keys: ["⌘", "⇧", "P"])
                KeyHint(label: "Delete", keys: ["⌃", "X"])
            }
        }
        .font(.system(size: 11.5))
        .lineLimit(1)
        .padding(.horizontal, 14)
        .frame(height: 36)
    }
}

struct KeyHint: View {
    let label: String
    let keys: [String]

    var body: some View {
        HStack(spacing: 4) {
            Text(label).foregroundStyle(.secondary)
            ForEach(Array(keys.enumerated()), id: \.offset) { _, key in
                Text(key)
                    .font(.system(size: 10.5, weight: .medium, design: .rounded))
                    .frame(minWidth: 17, minHeight: 17)
                    .background(RoundedRectangle(cornerRadius: 4, style: .continuous).fill(Color.primary.opacity(0.1)))
            }
        }
    }
}

/// Entries grouped the way the list shows them: pinned, then by day.
private struct ClipSection: Identifiable {
    let title: String
    var entries: [ClipEntry]
    var id: String { title }

    static func group(_ entries: [ClipEntry]) -> [ClipSection] {
        let calendar = Calendar.current
        let weekAgo = calendar.date(byAdding: .day, value: -7, to: calendar.startOfDay(for: Date())) ?? .distantPast
        var sections: [ClipSection] = []
        for entry in entries {
            let title: String
            if entry.pinned {
                title = "Pinned"
            } else if calendar.isDateInToday(entry.lastCopied) {
                title = "Today"
            } else if calendar.isDateInYesterday(entry.lastCopied) {
                title = "Yesterday"
            } else if entry.lastCopied >= weekAgo {
                title = "This Week"
            } else {
                title = "Earlier"
            }
            if sections.last?.title == title {
                sections[sections.count - 1].entries.append(entry)
            } else {
                sections.append(ClipSection(title: title, entries: [entry]))
            }
        }
        return sections
    }
}

private struct ClipRow: View {
    let entry: ClipEntry
    let selected: Bool

    var body: some View {
        HStack(spacing: 9) {
            ClipIcon(entry: entry)
                .frame(width: 22, height: 22)
            Text(entry.title)
                .font(.system(size: 13))
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: 0)
            if entry.pinned {
                Image(systemName: "pin.fill")
                    .font(.system(size: 9))
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 8)
        .frame(height: 34)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.primary.opacity(selected ? 0.12 : 0))
        )
    }
}

private struct ClipIcon: View {
    let entry: ClipEntry

    var body: some View {
        switch entry.kind {
        case .image:
            if let name = entry.imageFile, let image = ClipImages.thumbnail(name) {
                Image(nsImage: image)
                    .resizable()
                    .scaledToFill()
                    .frame(width: 22, height: 22)
                    .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
            } else {
                symbol
            }
        case .color:
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .fill(Color(nsColor: ClipColor.parse((entry.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)) ?? .clear))
                .overlay(RoundedRectangle(cornerRadius: 5, style: .continuous).strokeBorder(Color.primary.opacity(0.2), lineWidth: 0.5))
                .frame(width: 18, height: 18)
        case .files:
            if let path = entry.paths?.first {
                Image(nsImage: NSWorkspace.shared.icon(forFile: path)).resizable().scaledToFit()
            } else {
                symbol
            }
        case .text, .link:
            symbol
        }
    }

    private var symbol: some View {
        Image(systemName: entry.kind.symbol)
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(.secondary)
    }
}

/// The part of a copied text the preview draws, and where the search turns up in it.
private struct ClipExcerpt {
    let text: String
    let matches: [NSRange]

    /// The first `limit` characters, or, when the first match lies beyond them, a stretch that starts a little before it.
    init(_ full: String, query: String, limit: Int) {
        let source = full as NSString
        var start = 0
        if !query.isEmpty {
            let first = source.range(of: query, options: .caseInsensitive,
                                     range: NSRange(location: 0, length: source.length), locale: .current)
            if first.location != NSNotFound, NSMaxRange(first) > limit {
                start = max(0, first.location - limit / 10)
            }
        }
        let range = source.rangeOfComposedCharacterSequences(
            for: NSRange(location: start, length: min(limit, source.length - start)))
        let shown = (range.location > 0 ? "…" : "") + source.substring(with: range)
        text = shown

        var found: [NSRange] = []
        if !query.isEmpty {
            let shown = shown as NSString
            var rest = NSRange(location: 0, length: shown.length)
            while rest.length > 0 {
                let match = shown.range(of: query, options: .caseInsensitive, range: rest, locale: .current)
                guard match.location != NSNotFound, match.length > 0 else { break }
                found.append(match)
                rest = NSRange(location: NSMaxRange(match), length: shown.length - NSMaxRange(match))
            }
        }
        matches = found
    }
}

/// Copied text, with every search match marked and the first one scrolled into view, the way Find does it.
private struct ClipTextPreview: NSViewRepresentable {
    let text: String
    let query: String
    let limit: Int
    let color: NSColor

    final class Coordinator {
        var text: String?
        var query: String?
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> MatchScrollView { MatchScrollView() }

    func updateNSView(_ view: MatchScrollView, context: Context) {
        let shown = context.coordinator
        guard shown.text != text || shown.query != query else { return }
        shown.text = text
        shown.query = query

        let excerpt = ClipExcerpt(text, query: query, limit: limit)
        let string = NSMutableAttributedString(string: excerpt.text, attributes: [
            .font: NSFont.systemFont(ofSize: 13),
            .foregroundColor: color,
        ])
        for (index, match) in excerpt.matches.enumerated() {
            // The first match, the one scrolled to, is the stronger yellow.
            string.addAttributes([
                .backgroundColor: index == 0 ? NSColor.systemYellow : NSColor.systemYellow.withAlphaComponent(0.45),
                .foregroundColor: index == 0 ? NSColor.black : color,
            ], range: match)
        }
        view.show(string, scrollTo: excerpt.matches.first)
    }
}

/// A read-only text view that can bring a range into view once it knows its own size.
private final class MatchScrollView: NSScrollView {
    private let textView = NSTextView(usingTextLayoutManager: false)
    private var pending: NSRange?

    init() {
        super.init(frame: .zero)
        drawsBackground = false
        hasVerticalScroller = true
        autohidesScrollers = true
        textView.isEditable = false
        // Not selectable, so a click here never takes the keyboard from the search field.
        textView.isSelectable = false
        textView.drawsBackground = false
        textView.textContainerInset = NSSize(width: 14, height: 14)
        textView.textContainer?.lineFragmentPadding = 0
        textView.textContainer?.widthTracksTextView = true
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        documentView = textView
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func show(_ string: NSAttributedString, scrollTo range: NSRange?) {
        textView.textStorage?.setAttributedString(string)
        pending = range
        needsLayout = true
    }

    override func layout() {
        super.layout()
        if textView.frame.width != contentSize.width {
            textView.setFrameSize(NSSize(width: contentSize.width, height: textView.frame.height))
        }
        guard let range = pending, contentSize.width > 0,
              let manager = textView.layoutManager, let container = textView.textContainer else { return }
        pending = nil
        manager.ensureLayout(for: container)
        textView.sizeToFit()
        var rect = manager.boundingRect(forGlyphRange: manager.glyphRange(forCharacterRange: range, actualCharacterRange: nil),
                                        in: container)
        rect.origin.y += textView.textContainerOrigin.y
        // Leave it alone while the match is comfortably on screen, so typing doesn't make the text jump.
        let visible = contentView.bounds
        guard rect.minY < visible.minY + 14 || rect.maxY > visible.maxY - 14 else { return }
        let top = max(0, min(rect.midY - visible.height / 3, textView.frame.height - visible.height))
        contentView.scroll(to: NSPoint(x: 0, y: top))
        reflectScrolledClipView(contentView)
    }
}

/// The right side: what the entry holds, then facts about it.
private struct ClipDetail: View {
    let entry: ClipEntry
    /// What the search field holds, marked wherever it turns up in the text.
    let query: String
    /// Enough to see what it is; drawing megabytes of text would stall the window.
    private static let previewLimit = 20_000

    var body: some View {
        VStack(spacing: 0) {
            preview
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            Divider()
            VStack(spacing: 0) {
                ForEach(Array(facts.enumerated()), id: \.offset) { index, fact in
                    if index > 0 { Divider().opacity(0.5) }
                    HStack {
                        Text(fact.0).foregroundStyle(.secondary).fixedSize()
                        Spacer(minLength: 16)
                        if fact.0 == "Source", let icon = appIcon {
                            Image(nsImage: icon).resizable().frame(width: 14, height: 14)
                        }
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

    @ViewBuilder private var preview: some View {
        switch entry.kind {
        case .text, .link:
            ClipTextPreview(text: entry.text ?? "", query: query, limit: Self.previewLimit,
                            color: entry.kind == .link ? .controlAccentColor : .labelColor)
        case .color:
            let text = (entry.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            VStack(spacing: 12) {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(Color(nsColor: ClipColor.parse(text) ?? .clear))
                    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.primary.opacity(0.15), lineWidth: 0.5))
                    .frame(width: 150, height: 150)
                Text(text.uppercased()).font(.system(size: 15, weight: .medium, design: .monospaced))
            }
        case .image:
            if let name = entry.imageFile, let image = NSImage(contentsOf: ClipStore.shared.fileURL(name)) {
                Image(nsImage: image)
                    .resizable()
                    .scaledToFit()
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .padding(14)
            } else {
                Text("The image is no longer saved").foregroundStyle(.secondary)
            }
        case .files:
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(entry.paths ?? [], id: \.self) { path in
                        HStack(spacing: 9) {
                            Image(nsImage: NSWorkspace.shared.icon(forFile: path)).resizable().frame(width: 28, height: 28)
                            VStack(alignment: .leading, spacing: 1) {
                                Text((path as NSString).lastPathComponent).font(.system(size: 13)).lineLimit(1)
                                Text(((path as NSString).deletingLastPathComponent as NSString).abbreviatingWithTildeInPath)
                                    .font(.system(size: 11))
                                    .foregroundStyle(FileManager.default.fileExists(atPath: path) ? Color.secondary : Color.red)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(14)
            }
        }
    }

    private var appIcon: NSImage? {
        guard let id = entry.appBundleID, let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else { return nil }
        return NSWorkspace.shared.icon(forFile: url.path)
    }

    private var facts: [(String, String)] {
        var rows: [(String, String)] = []
        if let app = entry.appName { rows.append(("Source", app)) }
        rows.append(("Content type", entry.kind.label))
        switch entry.kind {
        case .text, .link, .color:
            let text = entry.text ?? ""
            rows.append(("Characters", text.count.formatted()))
            if entry.kind == .text {
                rows.append(("Words", text.split(whereSeparator: { $0.isWhitespace || $0.isNewline }).count.formatted()))
            }
        case .image:
            if let width = entry.width, let height = entry.height { rows.append(("Dimensions", "\(width) × \(height)")) }
            if let bytes = entry.byteCount { rows.append(("Size", ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file))) }
            if let found = entry.imageText, !found.isEmpty {
                rows.append(("Text in image", found.replacingOccurrences(of: "\n", with: " ")))
            }
        case .files:
            rows.append(("Files", (entry.paths?.count ?? 0).formatted()))
        }
        rows.append(("Times copied", entry.copyCount.formatted()))
        rows.append(("Last copied", Self.dates.string(from: entry.lastCopied)))
        if entry.copyCount > 1 { rows.append(("First copied", Self.dates.string(from: entry.firstCopied))) }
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

/// Small versions of saved images for the list, decoded once.
@MainActor
enum ClipImages {
    private static let cache = NSCache<NSString, NSImage>()

    static func thumbnail(_ name: String) -> NSImage? {
        if let cached = cache.object(forKey: name as NSString) { return cached }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 96,
        ]
        guard let source = CGImageSourceCreateWithURL(ClipStore.shared.fileURL(name) as CFURL, nil),
              let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        let image = NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height))
        cache.setObject(image, forKey: name as NSString)
        return image
    }
}

extension NSPanel {
    /// Sends ⌘V, ⌘C, ⌘X, ⌘A and ⌘Z to the text field being edited. A panel that opens without activating the
    /// app never gets these from the menu bar.
    func performEditShortcut(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
        guard flags == .command || flags == [.command, .shift], let key = event.charactersIgnoringModifiers?.lowercased() else { return false }
        let action: Selector
        switch (key, flags == .command) {
        case ("v", true): action = #selector(NSText.paste(_:))
        case ("c", true): action = #selector(NSText.copy(_:))
        case ("x", true): action = #selector(NSText.cut(_:))
        case ("a", true): action = #selector(NSText.selectAll(_:))
        case ("z", true): action = Selector(("undo:"))
        case ("z", false): action = Selector(("redo:"))
        default: return false
        }
        return NSApp.sendAction(action, to: firstResponder, from: self)
    }
}
