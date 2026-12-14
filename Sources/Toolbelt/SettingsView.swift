import ApplicationServices
import ServiceManagement
import SwiftUI
import UniformTypeIdentifiers

// Settings, laid out like Tahoe's System Settings: a floating glass sidebar, and panes of grouped rows
// that open with an icon, a title and a line about what the pane does. Glass stays on the floating layer
// (sidebar, pie preview, buttons); everything you read sits on plain grouped surfaces.

enum SettingsTab: String, Hashable, CaseIterable, Identifiable {
    case pie, search, shelf, screenshots, clipboard, snippets, files, ports, general

    var id: String { rawValue }

    var title: String {
        switch self {
        case .pie: return "Pie Launcher"
        case .search: return "Search"
        case .shelf: return "Shelf"
        case .screenshots: return "Screenshots"
        case .clipboard: return "Clipboard History"
        case .snippets: return "Snippets"
        case .files: return "Files"
        case .ports: return "Local Ports"
        case .general: return "General"
        }
    }

    var symbol: String {
        switch self {
        case .pie: return "circle.grid.cross.fill"
        case .search: return "magnifyingglass"
        case .shelf: return "tray.full.fill"
        case .screenshots: return "camera.viewfinder"
        case .clipboard: return "clipboard.fill"
        case .snippets: return "text.quote"
        case .files: return "folder.fill"
        case .ports: return "network"
        case .general: return "gearshape.fill"
        }
    }

    var tint: Color {
        switch self {
        case .pie: return .indigo
        case .search: return .purple
        case .shelf: return .blue
        case .screenshots: return .pink
        case .clipboard: return .orange
        case .snippets: return .green
        case .files: return .teal
        case .ports: return .cyan
        case .general: return .gray
        }
    }

    var blurb: String {
        switch self {
        case .pie: return "Hold the shortcut, flick toward an app or action, and let go."
        case .search: return "One box for apps, files, System Settings, Toolbelt actions, snippets and sums, like Spotlight."
        case .shelf: return "Park files while you move between apps, then drop or paste them where they need to go."
        case .screenshots: return "Get screenshots straight onto the clipboard, ready to paste into any chat."
        case .clipboard: return "Everything you copy, kept so you can search it and paste it again."
        case .snippets: return "Text you use again and again. Type a keyword anywhere and it turns into the snippet."
        case .files: return "Your downloads and saved files, sorted by type with a preview. Nothing is moved."
        case .ports: return "The dev servers and coding agent sessions running on this Mac: open one, jump to where it runs, or kill it."
        case .general: return "Startup, permissions and the app itself."
        }
    }
}

@MainActor
final class SettingsRouter: ObservableObject {
    @Published var tab: SettingsTab = .pie
    /// Set to open the snippet editor (from the snippet search's New and Edit).
    @Published var editingSnippet: Snippet?
}

struct SettingsView: View {
    @ObservedObject var router: SettingsRouter

    var body: some View {
        NavigationSplitView {
            List(SettingsTab.allCases, selection: Binding(get: { router.tab }, set: { if let tab = $0 { router.tab = tab } })) { tab in
                Label {
                    Text(tab.title)
                } icon: {
                    IconTile(symbol: tab.symbol, tint: tab.tint, size: 22)
                }
                .tag(tab)
            }
            .navigationSplitViewColumnWidth(200)
            .toolbar(removing: .sidebarToggle)
        } detail: {
            Group {
                switch router.tab {
                case .pie: PieSettings()
                case .search: SearchSettings()
                case .shelf: ShelfSettings()
                case .screenshots: ScreenshotSettings()
                case .clipboard: ClipboardSettings()
                case .snippets: SnippetSettings(router: router)
                case .files: FileSettings()
                case .ports: PortSettings()
                case .general: GeneralSettings()
                }
            }
            .id(router.tab)
            .toggleStyle(.switch)
            .controlSize(.small)
        }
        .frame(width: 780, height: 600)
    }
}

// MARK: Building blocks

/// A rounded-square tile with a white symbol on a soft gradient, like System Settings' pane icons.
struct IconTile: View {
    let symbol: String
    let tint: Color
    var size: CGFloat = 22

    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.27, style: .continuous)
            .fill(tint.gradient)
            .overlay(
                RoundedRectangle(cornerRadius: size * 0.27, style: .continuous)
                    .strokeBorder(.white.opacity(0.18), lineWidth: 0.5)
            )
            .overlay(
                Image(systemName: symbol)
                    .font(.system(size: size * 0.52, weight: .semibold))
                    .foregroundStyle(.white)
            )
            .frame(width: size, height: size)
            .shadow(color: .black.opacity(0.12), radius: 1, y: 0.5)
    }
}

/// The top of each pane: a large icon, the title, and one line about it.
private struct PaneHeader: View {
    let tab: SettingsTab

    var body: some View {
        VStack(spacing: 8) {
            IconTile(symbol: tab.symbol, tint: tab.tint, size: 52)
            Text(tab.title).font(.title2.weight(.semibold)).foregroundStyle(.primary)
            Text(tab.blurb)
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 380)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 6)
        .padding(.bottom, 18)
    }
}

