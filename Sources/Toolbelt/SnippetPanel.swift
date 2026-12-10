import AppKit
import Carbon
import SwiftUI

@MainActor
final class SnippetPanelModel: ObservableObject {
    @Published var query = ""
    @Published var selectedID: UUID?
    /// Bumped each time the window opens, so the view can put the cursor back in the search field.
    @Published var openCount = 0
    /// The app a paste will go to.
    @Published var targetApp: String?

    var visible: [Snippet] {
        let query = query.trimmingCharacters(in: .whitespaces)
        return SnippetStore.shared.snippets.filter { query.isEmpty || $0.matches(query) }
    }

    var selected: Snippet? {
        let snippets = visible
        return snippets.first { $0.id == selectedID } ?? snippets.first
    }

    func move(_ delta: Int) {
        let snippets = visible
        guard !snippets.isEmpty else { return }
        let current = snippets.firstIndex { $0.id == selectedID } ?? 0
        selectedID = snippets[min(max(current + delta, 0), snippets.count - 1)].id
    }
}

/// The snippet search: the same kind of window as the clipboard history. Return pastes the selected
/// snippet into the app in front, which stays active the whole time.
@MainActor
final class SnippetPanelController: NSObject, NSWindowDelegate {
    static let size = NSSize(width: 780, height: 460)

    private let model = SnippetPanelModel()
    private let panel: PiePanel
    private var monitors: [Any] = []

    var contentView: NSView? { panel.contentView }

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

        let view = SnippetSearchView(model: model, store: SnippetStore.shared,
                                     onPaste: { [weak self] in self?.paste() },
                                     onSelect: { [weak self] id in self?.model.selectedID = id },
                                     onNew: { [weak self] in self?.edit(Snippet(name: "", text: "")) })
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
        model.selectedID = SnippetStore.shared.snippets.first?.id
        model.targetApp = NSWorkspace.shared.frontmostApplication?.localizedName
        model.openCount += 1

        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main
        if let frame = screen?.visibleFrame {
            panel.setFrameOrigin(NSPoint(x: frame.midX - Self.size.width / 2,
                                         y: frame.midY - Self.size.height / 2 + frame.height * 0.06))
        }
        panel.makeKeyAndOrderFront(nil)
        startMonitoring()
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

    private func paste() {
        guard let snippet = model.selected else { return }
        close()
        // Give the app in front a beat to take the keyboard back.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.06) { SnippetPaster.paste(snippet) }
    }

    private func copyOnly() {
        guard let snippet = model.selected else { return }
        SnippetPaster.copy(snippet)
        close()
    }

    private func edit(_ snippet: Snippet) {
        close()
        AppDelegate.shared.editSnippet(snippet)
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
            if flags == .command { copyOnly() } else { paste() }
        case kVK_ANSI_N where flags == .command:
            edit(Snippet(name: "", text: ""))
        case kVK_ANSI_E where flags == .command:
            if let snippet = model.selected { edit(snippet) }
        case kVK_ANSI_X where flags == .control:
            if let snippet = model.selected {
                let snippets = model.visible
                let index = snippets.firstIndex { $0.id == snippet.id } ?? 0
                let next = index + 1 < snippets.count ? snippets[index + 1] : (index > 0 ? snippets[index - 1] : nil)
                SnippetStore.shared.delete(snippet.id)
                model.selectedID = next?.id
            }
        default:
            return panel.performEditShortcut(event)
        }
        return true
    }
}

// MARK: Views

struct SnippetSearchView: View {
    @ObservedObject var model: SnippetPanelModel
    @ObservedObject var store: SnippetStore
    let onPaste: () -> Void
    let onSelect: (UUID) -> Void
    let onNew: () -> Void
    @FocusState private var searching: Bool

