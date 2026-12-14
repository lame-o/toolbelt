import AppKit
import Carbon
import Darwin
import SwiftUI

// Local ports: which programs on this Mac are listening for connections (dev servers, mostly), with a way to
// open each one, jump to the terminal it runs in, and stop it.

/// One program listening on one TCP port.
struct PortEntry: Identifiable, Equatable {
    let pid: Int32
    let port: Int
    /// True when other devices on the network can connect, false when only this Mac can.
    var exposed: Bool
    /// What to call it: `vite`, `http.server`, `postgres`.
    var name: String
    var executable: String
    var command: String
    /// The folder it was started in, usually the project.
    var folder: String?
    var started: Date?
    /// The app it runs inside (a terminal, an editor, a chat app), if any.
    var hostName: String?
    var hostPID: Int32?
    var hostBundleID: String?
    /// The coding agent that started it, if one did.
    var agent: String?
    /// The terminal device it's attached to, like `/dev/ttys003`.
    var tty: String?
    /// Part of macOS itself.
    var isSystem: Bool

    var id: String { "\(pid):\(port)" }
    var url: URL { URL(string: "http://localhost:\(port)")! }
    var address: String { "localhost:\(port)" }
    var folderName: String? { folder.map { ($0 as NSString).lastPathComponent } }

    /// Where it runs, in words: "Claude Code in Ghostty", "Terminal".
    var hostLabel: String? {
        switch (agent, hostName) {
        case let (agent?, host?) where agent != host: return "\(agent) in \(host)"
        case let (agent?, _): return agent
        case let (nil, host?): return host
        default: return nil
        }
    }

    /// Ports from 49152 up are handed out at random to whatever asks; servers people start on purpose sit below.
    var isDevServer: Bool { !isSystem && port < 49152 }

    func matches(_ query: String) -> Bool {
        [String(port), address, name, command, folder ?? "", hostLabel ?? ""].contains { $0.localizedCaseInsensitiveContains(query) }
    }
}

/// Facts about a running process, read straight from the kernel.
enum ProcessFacts {
    static func path(_ pid: Int32) -> String {
        var buffer = [CChar](repeating: 0, count: 4096)
        return proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0 ? String(cString: buffer) : ""
    }

    static func info(_ pid: Int32) -> proc_bsdinfo? {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        return proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size ? info : nil
    }

    /// The process that started this one. Unlike `info`, this also answers for programs run as root, such as
    /// the `login` that sits between a terminal and its shell.
    static func parent(_ pid: Int32) -> Int32? {
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.size
        guard sysctl(&mib, 4, &info, &size, nil, 0) == 0, size > 0 else { return nil }
        return info.kp_eproc.e_ppid
    }

    static func workingFolder(_ pid: Int32) -> String? {
        var info = proc_vnodepathinfo()
        let size = Int32(MemoryLayout<proc_vnodepathinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &info, size) == size else { return nil }
        let path = withUnsafePointer(to: &info.pvi_cdir.vip_path) {
            $0.withMemoryRebound(to: CChar.self, capacity: Int(MAXPATHLEN)) { String(cString: $0) }
        }
        return path.isEmpty ? nil : path
    }

    /// The command line it was started with.
    static func arguments(_ pid: Int32) -> [String] {
        var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = 0
        guard sysctl(&mib, 3, nil, &size, nil, 0) == 0, size > 4 else { return [] }
        var buffer = [UInt8](repeating: 0, count: size)
        guard sysctl(&mib, 3, &buffer, &size, nil, 0) == 0, size > 4 else { return [] }
        // The count of arguments, the program's path, some padding, then the arguments, each ending in a zero.
        let count = buffer.withUnsafeBytes { $0.load(as: Int32.self) }
        var index = 4
        while index < size, buffer[index] != 0 { index += 1 }
        while index < size, buffer[index] == 0 { index += 1 }
        var arguments: [String] = []
        while arguments.count < Int(count), index < size {
            let start = index
            while index < size, buffer[index] != 0 { index += 1 }
            arguments.append(String(decoding: buffer[start..<index], as: UTF8.self))
            index += 1
        }
        return arguments
    }

    static func terminal(_ info: proc_bsdinfo) -> String? {
        let device = dev_t(bitPattern: info.e_tdev)
        guard device != -1, let name = devname(device, S_IFCHR) else { return nil }
        let tty = String(cString: name)
        return tty.hasPrefix("tty") ? "/dev/" + tty : nil
    }

    static func started(_ info: proc_bsdinfo) -> Date {
        Date(timeIntervalSince1970: TimeInterval(info.pbi_start_tvsec))
    }
}