/// A grouped pane that starts with its header.
private struct Pane<Content: View>: View {
    let tab: SettingsTab
    @ViewBuilder let content: Content

    var body: some View {
        Form {
            Section {
                EmptyView()
            } header: {
                PaneHeader(tab: tab).textCase(nil)
            }
            content
        }
        .formStyle(.grouped)
    }
}

/// A section title, the same weight everywhere (Form styles a bare string and a custom header differently).
private struct SectionTitle: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text).font(.system(size: 13, weight: .semibold)).foregroundStyle(.primary).textCase(nil)
    }
}

/// A caption under a group of rows.
private struct Footnote: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }
}

/// A shortcut drawn as key caps.
struct KeyCaps: View {
    let combo: KeyCombo

    var body: some View {
        HStack(spacing: 3) {
            ForEach(Array(Self.parts(combo).enumerated()), id: \.offset) { _, key in
                Text(key)
                    .font(.system(size: 11.5, weight: .medium, design: .rounded))
                    .frame(minWidth: 20, minHeight: 20)
                    .padding(.horizontal, key.count > 1 ? 5 : 0)
                    .background(
                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .fill(Color(nsColor: .controlBackgroundColor))
                            .shadow(color: .black.opacity(0.18), radius: 0, y: 1)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.5)
                    )
            }
        }
    }

    static func parts(_ combo: KeyCombo) -> [String] {
        var keys: [String] = []
        if combo.modifiers & 4096 != 0 { keys.append("⌃") }   // controlKey
        if combo.modifiers & 2048 != 0 { keys.append("⌥") }   // optionKey
        if combo.modifiers & 512 != 0 { keys.append("⇧") }    // shiftKey
        if combo.modifiers & 256 != 0 { keys.append("⌘") }    // cmdKey
        keys.append(KeyCombo.keyName(combo.keyCode))
        return keys
    }
}

// MARK: Pie

private struct PieSettings: View {
    @ObservedObject private var store = PieStore.shared
    @StateObject private var preview = PieModel()
    @State private var editing: PieSlice?

    var body: some View {
        Pane(tab: .pie) {
            Section {
                PiePreview(model: preview)
                    .listRowInsets(EdgeInsets())
                ShortcutRow(shortcut: .pie)
            } footer: {
                Footnote("Or tap the shortcut, then click a slice, press its number, or use the arrow keys and Return. Esc closes it.")
            }

            Section {
                ForEach(Array(store.slices.enumerated()), id: \.element.id) { index, slice in
                    SliceRow(slice: slice, number: index + 1,
                             edit: { editing = slice },
                             remove: { store.slices.removeAll { $0.id == slice.id } })
                        .onHover { inside in
                            if inside { preview.highlighted = index } else if preview.highlighted == index { preview.highlighted = nil }
                        }
                        .draggable(slice.id.uuidString)
                        .dropDestination(for: String.self) { ids, _ in
                            move(ids.first, to: index)
                        }
                }
            } header: {
                HStack {
                    SectionTitle("Slices")
                    Text("\(store.slices.count) of \(PieStore.maxSlices)").foregroundStyle(.tertiary)
                    Spacer()
                    AddSliceMenu(editing: $editing)
                        .disabled(store.slices.count >= PieStore.maxSlices)
                }
            } footer: {
                Footnote("Drag rows to reorder. Slice 1 sits at the top of the pie and the rest follow clockwise.")
            }
        }
        .onAppear { preview.slices = store.slices; preview.shown = true }
        .onChange(of: store.slices) { preview.slices = store.slices }
        .sheet(item: $editing) { slice in
            SliceEditor(original: slice) { edited in
                if let i = store.slices.firstIndex(where: { $0.id == edited.id }) {
                    store.slices[i] = edited
                } else {
                    store.add(edited)
                }
                editing = nil
            } cancel: { editing = nil }
        }
    }

    private func move(_ id: String?, to index: Int) -> Bool {
        guard let id, let from = store.slices.firstIndex(where: { $0.id.uuidString == id }), from != index else { return false }
        withAnimation(.snappy(duration: 0.2)) {
            store.slices.move(fromOffsets: [from], toOffset: index > from ? index + 1 : index)
        }
        return true
    }
}

/// The real pie, scaled down over a soft wash so its glass has something to bend.
private struct PiePreview: View {
    @ObservedObject var model: PieModel
    private let scale: CGFloat = 0.62