    var body: some View {
        let snippets = model.visible
        let selected = snippets.first { $0.id == model.selectedID } ?? snippets.first
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(.secondary)
                TextField("Search snippets…", text: $model.query)
                    .textFieldStyle(.plain)
                    .font(.system(size: 17))
                    .focused($searching)
            }
            .padding(.horizontal, 16)
            .frame(height: 52)
            Divider()
            if snippets.isEmpty {
                emptyState
            } else {
                HStack(spacing: 0) {
                    list(snippets, selected: selected)
                        .frame(width: 300)
                    Divider()
                    if let selected {
                        detail(selected).id(selected.id)
                    }
                }
            }
            Divider()
            footer(hasSelection: selected != nil)
        }
        .frame(width: SnippetPanelController.size.width, height: SnippetPanelController.size.height)
        .background(Color(nsColor: .windowBackgroundColor).opacity(0.5))
        .onAppear { focusSearch() }
        .onChange(of: model.openCount) { focusSearch() }
    }

    private func focusSearch() {
        DispatchQueue.main.async { searching = true }
    }

    private var emptyState: some View {
        VStack(spacing: 8) {
            Image(systemName: store.snippets.isEmpty ? "text.quote" : "magnifyingglass")
                .font(.system(size: 30, weight: .light))
                .foregroundStyle(.tertiary)
            Text(store.snippets.isEmpty ? "No snippets yet" : "No matches")
                .font(.headline)
            if store.snippets.isEmpty {
                Button("New Snippet", action: onNew)
                    .buttonStyle(.glass)
            } else {
                Text("Try another search.").font(.callout).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func list(_ snippets: [Snippet], selected: Snippet?) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 1) {
                    ForEach(snippets) { snippet in
                        HStack(spacing: 9) {
                            Image(systemName: "text.quote")
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(.secondary)
                                .frame(width: 22, height: 22)
                            Text(snippet.name)
                                .font(.system(size: 13))
                                .lineLimit(1)
                            Spacer(minLength: 0)
                            if !snippet.keyword.isEmpty {
                                Text(snippet.keyword)
                                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                        }
                        .padding(.horizontal, 8)
                        .frame(height: 34)
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(Color.primary.opacity(snippet.id == selected?.id ? 0.12 : 0))
                        )
                        .id(snippet.id)
                        .contentShape(Rectangle())
                        .gesture(TapGesture(count: 2).onEnded { onSelect(snippet.id); onPaste() })
                        .simultaneousGesture(TapGesture().onEnded { onSelect(snippet.id) })
                    }
                }
                .padding(8)
            }
            .onChange(of: model.selectedID) { _, id in
                if let id { proxy.scrollTo(id) }
            }
        }
    }

    private func detail(_ snippet: Snippet) -> some View {
        VStack(spacing: 0) {
            ScrollView {
                Text(snippet.text)
                    .font(.system(size: 13))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(14)
            }
            Divider()
            VStack(spacing: 0) {
                factRow("Name", snippet.name)
                Divider().opacity(0.5)
                factRow("Keyword", snippet.keyword.isEmpty ? "None" : snippet.keyword)
                Divider().opacity(0.5)
                factRow("Characters", snippet.text.count.formatted())
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 4)
        }
    }

    private func factRow(_ label: String, _ value: String) -> some View {
        HStack {
            Text(label).foregroundStyle(.secondary)
            Spacer()
            Text(value).lineLimit(1).truncationMode(.middle)
        }
        .font(.system(size: 12))
        .frame(height: 25)
    }

    private func footer(hasSelection: Bool) -> some View {
        HStack(spacing: 14) {
            Image(systemName: "text.quote")
                .foregroundStyle(.secondary)
            Text("Snippets")
                .foregroundStyle(.secondary)
            Spacer()
            if hasSelection {
                KeyHint(label: model.targetApp.map { "Paste to \($0)" } ?? "Paste", keys: ["↩"])
                KeyHint(label: "Copy", keys: ["⌘", "↩"])
                KeyHint(label: "Edit", keys: ["⌘", "E"])
                KeyHint(label: "Delete", keys: ["⌃", "X"])
            }
            KeyHint(label: "New", keys: ["⌘", "N"])
        }
        .font(.system(size: 11.5))
        .lineLimit(1)
        .padding(.horizontal, 14)
        .frame(height: 36)
    }
}