enum PortScanner {
    /// Every TCP port something is listening on, lowest first. Takes a moment, so call it off the main thread.
    /// Only this user's programs: macOS doesn't show the rest without an administrator password.
    static func scan() -> [PortEntry] {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/lsof")
        process.arguments = ["-nP", "-iTCP", "-sTCP:LISTEN", "-F", "pn"]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return [] }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()

        // A "p" line names a process; the "n" lines after it are its addresses, like *:3000 or [::1]:3000.
        var exposedByListener: [String: Bool] = [:]
        var order: [(pid: Int32, port: Int)] = []
        var pid: Int32 = 0
        for line in String(decoding: data, as: UTF8.self).split(separator: "\n") {
            if line.hasPrefix("p") {
                pid = Int32(line.dropFirst()) ?? 0
            } else if line.hasPrefix("n"), pid > 0, let colon = line.lastIndex(of: ":"),
                      let port = Int(line[line.index(after: colon)...]) {
                let host = line[line.index(after: line.startIndex)..<colon]
                let local = host.hasPrefix("127.") || host == "[::1]" || host == "localhost"
                let key = "\(pid):\(port)"
                if exposedByListener[key] == nil { order.append((pid, port)) }
                exposedByListener[key] = (exposedByListener[key] ?? false) || !local
            }
        }

        let own = getpid()
        return order.compactMap { listener -> PortEntry? in
            guard listener.pid != own else { return nil }
            return entry(pid: listener.pid, port: listener.port, exposed: exposedByListener["\(listener.pid):\(listener.port)"] ?? false)
        }
        .sorted { ($0.port, $0.pid) < ($1.port, $1.pid) }
    }

    private static func entry(pid: Int32, port: Int, exposed: Bool) -> PortEntry {
        let path = ProcessFacts.path(pid)
        let arguments = ProcessFacts.arguments(pid)
        let info = ProcessFacts.info(pid)
        var entry = PortEntry(pid: pid, port: port, exposed: exposed,
                              name: name(executable: path, arguments: arguments), executable: path,
                              command: arguments.isEmpty ? path : arguments.joined(separator: " "),
                              folder: ProcessFacts.workingFolder(pid).flatMap { $0 == "/" ? nil : $0 },
                              started: info.map(ProcessFacts.started),
                              isSystem: ["/System/", "/usr/libexec/", "/usr/sbin/", "/Library/Apple/"].contains { path.hasPrefix($0) })

        // Walk up through whatever started it: a shell, perhaps a coding agent, then the app whose window it's in.
        var current = pid
        var seen: Set<Int32> = []
        while current > 1, seen.insert(current).inserted {
            if entry.tty == nil, let info = ProcessFacts.info(current) { entry.tty = ProcessFacts.terminal(info) }
            if current != pid, entry.agent == nil { entry.agent = agent(ProcessFacts.path(current)) }
            if let app = NSRunningApplication(processIdentifier: current), app.activationPolicy == .regular {
                entry.hostName = app.localizedName
                entry.hostPID = current
                entry.hostBundleID = app.bundleIdentifier
                break
            }
            guard let parent = ProcessFacts.parent(current) else { break }
            current = parent
        }
        return entry
    }

    private static func agent(_ path: String) -> String? {
        let name = (path as NSString).lastPathComponent.lowercased()
        if name == "claude" || path.contains("/claude/versions/") { return "Claude Code" }
        if name == "codex" || name.hasPrefix("codex-") { return "Codex" }
        return nil
    }

    /// `node …/node_modules/.bin/vite` is better called `vite` than `node`.
    private static func name(executable: String, arguments: [String]) -> String {
        let program = (executable as NSString).lastPathComponent
        if let agent = agent(executable) { return agent }
        let runners = ["node", "bun", "deno", "python", "ruby", "php", "java", "tsx", "ts-node", "uv", "uvx", "npx"]
        guard runners.contains(where: { program.lowercased().hasPrefix($0) }) else { return program.isEmpty ? "Unknown" : program }
        let rest = Array(arguments.dropFirst())
        if let flag = rest.firstIndex(of: "-m"), flag + 1 < rest.count { return rest[flag + 1] }
        if let script = rest.first(where: { !$0.hasPrefix("-") }) { return (script as NSString).lastPathComponent }
        return program
    }

    /// Asks the process to quit, then forces it if it's still there a moment later.
    static func stop(_ entry: PortEntry) {
        kill(entry.pid, SIGTERM)
        DispatchQueue.global().asyncAfter(deadline: .now() + 1.5) {
            // Process numbers get reused, so make sure it's still the same one.
            guard let info = ProcessFacts.info(entry.pid), ProcessFacts.started(info) == entry.started else { return }
            kill(entry.pid, SIGKILL)
        }
    }
}