    var body: some View {
        ZStack {
            LinearGradient(colors: [Color.indigo.opacity(0.55), Color.blue.opacity(0.35), Color.teal.opacity(0.45)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            Circle().fill(Color.purple.opacity(0.35)).frame(width: 180).blur(radius: 50).offset(x: -150, y: 40)
            Circle().fill(Color.cyan.opacity(0.35)).frame(width: 160).blur(radius: 50).offset(x: 160, y: -50)
            PieView(model: model, onPick: { _ in })
                .scaleEffect(scale)
                .frame(width: PieController.diameter * scale, height: PieController.diameter * scale)
                .allowsHitTesting(false)
        }
        .frame(height: PieController.diameter * scale + 28)
        .clipped()
        .accessibilityLabel("Preview of the pie")
    }
}

private struct SliceRow: View {
    let slice: PieSlice
    let number: Int
    let edit: () -> Void
    let remove: () -> Void
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "line.3.horizontal")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.tertiary)
            sliceIcon
            VStack(alignment: .leading, spacing: 1) {
                Text(slice.name)
                Text(slice.subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer(minLength: 8)
            HStack(spacing: 2) {
                RowButton(symbol: "pencil", help: "Edit", action: edit)
                RowButton(symbol: "minus.circle", help: "Remove", action: remove)
            }
            .opacity(hovering ? 1 : 0)
            Text("\(number % 10)")
                .font(.system(size: 11, weight: .semibold, design: .rounded))
                .foregroundStyle(.secondary)
                .frame(width: 20, height: 20)
                .background(Circle().fill(Color.primary.opacity(0.06)))
        }
        .padding(.vertical, 2)
        .contentShape(Rectangle())
        .onHover { h in withAnimation(.easeOut(duration: 0.12)) { hovering = h } }
        .onTapGesture(count: 2, perform: edit)
        .contextMenu {
            Button("Edit…", action: edit)
            Button("Remove", role: .destructive, action: remove)
        }
    }

    @ViewBuilder private var sliceIcon: some View {
        if SliceIcon.isSymbol(slice) {
            IconTile(symbol: symbolName, tint: tint, size: 26)
        } else {
            Image(nsImage: SliceIcon.image(for: slice))
                .resizable()
                .interpolation(.high)
                .frame(width: 28, height: 28)
        }
    }

    private var symbolName: String {
        switch slice.kind {
        case .url: return "globe"
        case .command: return "terminal.fill"
        case .snippet: return "text.quote"
        case .action: return BuiltinAction(rawValue: slice.value)?.symbol ?? "bolt.fill"
        case .app, .file: return "app"
        }
    }

    private var tint: Color {
        switch slice.kind {
        case .url: return .blue
        case .command: return .gray
        case .snippet: return .orange
        default: return .indigo
        }
    }
}

private struct RowButton: View {
    let symbol: String
    let help: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .medium))
                .frame(width: 22, height: 22)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .foregroundStyle(.secondary)
        .help(help)
    }
}

private struct AddSliceMenu: View {
    @Binding var editing: PieSlice?

    var body: some View {
        Menu {
            Section("Open") {
                Button("App…", systemImage: "app") { pick(apps: true) }
                Button("File or Folder…", systemImage: "folder") { pick(apps: false) }
                Button("Website…", systemImage: "globe") { editing = PieSlice(kind: .url, name: "", value: "") }
            }
            Section("Run") {
                Button("Command…", systemImage: "terminal") { editing = PieSlice(kind: .command, name: "", value: "") }
                Button("Text Snippet…", systemImage: "text.quote") { editing = PieSlice(kind: .snippet, name: "", value: "") }
            }
            Section("Built In") {
                ForEach(BuiltinAction.allCases, id: \.self) { action in
                    Button(action.title, systemImage: action.symbol) {
                        PieStore.shared.add(PieSlice(kind: .action, name: action.title, value: action.rawValue))
                    }
                }
            }
        } label: {
            Label("Add Slice", systemImage: "plus")
        }
        .menuIndicator(.hidden)
        .buttonStyle(.glass)
        .controlSize(.small)
        .fixedSize()
        .textCase(nil)
    }

    private func pick(apps: Bool) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = !apps
        panel.allowsMultipleSelection = true
        panel.treatsFilePackagesAsDirectories = false
        if apps {
            panel.allowedContentTypes = [.application]
            panel.directoryURL = URL(fileURLWithPath: "/Applications")
        }
        panel.prompt = "Add"
        guard panel.runModal() == .OK else { return }
        for url in panel.urls {
            let name = FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
            PieStore.shared.add(PieSlice(kind: apps ? .app : .file, name: name, value: url.path))
        }
    }
}

private struct SliceEditor: View {
    let original: PieSlice
    let save: (PieSlice) -> Void
    let cancel: () -> Void
    @State private var name = ""
    @State private var value = ""

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                IconTile(symbol: headerSymbol, tint: .indigo, size: 36)
                VStack(alignment: .leading, spacing: 2) {
                    Text(isNew ? "New \(kindName)" : "Edit \(kindName)").font(.headline)
                    Text(kindHelp).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
            }
            .padding([.horizontal, .top], 20)
            .padding(.bottom, 4)

