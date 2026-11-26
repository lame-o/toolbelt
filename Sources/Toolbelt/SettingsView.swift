import ServiceManagement
import SwiftUI
import UniformTypeIdentifiers

enum SettingsTab: Hashable { case pie, shelf, screenshots, general }

@MainActor
final class SettingsRouter: ObservableObject {
    @Published var tab: SettingsTab = .pie
}

struct SettingsView: View {
    @ObservedObject var router: SettingsRouter

    var body: some View {
        TabView(selection: $router.tab) {
            PieSettings().tabItem { Label("Pie", systemImage: "circle.grid.cross") }.tag(SettingsTab.pie)
            ShelfSettings().tabItem { Label("Shelf", systemImage: "tray") }.tag(SettingsTab.shelf)
            ScreenshotSettings().tabItem { Label("Screenshots", systemImage: "camera.viewfinder") }.tag(SettingsTab.screenshots)
            GeneralSettings().tabItem { Label("General", systemImage: "gearshape") }.tag(SettingsTab.general)
        }
        .frame(width: 520, height: 560)
    }
}

// MARK: Pie

private struct PieSettings: View {
    @ObservedObject private var store = PieStore.shared
    @State private var editing: PieSlice?

    var body: some View {
        Form {
            Section {
                ShortcutRow(shortcut: .pie)
                Text("Hold the shortcut, move toward a slice and let go. Or tap it, then click a slice or press its number. Esc closes.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section {
                List {
                    ForEach(Array(store.slices.enumerated()), id: \.element.id) { index, slice in
                        SliceRow(slice: slice, number: index + 1)
                            .contentShape(Rectangle())
                            .onTapGesture(count: 2) { editing = slice }
                            .contextMenu {
                                Button("Edit…") { editing = slice }
                                Button("Remove", role: .destructive) { store.slices.removeAll { $0.id == slice.id } }
                            }
                    }
                    .onMove { store.slices.move(fromOffsets: $0, toOffset: $1) }
                    .onDelete { store.slices.remove(atOffsets: $0) }
                }
                .frame(minHeight: 250)
            } header: {
                HStack {
                    Text("Slices (\(store.slices.count) of \(PieStore.maxSlices))")
                    Spacer()
                    AddSliceMenu(editing: $editing)
                        .disabled(store.slices.count >= PieStore.maxSlices)
                }
            } footer: {
                Text("Drag to reorder. The first slice is at the top, then clockwise. Double-click to edit, right-click to remove.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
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
}

private struct SliceRow: View {
    let slice: PieSlice
    let number: Int

    var body: some View {
        HStack(spacing: 10) {
            Text("\(number)").font(.caption.monospacedDigit()).foregroundStyle(.tertiary).frame(width: 16)
            Image(nsImage: SliceIcon.image(for: slice))
                .resizable()
                .renderingMode(SliceIcon.isSymbol(slice) ? .template : .original)
                .aspectRatio(contentMode: .fit)
                .frame(width: 22, height: 22)
            VStack(alignment: .leading, spacing: 1) {
                Text(slice.name)
                Text(slice.subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            }
        }
    }
}

private struct AddSliceMenu: View {
    @Binding var editing: PieSlice?

    var body: some View {
        Menu {
            Button("App…") { pick(apps: true) }
            Button("File or Folder…") { pick(apps: false) }
            Button("Website…") { editing = PieSlice(kind: .url, name: "", value: "") }
            Button("Command…") { editing = PieSlice(kind: .command, name: "", value: "") }
            Button("Text Snippet…") { editing = PieSlice(kind: .snippet, name: "", value: "") }
            Divider()
            ForEach(BuiltinAction.allCases, id: \.self) { action in
                Button(action.title) {
                    PieStore.shared.add(PieSlice(kind: .action, name: action.title, value: action.rawValue))
                }
            }
        } label: {
            Label("Add", systemImage: "plus")
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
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
        Form {
            TextField("Name", text: $name, prompt: Text(placeholderName))
            switch original.kind {
            case .url:
                TextField("Address", text: $value, prompt: Text("claude.ai/new"))
            case .command:
                TextField("Command", text: $value, prompt: Text("open ~/Downloads"), axis: .vertical)
                    .lineLimit(3...6).font(.system(.body, design: .monospaced))
                Text("Runs in zsh like Terminal does. Example: `open -a Slack && open https://calendar.google.com`")
                    .font(.caption).foregroundStyle(.secondary)
            case .snippet:
                TextField("Text", text: $value, axis: .vertical).lineLimit(3...8)
                Text("Copies the text, and pastes it into the app in front if Toolbelt is allowed in Privacy & Security > Accessibility.")
                    .font(.caption).foregroundStyle(.secondary)
            case .app, .file, .action:
                LabeledContent("Opens", value: original.subtitle)
            }
        }
        .formStyle(.grouped)
        .frame(width: 420)
        .fixedSize(horizontal: false, vertical: true)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel", action: cancel) }
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") {
                    var slice = original
                    slice.value = needsValue ? value.trimmingCharacters(in: .whitespacesAndNewlines) : original.value
                    let trimmed = name.trimmingCharacters(in: .whitespaces)
                    slice.name = trimmed.isEmpty ? placeholderName : trimmed
                    save(slice)
                }
                .disabled(needsValue && value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .onAppear {
            name = original.name
            value = original.value
        }
    }

    private var needsValue: Bool { [.url, .command, .snippet].contains(original.kind) }

    private var placeholderName: String {
        switch original.kind {
        case .url:
            let host = URL(string: value.contains("://") ? value : "https://" + value)?.host() ?? ""
            return host.isEmpty ? "Website" : host.replacingOccurrences(of: "www.", with: "")
        case .command: return "Command"
        case .snippet: return String(value.prefix(20)).isEmpty ? "Snippet" : String(value.prefix(20))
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
        Form {
            Section("Opening a shelf") {
                Toggle("Drag a file toward the notch to open a shelf", isOn: $notchEnabled)
                Toggle("Shake the pointer while dragging to open a shelf under it", isOn: $shakeEnabled)
                Picker("Shake sensitivity", selection: $sensitivity) {
                    Text("Low").tag(0)
                    Text("Medium").tag(1)
                    Text("High").tag(2)
                }
                .disabled(!shakeEnabled)
                ShortcutRow(shortcut: .newShelf)
                ShortcutRow(shortcut: .clipboardShelf)
            }
            Section {
                ShortcutRow(shortcut: .grabFiles)
                ShortcutRow(shortcut: .pasteFiles)
                Text("Select files in Finder and grab them: they go on a shelf and the clipboard. Then paste in Slack, Claude, Mail or anywhere to attach the actual files. If you select items on the shelf, only those are pasted.")
                    .font(.caption).foregroundStyle(.secondary)
            } header: { Text("Grab and paste files") }
            Section("Shelves") {
                Toggle("Remove items from the shelf after dragging them out", isOn: $removeAfterDrag)
                Stepper("Keep up to \(historyLimit) recent shelves", value: $historyLimit, in: 10...200, step: 10)
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: Screenshots

private struct ScreenshotSettings: View {
    @AppStorage("copyNewScreenshots") private var copyNew = true
    @AppStorage("shelfNewScreenshots") private var shelfNew = false

    var body: some View {
        Form {
            Section {
                ShortcutRow(shortcut: .screenshotToClipboard)
                ShortcutRow(shortcut: .screenshotToShelf)
                Text("Select an area (press Space to pick a window instead). The picture is on the clipboard, so ⌘V pastes it straight into Claude or any chat. The shelf version also gives you something to drag.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Screenshots taken with ⌘⇧3, ⌘⇧4 or ⌘⇧5") {
                Toggle("Copy each new screenshot to the clipboard", isOn: $copyNew)
                Toggle("Put each new screenshot on a shelf", isOn: $shelfNew)
                LabeledContent("Saved to", value: (Screenshots.folder.path as NSString).abbreviatingWithTildeInPath)
                Text("The file still saves as usual. Tip: turn off \"Show Floating Thumbnail\" in the Screenshot app's Options so it lands right away instead of after about 5 seconds.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .onChange(of: copyNew) { ScreenshotWatcher.shared.refresh() }
        .onChange(of: shelfNew) { ScreenshotWatcher.shared.refresh() }
    }
}

// MARK: General

private struct GeneralSettings: View {
    @State private var launchAtLogin = LoginItem.isEnabled
    @State private var loginError: String?

    var body: some View {
        Form {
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
            Section("About") {
                Text("The shelf is based on Ledge by James Borland (MIT license).")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .onAppear { launchAtLogin = LoginItem.isEnabled }
    }
}

// MARK: Shortcut recorder

struct ShortcutRow: View {
    let shortcut: Settings.Shortcut
    @State private var combo: KeyCombo?
    @State private var recording = false
    @State private var monitor: Any?
    @State private var failed = false

    var body: some View {
        LabeledContent(shortcut.title) {
            HStack(spacing: 6) {
                if failed {
                    Text("Taken").font(.caption).foregroundStyle(.red)
                }
                Button(recording ? "Type shortcut…" : (combo?.display ?? "None")) {
                    recording ? stop() : start()
                }
                .frame(minWidth: 110)
                if combo != nil && !recording {
                    Button { set(nil) } label: { Image(systemName: "xmark.circle.fill") }
                        .buttonStyle(.borderless)
                        .foregroundStyle(.secondary)
                        .help("Turn off this shortcut")
                }
            }
        }
        .onAppear { combo = Settings.combo(shortcut) }
        .onDisappear { stop() }
    }

    private func start() {
        failed = false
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
        let old = Settings.combo(shortcut)
        Settings.setCombo(new, for: shortcut)
        if AppDelegate.shared.registerShortcuts(only: shortcut) {
            combo = new
        } else {
            // macOS refused it (another app owns it); put the old one back.
            Settings.setCombo(old, for: shortcut)
            AppDelegate.shared.registerShortcuts(only: shortcut)
            failed = true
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