/// Brings the window a server runs in to the front.
@MainActor
enum PortHost {
    static func show(_ entry: PortEntry) {
        guard let pid = entry.hostPID, let app = NSRunningApplication(processIdentifier: pid) else { return }
        // Terminal and iTerm can be asked for the exact tab; for anything else the app itself is as close as it gets.
        if let tty = entry.tty, let script = tabScript(bundleID: entry.hostBundleID, tty: tty) {
            var error: NSDictionary?
            NSAppleScript(source: script)?.executeAndReturnError(&error)
            if error == nil { return }
        }
        if let url = app.bundleURL {
            let configuration = NSWorkspace.OpenConfiguration()
            configuration.activates = true
            NSWorkspace.shared.openApplication(at: url, configuration: configuration) { _, _ in }
        } else {
            app.activate()
        }
    }

    private static func tabScript(bundleID: String?, tty: String) -> String? {
        switch bundleID {
        case "com.apple.Terminal":
            return """
            tell application "Terminal"
                repeat with w in windows
                    repeat with t in tabs of w
                        if tty of t is "\(tty)" then
                            set selected of t to true
                            set index of w to 1
                        end if
                    end repeat
                end repeat
                activate
            end tell
            """
        case "com.googlecode.iterm2":
            return """
            tell application "iTerm2"
                repeat with w in windows
                    repeat with t in tabs of w
                        repeat with s in sessions of t
                            if tty of s is "\(tty)" then
                                select w
                                select t
                                select s
                            end if
                        end repeat
                    end repeat
                end repeat
                activate
            end tell
            """
        default:
            return nil
        }
    }
}

@MainActor
final class PortsPanelModel: ObservableObject {
    @Published var entries: [PortEntry] = []
    @Published var query = ""
    /// False lists only dev servers; true lists every port something is listening on.
    @Published var showAll = false
    @Published var selectedID: String?
    /// Servers that were just told to stop and haven't gone yet.
    @Published var stopping: Set<String> = []
    /// False until the first look at the ports comes back.
    @Published var loaded = false
    /// Bumped each time the window opens, so the view can put the cursor back in the search field.
    @Published var openCount = 0

    var visible: [PortEntry] {
        let query = query.trimmingCharacters(in: .whitespaces)
        return entries.filter { (showAll || $0.isDevServer) && (query.isEmpty || $0.matches(query)) }
    }

    var selected: PortEntry? {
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

/// The local ports window: the same kind of window as the clipboard history. Return opens the selected server
/// in the browser.
@MainActor
final class PortsPanelController: NSObject, NSWindowDelegate {
    static let size = NSSize(width: 780, height: 460)

    private let model = PortsPanelModel()
    private let panel: PiePanel
    private var monitors: [Any] = []
    private var timer: Timer?
    private var scanning = false

    var contentView: NSView? { panel.contentView }
    var isVisible: Bool { panel.isVisible }
    var frame: NSRect { panel.frame }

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

        let view = PortsView(model: model,
                             onOpen: { [weak self] in self?.openInBrowser() },
                             onShow: { [weak self] in self?.showHost() },
                             onStop: { [weak self] in self?.stopSelected() },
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
        model.showAll = false
        model.selectedID = nil
        model.openCount += 1

        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main
        if let frame = screen?.visibleFrame {
            panel.setFrameOrigin(NSPoint(x: frame.midX - Self.size.width / 2,
                                         y: frame.midY - Self.size.height / 2 + frame.height * 0.06))
        }
        panel.makeKeyAndOrderFront(nil)
        startMonitoring()

        // Servers come and go, so keep looking for as long as the window is up.
        refresh()
        let timer = Timer(timeInterval: 2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func close() {
        guard panel.isVisible else { return }
        timer?.invalidate()
        timer = nil
        stopMonitoring()
        panel.orderOut(nil)
    }

    func windowDidResignKey(_ notification: Notification) {
        close()
    }

    /// Shows every port rather than just dev servers, for tests.
    func showAllForTesting() {
        model.showAll = true
    }

    /// Selects the server on `port` once the list has loaded and, if asked, kills it. For tests.
    func selectForTesting(port: Int, kill: Bool) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [self] in
            guard let entry = model.visible.first(where: { $0.port == port }) else { return }
            model.selectedID = entry.id
            if kill { stopSelected() }
        }
    }

    private func refresh() {
        guard !scanning else { return }
        scanning = true
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let entries = PortScanner.scan()
            DispatchQueue.main.async {
                guard let self else { return }
                self.scanning = false
                if self.model.entries != entries { self.model.entries = entries }
                let alive = Set(entries.map(\.id))
                if !self.model.stopping.isSubset(of: alive) { self.model.stopping.formIntersection(alive) }
                if !self.model.loaded { self.model.loaded = true }
            }
        }
    }

    // MARK: Actions

    private func openInBrowser() {
        guard let entry = model.selected else { return }
        close()
        NSWorkspace.shared.open(entry.url)
    }

    private func copyAddress() {
        guard let entry = model.selected else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(entry.url.absoluteString, forType: .string)
        close()
    }

    private func showHost() {
        guard let entry = model.selected, entry.hostPID != nil else { NSSound.beep(); return }
        close()
        PortHost.show(entry)
    }

    private func showFolder() {
        guard let folder = model.selected?.folder else { NSSound.beep(); return }
        close()
        NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: folder)
    }