            Form {
                TextField("Name", text: $name, prompt: Text(placeholderName))
                switch original.kind {
                case .url:
                    TextField("Address", text: $value, prompt: Text("claude.ai/new"))
                case .command:
                    TextField("Command", text: $value, prompt: Text("open ~/Downloads"), axis: .vertical)
                        .lineLimit(3...6)
                        .font(.system(.body, design: .monospaced))
                case .snippet:
                    TextField("Text", text: $value, prompt: Text("Thanks! I'll take a look today."), axis: .vertical)
                        .lineLimit(3...8)
                case .app, .file, .action:
                    LabeledContent("Opens", value: original.subtitle)
                }
            }
            .formStyle(.grouped)
            .scrollDisabled(true)

            HStack {
                Spacer()
                Button("Cancel", role: .cancel, action: cancel).keyboardShortcut(.cancelAction)
                Button(isNew ? "Add" : "Save") {
                    var slice = original
                    slice.value = needsValue ? value.trimmingCharacters(in: .whitespacesAndNewlines) : original.value
                    let trimmed = name.trimmingCharacters(in: .whitespaces)
                    slice.name = trimmed.isEmpty ? placeholderName : trimmed
                    save(slice)
                }
                .keyboardShortcut(.defaultAction)
                .buttonStyle(.glassProminent)
                .disabled(needsValue && value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .padding([.horizontal, .bottom], 20)
        }
        .frame(width: 440)
        .fixedSize(horizontal: false, vertical: true)
        .onAppear {
            name = original.name
            value = original.value
        }
    }

    private var isNew: Bool { !PieStore.shared.slices.contains { $0.id == original.id } }
    private var needsValue: Bool { [.url, .command, .snippet].contains(original.kind) }

    private var kindName: String {
        switch original.kind {
        case .url: return "Website"
        case .command: return "Command"
        case .snippet: return "Snippet"
        case .app: return "App"
        case .file: return "File"
        case .action: return "Action"
        }
    }

    private var kindHelp: String {
        switch original.kind {
        case .url: return "Opens in your default browser."
        case .command: return "Runs in zsh, like Terminal. Chain steps with &&."
        case .snippet: return "Pasted into the app in front (needs Accessibility), or copied."
        default: return original.subtitle
        }
    }

    private var headerSymbol: String {
        switch original.kind {
        case .url: return "globe"
        case .command: return "terminal.fill"
        case .snippet: return "text.quote"
        case .action: return BuiltinAction(rawValue: original.value)?.symbol ?? "bolt.fill"
        default: return "app"
        }
    }

    private var placeholderName: String {
        switch original.kind {
        case .url:
            let host = URL(string: value.contains("://") ? value : "https://" + value)?.host() ?? ""
            return host.isEmpty ? "Website" : host.replacingOccurrences(of: "www.", with: "")
        case .command: return "Command"
        case .snippet: return value.isEmpty ? "Snippet" : String(value.prefix(20))
        default: return original.name
        }
    }
}

// MARK: Shelf

private struct ShelfSettings: View {
    @AppStorage("shakeEnabled") private var shakeEnabled = true
    @AppStorage("notchEnabled") private var notchEnabled = true
    @AppStorage("shakeSensitivity") private var sensitivity = 1
    @AppStorage("removeAfterDrag") private var removeAfterDrag = false
    @AppStorage("historyLimit") private var historyLimit = 50

    var body: some View {
        Pane(tab: .shelf) {
            Section(header: SectionTitle("Open a Shelf")) {
                Toggle(isOn: $shakeEnabled) {
                    Text("Shake while dragging")
                    Text("Wiggle a file left and right; a shelf opens under the pointer.")
                }
                if shakeEnabled {
                    Picker("Sensitivity", selection: $sensitivity) {
                        Text("Low").tag(0)
                        Text("Medium").tag(1)
                        Text("High").tag(2)
                    }
                    .pickerStyle(.segmented)
                }
                Toggle(isOn: $notchEnabled) {
                    Text("Drag toward the notch")
                    Text("A shelf drops down from the top of the screen.")
                }
                ShortcutRow(shortcut: .newShelf)
                ShortcutRow(shortcut: .clipboardShelf)
            }

            Section {
                ShortcutRow(shortcut: .grabFiles)
                ShortcutRow(shortcut: .pasteFiles)
            } header: {
                SectionTitle("Grab and Paste Files")
            } footer: {
                Footnote("Grab the files selected in Finder onto a shelf, then paste them into Slack, Claude or Mail as real attachments. Select items on the shelf to paste only those.")
            }

            Section(header: SectionTitle("Shelves")) {
                Toggle("Remove items after dragging them out", isOn: $removeAfterDrag)
                LabeledContent("Recent shelves to keep") {
                    Stepper("\(historyLimit)", value: $historyLimit, in: 10...200, step: 10)
                        .monospacedDigit()
                }
            }
        }
    }
}

// MARK: Screenshots

private struct ScreenshotSettings: View {
    @AppStorage("copyNewScreenshots") private var copyNew = true
    @AppStorage("shelfNewScreenshots") private var shelfNew = false

    var body: some View {
        Pane(tab: .screenshots) {
            Section {
                ShortcutRow(shortcut: .screenshotToClipboard)
                ShortcutRow(shortcut: .screenshotToShelf)
            } header: {
                SectionTitle("Capture")
            } footer: {
                Footnote("Drag to select an area, or press Space to pick a window. Then ⌘V pastes it straight into Claude or any chat.")
            }

            Section {
                Toggle(isOn: $copyNew) {
                    Text("Copy to the clipboard")
                    Text("Paste the screenshot right away; the file still saves as usual.")
                }
                Toggle(isOn: $shelfNew) {
                    Text("Put on a shelf")
                    Text("So it's ready to drag into an upload.")
                }
                LabeledContent("Saved to") {
                    HStack(spacing: 8) {
                        Text((Screenshots.folder.path as NSString).abbreviatingWithTildeInPath)
                            .foregroundStyle(.secondary)
                        Button("Show") { NSWorkspace.shared.open(Screenshots.folder) }
                            .buttonStyle(.glass)
                    }
                }
            } header: {
                SectionTitle("When You Press ⌘⇧3, ⌘⇧4 or ⌘⇧5")
            } footer: {
                VStack(alignment: .leading, spacing: 4) {
                    Footnote("Tip: turn off Show Floating Thumbnail in the Screenshot app's Options, and screenshots land instantly instead of after about 5 seconds.")
                    Button("Open Screenshot Options") {
                        NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Utilities/Screenshot.app"))
                    }
                    .buttonStyle(.link)
                    .font(.caption)
                }
            }
        }
        .onChange(of: copyNew) { ScreenshotWatcher.shared.refresh() }
        .onChange(of: shelfNew) { ScreenshotWatcher.shared.refresh() }
    }
}

// MARK: Clipboard history

private struct ClipboardSettings: View {
    @AppStorage("clipboardHistoryEnabled") private var enabled = true
    @AppStorage("clipboardRetentionDays") private var retentionDays = 30
    @ObservedObject private var store = ClipStore.shared
    @State private var confirmingClear = false

    var body: some View {
        Pane(tab: .clipboard) {
            Section {
                Toggle(isOn: $enabled) {
                    Text("Keep clipboard history")
                    Text("Text, links, colors, images and files you copy.")
                }
                ShortcutRow(shortcut: .clipboardHistory)
            } footer: {
                Footnote("In the history, Return pastes into the app in front, ⌘Return only copies, ⇧Return pastes without formatting, ⌘⇧P pins and ⌃X deletes. Tab switches between types.")
            }

            Section {
                Picker("Keep entries for", selection: $retentionDays) {
                    Text("1 day").tag(1)
                    Text("7 days").tag(7)
                    Text("30 days").tag(30)
                    Text("90 days").tag(90)
                    Text("1 year").tag(365)
                    Text("Until cleared").tag(0)
                }
                LabeledContent("Saved now") {
                    HStack(spacing: 8) {
                        Text(store.entries.count == 1 ? "1 entry" : "\(store.entries.count) entries")
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                        Button("Clear…") { confirmingClear = true }
                            .buttonStyle(.glass)
                            .disabled(store.entries.isEmpty)
                    }
                }
            } header: {
                SectionTitle("History")
            } footer: {
                Footnote("Kept on this Mac only, up to \(ClipStore.maxEntries.formatted()) entries. A shorter period takes effect the next time you copy something. Pinned entries stay until you delete them. Anything a password manager marks as private is never saved.")
            }
        }
        .onChange(of: enabled) { ClipboardWatcher.shared.refresh() }
        .confirmationDialog("Clear clipboard history?", isPresented: $confirmingClear) {
            Button("Clear Everything", role: .destructive) { ClipStore.shared.clear(keepPinned: false) }
            Button("Clear but Keep Pinned") { ClipStore.shared.clear(keepPinned: true) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Saved text, images and file references are deleted from Toolbelt. Your files aren't touched.")
        }
    }
}

// MARK: Snippets

private struct SnippetSettings: View {
    @ObservedObject var router: SettingsRouter
    @ObservedObject private var store = SnippetStore.shared
    @AppStorage("snippetExpansionEnabled") private var expansion = true
    @State private var accessibility = AXIsProcessTrusted()