    private func stopSelected() {
        guard let entry = model.selected, !model.stopping.contains(entry.id) else { return }
        // Move to the next row first, so pressing the key again stops the next server rather than nothing.
        let entries = model.visible
        if let index = entries.firstIndex(where: { $0.id == entry.id }) {
            model.selectedID = index + 1 < entries.count ? entries[index + 1].id : (index > 0 ? entries[index - 1].id : nil)
        }
        model.stopping.insert(entry.id)
        PortScanner.stop(entry)
        for delay in [0.3, 1.0, 1.9] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                if self?.panel.isVisible == true { self?.refresh() }
            }
        }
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
            if flags == .command { showHost() } else { openInBrowser() }
        case kVK_ANSI_C where flags == [.command, .shift]:
            copyAddress()
        case kVK_ANSI_R where flags == .command:
            showFolder()
        case kVK_ANSI_X where flags == .control:
            stopSelected()
        case kVK_Tab where flags.isEmpty || flags == .shift:
            model.showAll.toggle()
        default:
            return panel.performEditShortcut(event)
        }
        return true
    }
}

// MARK: Views

struct PortsView: View {
    @ObservedObject var model: PortsPanelModel
    let onOpen: () -> Void
    let onShow: () -> Void
    let onStop: () -> Void
    let onSelect: (String) -> Void
    @FocusState private var searching: Bool