    var body: some View {
        Pane(tab: .snippets) {
            Section {
                ShortcutRow(shortcut: .snippets)
                Toggle(isOn: $expansion) {
                    Text("Expand keywords as you type")
                    Text("Type a snippet's keyword in any app and it's replaced with the snippet.")
                }
                if expansion && !accessibility {
                    LabeledContent {
                        Button("Allow…") {
                            let prompt = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
                            _ = AXIsProcessTrustedWithOptions([prompt: true] as CFDictionary)
                        }
                        .buttonStyle(.glass)
                    } label: {
                        Text("Needs Accessibility")
                        Text("macOS only lets apps with this access see keywords typed in other apps.")
                    }
                }
            }

            Section {
                if store.snippets.isEmpty {
                    Text("No snippets yet").foregroundStyle(.secondary)
                }
                ForEach(store.snippets) { snippet in
                    SnippetRow(snippet: snippet,
                               edit: { router.editingSnippet = snippet },
                               remove: { store.delete(snippet.id) })
                }
            } header: {
                HStack {
                    SectionTitle("Snippets")
                    Spacer()
                    Button { router.editingSnippet = Snippet(name: "", text: "") } label: {
                        Label("New Snippet", systemImage: "plus")
                    }
                    .buttonStyle(.glass)
                }
            } footer: {
                Footnote("Placeholders: " + SnippetText.placeholders.map { "\($0.0) is \($0.1)" }.joined(separator: ", ") + ".")
            }
        }
        .onChange(of: expansion) { SnippetExpander.shared.refresh() }
        .onReceive(Timer.publish(every: 2, on: .main, in: .common).autoconnect()) { _ in accessibility = AXIsProcessTrusted() }
        .sheet(item: $router.editingSnippet) { snippet in
            SnippetEditor(original: snippet) { edited in
                store.upsert(edited)
                router.editingSnippet = nil
            } cancel: { router.editingSnippet = nil }
        }
    }
}

private struct SnippetRow: View {
    let snippet: Snippet
    let edit: () -> Void
    let remove: () -> Void
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 10) {
            IconTile(symbol: "text.quote", tint: .green, size: 26)
            VStack(alignment: .leading, spacing: 1) {
                Text(snippet.name)
                Text(snippet.text.replacingOccurrences(of: "\n", with: " "))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            HStack(spacing: 2) {
                RowButton(symbol: "pencil", help: "Edit", action: edit)
                RowButton(symbol: "minus.circle", help: "Delete", action: remove)
            }
            .opacity(hovering ? 1 : 0)
            if !snippet.keyword.isEmpty {
                Text(snippet.keyword)
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                    .padding(.horizontal, 6)
                    .frame(height: 20)
                    .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(Color.primary.opacity(0.08)))
            }
        }
        .padding(.vertical, 2)
        .contentShape(Rectangle())
        .onHover { h in withAnimation(.easeOut(duration: 0.12)) { hovering = h } }
        .onTapGesture(count: 2, perform: edit)
        .contextMenu {
            Button("Edit…", action: edit)
            Button("Delete", role: .destructive, action: remove)
        }
    }
}

private struct SnippetEditor: View {
    let original: Snippet
    let save: (Snippet) -> Void
    let cancel: () -> Void
    @State private var name = ""
    @State private var text = ""
    @State private var keyword = ""

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                IconTile(symbol: "text.quote", tint: .green, size: 36)
                VStack(alignment: .leading, spacing: 2) {
                    Text(isNew ? "New Snippet" : "Edit Snippet").font(.headline)
                    Text("Pasted from the snippet search, or when you type its keyword.").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
            }
            .padding([.horizontal, .top], 20)
            .padding(.bottom, 4)

            Form {
                TextField("Name", text: $name, prompt: Text("Email signature"))
                    .multilineTextAlignment(.leading)
                VStack(alignment: .leading, spacing: 6) {
                    Text("Snippet")
                    // A plain editor: left-aligned, keeps spaces and line breaks exactly as typed.
                    TextEditor(text: $text)
                        .font(.system(size: 13))
                        .scrollContentBackground(.hidden)
                        .padding(6)
                        .frame(height: 130)
                        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color(nsColor: .textBackgroundColor).opacity(0.6)))
                        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.5))
                }
                Section {
                    TextField("Keyword", text: $keyword, prompt: Text("Optional, like ;sig"))
                        .font(.system(.body, design: .monospaced))
                        .multilineTextAlignment(.leading)
                        .autocorrectionDisabled()
                } footer: {
                    if let other = SnippetStore.shared.conflict(for: trimmedKeyword, excluding: original.id) {
                        Text("Overlaps with “\(other.name)” (\(other.keyword)). One keyword can't start with another.").font(.caption).foregroundStyle(.red)
                    } else {
                        Footnote("Start it with a symbol, so it never fires in the middle of a normal word.")
                    }
                }
            }
            .formStyle(.grouped)
            .scrollDisabled(true)

            HStack {
                Spacer()
                Button("Cancel", role: .cancel, action: cancel).keyboardShortcut(.cancelAction)
                Button(isNew ? "Add" : "Save") {
                    var snippet = original
                    snippet.text = text
                    snippet.keyword = trimmedKeyword
                    let trimmed = name.trimmingCharacters(in: .whitespaces)
                    snippet.name = trimmed.isEmpty ? String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(30)) : trimmed
                    save(snippet)
                }
                .keyboardShortcut(.defaultAction)
                .buttonStyle(.glassProminent)
                .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                          || SnippetStore.shared.conflict(for: trimmedKeyword, excluding: original.id) != nil)
            }
            .padding([.horizontal, .bottom], 20)
        }
        .frame(width: 460)
        .fixedSize(horizontal: false, vertical: true)
        .onAppear {
            name = original.name
            text = original.text
            keyword = original.keyword
        }
    }

    private var isNew: Bool { !SnippetStore.shared.snippets.contains { $0.id == original.id } }
    /// A keyword is one run of characters, so spaces are dropped.
    private var trimmedKeyword: String { keyword.filter { !$0.isWhitespace } }
}

// MARK: Files

private struct PortSettings: View {
    var body: some View {
        Pane(tab: .ports) {
            Section {
                ShortcutRow(shortcut: .ports)
            } footer: {
                Footnote("In the list, Return opens the server in your browser, ⌘Return shows the terminal or app it runs in, ⌘⇧C copies its address, ⌘R shows its folder in Finder and ⌃X kills it. Tab switches between dev servers, every port and agent sessions.")
            }

            Section {
                LabeledContent("Dev servers", value: "Ports below 49152 that aren't part of macOS")
                LabeledContent("All ports", value: "Everything your programs are listening on")
                LabeledContent("Agent sessions", value: "Claude Code, Codex and Antigravity")
            } header: {
                SectionTitle("What's listed")
            } footer: {
                Footnote("Killing asks the program to quit, then forces it if it hasn't after a moment. When a kill does more than it looks like (it ends an agent session, belongs to an app or macOS, or closes other ports too), the window says so and asks for a second press. Showing the exact tab works in Terminal and iTerm, and macOS asks once before Toolbelt can control them; other apps are brought to the front. Programs run by other users or by macOS as an administrator aren't listed.")
                Footnote("Agent sessions lists each Claude Code, Codex and Antigravity session in a terminal, with its name, folder, branch and the servers it started, plus the Codex and Antigravity desktop apps. Return goes to the session, ⌘⇧C copies the command that resumes a Claude Code session, and ⌃X kills a terminal session or quits a desktop app.")
            }
        }
    }
}

private struct FileSettings: View {
    @State private var folders = Settings.fileFolders

    var body: some View {
        Pane(tab: .files) {
            Section {
                ShortcutRow(shortcut: .files)
            } footer: {
                Footnote("In the browser, Space opens the preview up (and lets an HTML slide deck run, with ← and → to move through it), Return pastes the file into the app in front, ⌘Return copies it, ⌘⇧C copies its path, ⌘O opens it and ⌘R shows it in Finder. Tab switches between types.")
            }

            Section {
                ForEach(folders, id: \.path) { folder in
                    HStack(spacing: 10) {
                        Image(nsImage: NSWorkspace.shared.icon(forFile: folder.path)).resizable().frame(width: 24, height: 24)
                        Text((folder.path as NSString).abbreviatingWithTildeInPath)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Spacer()
                        RowButton(symbol: "minus.circle", help: "Stop listing this folder") {
                            folders.removeAll { $0.path == folder.path }
                        }
                    }
                }
                if folders.isEmpty {
                    Text("No folders").foregroundStyle(.secondary)
                }
            } header: {
                HStack {
                    SectionTitle("Folders")
                    Spacer()
                    Button { addFolder() } label: { Label("Add Folder…", systemImage: "plus") }
                        .buttonStyle(.glass)
                }
            } footer: {
                Footnote("The browser lists what's directly inside these folders, newest first. It only reads them: files stay where they are, so their paths never change. macOS asks once before Toolbelt can read each folder.")
            }
        }
        .onChange(of: folders) { Settings.fileFolders = folders }
    }

    private func addFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.prompt = "Add"
        guard panel.runModal() == .OK else { return }
        for url in panel.urls where !folders.contains(where: { $0.path == url.path }) {
            folders.append(url)
        }
    }
}

// MARK: Search

private struct SearchSettings: View {
    @AppStorage("searchFiles") private var searchFiles = true
    @AppStorage("searchFileContents") private var searchFileContents = true

    var body: some View {
        Pane(tab: .search) {
            Section {
                ShortcutRow(shortcut: .search)
            } footer: {
                Footnote("Type to find something, then press Return to open it. ⌘Return shows a file in Finder and ⌘⇧C copies its path. Type a sum like 18% * 240 and Return copies the answer. To use ⌘Space instead, first turn off Spotlight's shortcut in System Settings › Keyboard › Keyboard Shortcuts › Spotlight.")
            }

            Section {
                Toggle("Search files", isOn: $searchFiles)
                Toggle("Search the text inside files", isOn: $searchFileContents)
                    .disabled(!searchFiles)
            } header: {
                SectionTitle("Files")
            } footer: {
                Footnote("Files come from the Spotlight index macOS already keeps, so nothing extra is stored. Everything in your home folder and iCloud Drive is searched, except Library, hidden folders and folders like node_modules.")
            }
        }
    }
}

// MARK: General

private struct GeneralSettings: View {
    @State private var launchAtLogin = LoginItem.isEnabled
    @State private var loginError: String?
    @State private var accessibility = AXIsProcessTrusted()
    @State private var screenRecording = CGPreflightScreenCaptureAccess()