    var body: some View {
        let entries = model.visible
        let selected = entries.first { $0.id == model.selectedID } ?? entries.first
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(.secondary)
                TextField("Search ports, servers and folders…", text: $model.query)
                    .textFieldStyle(.plain)
                    .font(.system(size: 17))
                    .focused($searching)
                Picker("Show", selection: $model.showAll) {
                    Text("Dev Servers").tag(false)
                    Text("All Ports").tag(true)
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .fixedSize()
                .help("Switch between dev servers and every port (Tab)")
            }
            .padding(.horizontal, 16)
            .frame(height: 52)
            Divider()
            if entries.isEmpty {
                emptyState
            } else {
                HStack(spacing: 0) {
                    list(entries, selected: selected)
                        .frame(width: 300)
                    Divider()
                    if let selected {
                        detail(selected)
                    }
                }
            }
            Divider()
            footer(selected)
        }
        .frame(width: PortsPanelController.size.width, height: PortsPanelController.size.height)
        .background(Color(nsColor: .windowBackgroundColor).opacity(0.5))
        .onAppear { focusSearch() }
        .onChange(of: model.openCount) { focusSearch() }
    }

    private func focusSearch() {
        DispatchQueue.main.async { searching = true }
    }

    @ViewBuilder private var emptyState: some View {
        let searching = !model.query.trimmingCharacters(in: .whitespaces).isEmpty
        VStack(spacing: 8) {
            if !model.loaded {
                ProgressView().controlSize(.small)
            } else {
                Image(systemName: searching ? "magnifyingglass" : "network.slash")
                    .font(.system(size: 30, weight: .light))
                    .foregroundStyle(.tertiary)
                Text(searching ? "No matches" : (model.showAll ? "Nothing is listening" : "No dev servers running"))
                    .font(.headline)
                if !model.showAll, model.entries.contains(where: { !$0.isDevServer }) {
                    Text("Press Tab to see every port in use.").font(.callout).foregroundStyle(.secondary)
                } else if searching {
                    Text("Try another search.").font(.callout).foregroundStyle(.secondary)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func list(_ entries: [PortEntry], selected: PortEntry?) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 1) {
                    ForEach(entries) { entry in
                        HStack(spacing: 9) {
                            Circle()
                                .fill(model.stopping.contains(entry.id) ? Color.orange : Color.green)
                                .frame(width: 7, height: 7)
                                .frame(width: 14)
                            Text(verbatim: ":\(entry.port)")
                                .font(.system(size: 13, weight: .semibold, design: .monospaced))
                            Text(entry.name)
                                .font(.system(size: 13))
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Spacer(minLength: 4)
                            if let folder = entry.folderName {
                                Text(folder)
                                    .font(.system(size: 11))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                    .layoutPriority(-1)
                            }
                        }
                        .padding(.horizontal, 8)
                        .frame(height: 34)
                        .opacity(model.stopping.contains(entry.id) ? 0.45 : 1)
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(Color.primary.opacity(entry.id == selected?.id ? 0.12 : 0))
                        )
                        .id(entry.id)
                        .contentShape(Rectangle())
                        .gesture(TapGesture(count: 2).onEnded { onSelect(entry.id); onOpen() })
                        .simultaneousGesture(TapGesture().onEnded { onSelect(entry.id) })
                    }
                }
                .padding(8)
            }
            .onChange(of: model.selectedID) { _, id in
                if let id { proxy.scrollTo(id) }
            }
        }
    }

    private func detail(_ entry: PortEntry) -> some View {
        let stopping = model.stopping.contains(entry.id)
        return VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(entry.address)
                        .font(.system(size: 22, weight: .semibold, design: .monospaced))
                        .lineLimit(1)
                    Text([entry.name, entry.folderName].compactMap { $0 }.joined(separator: " in "))
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                HStack(spacing: 8) {
                    Button(action: onOpen) { Label("Open", systemImage: "safari") }
                    if let host = entry.hostName {
                        Button(action: onShow) { Label("Show \(host)", systemImage: "macwindow") }
                    }
                    Spacer(minLength: 0)
                    Button(role: .destructive, action: onStop) {
                        Label(stopping ? "Stopping…" : "Kill", systemImage: "xmark.octagon")
                    }
                    .tint(.red)
                    .disabled(stopping)
                }
                .buttonStyle(.glass)
                .controlSize(.small)
                if entry.exposed {
                    Label("Other devices on your network can reach this port.", systemImage: "wifi")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.orange)
                }
                ScrollView {
                    Text(entry.command)
                        .font(.system(size: 11.5, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(9)
                }
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.primary.opacity(0.06)))
            }
            .padding(14)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            Divider()
            VStack(spacing: 0) {
                let facts = facts(entry)
                ForEach(Array(facts.enumerated()), id: \.offset) { index, fact in
                    if index > 0 { Divider().opacity(0.5) }
                    HStack {
                        Text(fact.0).foregroundStyle(.secondary).fixedSize()
                        Spacer(minLength: 16)
                        Text(fact.1).lineLimit(1).truncationMode(.middle)
                    }
                    .font(.system(size: 12))
                    .frame(height: 25)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 4)
        }
    }

    private func facts(_ entry: PortEntry) -> [(String, String)] {
        var rows: [(String, String)] = [("Process", "\((entry.executable as NSString).lastPathComponent) (PID \(entry.pid))")]
        if let host = entry.hostLabel { rows.append(("Running in", host)) }
        if let folder = entry.folder { rows.append(("Folder", (folder as NSString).abbreviatingWithTildeInPath)) }
        if let started = entry.started {
            rows.append(("Started", started.formatted(.relative(presentation: .numeric))))
        }
        return rows
    }

    private func footer(_ selected: PortEntry?) -> some View {
        HStack(spacing: 14) {
            Image(systemName: "network")
                .foregroundStyle(.secondary)
            Text("Local Ports")
                .foregroundStyle(.secondary)
            Spacer()
            if let selected {
                KeyHint(label: "Open", keys: ["↩"])
                if let host = selected.hostName { KeyHint(label: "Show \(host)", keys: ["⌘", "↩"]) }
                KeyHint(label: "Copy URL", keys: ["⌘", "⇧", "C"])
                if selected.folder != nil { KeyHint(label: "Folder", keys: ["⌘", "R"]) }
                KeyHint(label: "Kill", keys: ["⌃", "X"])
            }
        }
        .font(.system(size: 11.5))
        .lineLimit(1)
        .padding(.horizontal, 14)
        .frame(height: 36)
    }
}