    var body: some View {
        Pane(tab: .general) {
            Section {
                Toggle("Open Toolbelt at login", isOn: Binding(
                    get: { launchAtLogin },
                    set: { newValue in
                        loginError = LoginItem.set(newValue)
                        launchAtLogin = LoginItem.isEnabled
                    }))
                if let loginError {
                    Text(loginError).font(.caption).foregroundStyle(.red)
                }
            }

            Section {
                PermissionRow(title: "Accessibility", detail: "Pastes grabbed files and snippets for you.",
                              granted: accessibility, pane: "Privacy_Accessibility")
                PermissionRow(title: "Screen Recording", detail: "Lets the screenshot shortcuts capture your screen.",
                              granted: screenRecording, pane: "Privacy_ScreenCapture")
            } header: {
                SectionTitle("Permissions")
            } footer: {
                Footnote("Finder and Desktop access are asked for the first time you grab files or take a screenshot.")
            }

            Section(header: SectionTitle("About")) {
                HStack(spacing: 14) {
                    Image(nsImage: NSApp.applicationIconImage)
                        .resizable()
                        .frame(width: 48, height: 48)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Toolbelt").font(.headline)
                        Text("Version \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0")")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                LabeledContent("Shelf") {
                    Link("Based on Ledge by James Borland", destination: URL(string: "https://github.com/Jamesborlands/ledge")!)
                        .font(.callout)
                }
            }
        }
        .onAppear(perform: refresh)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in refresh() }
    }

    private func refresh() {
        launchAtLogin = LoginItem.isEnabled
        accessibility = AXIsProcessTrusted()
        screenRecording = CGPreflightScreenCaptureAccess()
    }
}

private struct PermissionRow: View {
    let title: String
    let detail: String
    let granted: Bool
    let pane: String

    var body: some View {
        LabeledContent {
            if granted {
                Label("Allowed", systemImage: "checkmark.circle.fill")
                    .labelStyle(.titleAndIcon)
                    .foregroundStyle(.green)
                    .font(.callout)
            } else {
                Button("Allow…") {
                    NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)")!)
                }
                .buttonStyle(.glass)
            }
        } label: {
            Text(title)
            Text(detail)
        }
    }
}

// MARK: Shortcut recorder

struct ShortcutRow: View {
    let shortcut: Settings.Shortcut
    @State private var combo: KeyCombo?
    @State private var recording = false
    @State private var monitor: Any?
    /// Why the last shortcut typed wasn't taken.
    @State private var failure: String?
    @State private var hovering = false

    var body: some View {
        LabeledContent(shortcut.title) {
            HStack(spacing: 6) {
                if let failure {
                    Text(failure).font(.caption).foregroundStyle(.red).lineLimit(1)
                }
                Button { set(nil) } label: { Image(systemName: "xmark.circle.fill") }
                    .buttonStyle(.borderless)
                    .foregroundStyle(.tertiary)
                    .help("Turn off this shortcut")
                    .opacity(combo != nil && !recording && hovering ? 1 : 0)
                    .disabled(combo == nil || recording)
                Button(action: { recording ? stop() : start() }) {
                    Group {
                        if recording {
                            Text("Type shortcut")
                                .font(.callout)
                                .foregroundStyle(Color.accentColor)
                                .padding(.horizontal, 10)
                                .frame(height: 24)
                                .background(Capsule().strokeBorder(Color.accentColor, lineWidth: 1.5))
                        } else if let combo {
                            KeyCaps(combo: combo)
                        } else {
                            Text("Record Shortcut")
                                .font(.callout)
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 10)
                                .frame(height: 24)
                                .background(Capsule().strokeBorder(Color.primary.opacity(0.15), lineWidth: 0.5))
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(recording ? "Press the new shortcut, or Esc to cancel" : "Click to change")
            }
        }
        .onHover { hovering = $0 }
        .onAppear { combo = Settings.combo(shortcut) }
        .onDisappear { stop() }
    }

    private func start() {
        failure = nil
        recording = true
        HotKeyCenter.shared.suspendAll(true)
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if event.keyCode == 53 { // Esc
                stop()
            } else if let new = KeyCombo(event: event) {
                set(new)
                stop()
            } else {
                NSSound.beep()
            }
            return nil
        }
    }

    private func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        if recording { HotKeyCenter.shared.suspendAll(false) }
        recording = false
    }

    private func set(_ new: KeyCombo?) {
        // Two Toolbelt shortcuts on the same keys would both fire.
        if let new, let other = Settings.Shortcut.allCases.first(where: { $0 != shortcut && Settings.combo($0) == new }) {
            failure = "Already used for \"\(other.title)\""
            return
        }
        let old = Settings.combo(shortcut)
        Settings.setCombo(new, for: shortcut)
        if AppDelegate.shared.registerShortcuts(only: shortcut) {
            combo = new
        } else {
            // macOS refused it (another app owns it); put the old one back.
            Settings.setCombo(old, for: shortcut)
            AppDelegate.shared.registerShortcuts(only: shortcut)
            failure = "In use by another app"
        }
    }
}

enum LoginItem {
    static var isEnabled: Bool { SMAppService.mainApp.status == .enabled }

    /// Returns an error message, or nil on success.
    static func set(_ enabled: Bool) -> String? {
        do {
            if enabled { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            return nil
        } catch {
            return "Couldn't change the login item: \(error.localizedDescription)"
        }
    }
}
