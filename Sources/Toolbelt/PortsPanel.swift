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
    var agentPID: Int32?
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

        let host = ProcessFacts.host(of: pid)
        entry.hostName = host.name
        entry.hostPID = host.pid
        entry.hostBundleID = host.bundleID
        entry.tty = host.tty
        entry.agent = host.agent
        entry.agentPID = host.agentPID
        return entry
    }

    /// `node …/node_modules/.bin/vite` is better called `vite` than `node`.
    private static func name(executable: String, arguments: [String]) -> String {
        let program = (executable as NSString).lastPathComponent
        if let agent = ProcessFacts.agent(executable) { return agent }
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


/// Brings the window a server or an agent session runs in to the front.
@MainActor
enum PortHost {
    static func show(pid: Int32, bundleID: String?, tty: String?) {
        guard let app = NSRunningApplication(processIdentifier: pid) else { return }
        // Terminal and iTerm can be asked for the exact tab; for anything else the app itself is as close as it gets.
        if let tty, let script = tabScript(bundleID: bundleID, tty: tty) {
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

/// What the window lists.
enum PortsMode: String, CaseIterable, Identifiable {
    case servers, all, agents

    var id: String { rawValue }

    var title: String {
        switch self {
        case .servers: return "Dev Servers"
        case .all: return "All Ports"
        case .agents: return "Agent Sessions"
        }
    }
}

/// A row of the window: a listening port or a coding agent session.
enum PortsRow: Identifiable, Equatable {
    case port(PortEntry)
    case agent(AgentSession)

    var id: String {
        switch self {
        case .port(let entry): return entry.id
        case .agent(let session): return session.id
        }
    }

    var folder: String? {
        switch self {
        case .port(let entry): return entry.folder
        case .agent(let session): return session.folder
        }
    }

    var hostName: String? {
        switch self {
        case .port(let entry): return entry.hostName
        case .agent(let session): return session.hostName
        }
    }

    /// The app to bring forward, with the terminal device when there is one.
    var host: (pid: Int32, bundleID: String?, tty: String?)? {
        switch self {
        case .port(let entry): return entry.hostPID.map { ($0, entry.hostBundleID, entry.tty) }
        case .agent(let session): return session.hostPID.map { ($0, session.hostBundleID, session.tty) }
        }
    }

    /// What ⌘⇧C copies: a server's address, or the command that resumes a session.
    var copyText: String? {
        switch self {
        case .port(let entry): return entry.url.absoluteString
        case .agent(let session): return session.resumeCommand
        }
    }
}

@MainActor
final class PortsPanelModel: ObservableObject {
    @Published var entries: [PortEntry] = []
    @Published var sessions: [AgentSession] = []
    @Published var query = ""
    @Published var mode: PortsMode = .servers
    @Published var selectedID: String?
    /// Rows that were just told to stop and haven't gone yet.
    @Published var stopping: Set<String> = []
    /// The row whose kill was pressed once and needs a second press, because killing it has a side effect.
    @Published var armedID: String?
    /// False until the first look at the ports comes back.
    @Published var loaded = false
    /// Bumped each time the window opens, so the view can put the cursor back in the search field.
    @Published var openCount = 0

    var visible: [PortsRow] {
        let query = query.trimmingCharacters(in: .whitespaces)
        switch mode {
        case .servers, .all:
            return entries.filter { (mode == .all || $0.isDevServer) && (query.isEmpty || $0.matches(query)) }.map(PortsRow.port)
        case .agents:
            return sessions.filter { query.isEmpty || $0.matches(query) }.map(PortsRow.agent)
        }
    }

    var selected: PortsRow? {
        let rows = visible
        return rows.first { $0.id == selectedID } ?? rows.first
    }

    func move(_ delta: Int) {
        let rows = visible
        guard !rows.isEmpty else { return }
        let current = rows.firstIndex { $0.id == selectedID } ?? 0
        selectedID = rows[min(max(current + delta, 0), rows.count - 1)].id
    }

    /// What killing a row does beyond the obvious, in a sentence or two. Nil when it only stops the thing shown.
    func warning(for row: PortsRow) -> String? {
        var parts: [String] = []
        switch row {
        case .port(let entry):
            let path = entry.executable
            if let agent = ProcessFacts.agent(path) {
                parts.append("This port belongs to a \(agent) session, and killing it ends that session.")
            } else if entry.isSystem {
                parts.append("This is part of macOS. Killing it can break a system feature until macOS starts it again.")
            } else if let app = Self.owningApp(path) {
                parts.append("This is part of \(app). Killing it can make \(app) misbehave or quit.")
            } else if Self.databases.contains(where: { (path as NSString).lastPathComponent.lowercased().hasPrefix($0) }) {
                parts.append("This is a database. Anything connected to it loses its connection.")
            }
            let others = entries.filter { $0.pid == entry.pid && $0.port != entry.port }.map { ":\($0.port)" }
            if !others.isEmpty {
                parts.append("The same process also serves \(others.formatted(.list(type: .and))), which will close too.")
            }
        case .agent(let session):
            if session.isApp {
                parts.append("This quits the whole \(session.hostName ?? session.agent) app, along with every thread running in it.")
            } else if session.isBusy {
                parts.append("It's working right now, and killing it cuts that work off part-way.")
            }
            if !session.ports.isEmpty {
                let ports = session.ports.map { ":\($0)" }.formatted(.list(type: .and))
                parts.append("The \(session.ports.count == 1 ? "server" : "servers") it started (\(ports)) may stop too.")
            }
        }
        return parts.isEmpty ? nil : parts.joined(separator: " ")
    }

    private static let databases = ["postgres", "redis-server", "mysqld", "mariadbd", "mongod", "memcached"]

    /// The app in an Applications folder that a program is a part of, if it is.
    private static func owningApp(_ path: String) -> String? {
        guard path.contains("/Applications/"),
              let bundle = path.components(separatedBy: "/").first(where: { $0.hasSuffix(".app") }) else { return nil }
        return String(bundle.dropLast(4))
    }
}

/// The local ports window: the same kind of window as the clipboard history. Return opens the selected server
/// in the browser, or goes to the selected agent session.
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
                             onOpen: { [weak self] in self?.openSelected() },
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

    func open(mode: PortsMode = .servers) {
        AppDelegate.shared.closePopups(except: self)
        model.query = ""
        model.mode = mode
        model.selectedID = nil
        model.armedID = nil
        model.openCount += 1

        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main
        if let frame = screen?.visibleFrame {
            panel.setFrameOrigin(NSPoint(x: frame.midX - Self.size.width / 2,
                                         y: frame.midY - Self.size.height / 2 + frame.height * 0.06))
        }
        panel.makeKeyAndOrderFront(nil)
        startMonitoring()

        // Servers and sessions come and go, so keep looking for as long as the window is up.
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

    /// Selects a row once the list has loaded (a server by port, or the first agent session whose title or agent
    /// holds `text`) and, if asked, kills it. For tests.
    func selectForTesting(port: Int? = nil, text: String? = nil, kill: Bool, arm: Bool = false) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [self] in
            let row = model.visible.first { row in
                switch row {
                case .port(let entry): return entry.port == port
                case .agent(let session): return text.map { session.matches($0) } ?? false
                }
            }
            guard let row else { return }
            model.selectedID = row.id
            if kill { stopSelected() }
            if arm, model.warning(for: row) != nil { model.armedID = row.id }
        }
    }

    private func refresh() {
        guard !scanning else { return }
        scanning = true
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let entries = PortScanner.scan()
            let sessions = AgentScanner.scan(ports: entries)
            DispatchQueue.main.async {
                guard let self else { return }
                self.scanning = false
                if self.model.entries != entries { self.model.entries = entries }
                if self.model.sessions != sessions { self.model.sessions = sessions }
                let alive = Set(entries.map(\.id)).union(sessions.map(\.id))
                if !self.model.stopping.isSubset(of: alive) { self.model.stopping.formIntersection(alive) }
                if !self.model.loaded { self.model.loaded = true }
            }
        }
    }

    // MARK: Actions

    /// Return: a server opens in the browser, an agent session comes to the front.
    private func openSelected() {
        guard case .port(let entry) = model.selected else { showHost(); return }
        close()
        NSWorkspace.shared.open(entry.url)
    }

    private func copySelected() {
        guard let text = model.selected?.copyText else { NSSound.beep(); return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        close()
    }

    private func showHost() {
        guard let host = model.selected?.host else { NSSound.beep(); return }
        close()
        PortHost.show(pid: host.pid, bundleID: host.bundleID, tty: host.tty)
    }

    private func showFolder() {
        guard let folder = model.selected?.folder else { NSSound.beep(); return }
        close()
        NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: folder)
    }

    private func stopSelected() {
        guard let row = model.selected, !model.stopping.contains(row.id) else { return }
        // A kill with a side effect takes two presses: the first points at the warning.
        if model.warning(for: row) != nil, model.armedID != row.id {
            model.selectedID = row.id
            model.armedID = row.id
            return
        }
        model.armedID = nil
        // Move to the next row first, so pressing the key again stops the next one rather than nothing.
        let rows = model.visible
        if let index = rows.firstIndex(where: { $0.id == row.id }) {
            model.selectedID = index + 1 < rows.count ? rows[index + 1].id : (index > 0 ? rows[index - 1].id : nil)
        }
        model.stopping.insert(row.id)
        switch row {
        case .port(let entry): PortScanner.stop(entry)
        case .agent(let session): AgentScanner.stop(session)
        }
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
            if flags == .command { showHost() } else { openSelected() }
        case kVK_ANSI_C where flags == [.command, .shift]:
            copySelected()
        case kVK_ANSI_R where flags == .command:
            showFolder()
        case kVK_ANSI_X where flags == .control:
            stopSelected()
        case kVK_Tab where flags.isEmpty || flags == .shift:
            let all = PortsMode.allCases
            let index = all.firstIndex(of: model.mode) ?? 0
            model.mode = all[(index + (flags == .shift ? all.count - 1 : 1)) % all.count]
            model.selectedID = nil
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
        let rows = model.visible
        let selected = rows.first { $0.id == model.selectedID } ?? rows.first
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(.secondary)
                TextField(model.mode == .agents ? "Search sessions, agents and folders…" : "Search ports, servers and folders…",
                          text: $model.query)
                    .textFieldStyle(.plain)
                    .font(.system(size: 17))
                    .focused($searching)
                Picker("Show", selection: $model.mode) {
                    ForEach(PortsMode.allCases) { Text($0.title).tag($0) }
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .fixedSize()
                .help("Switch between dev servers, every port and agent sessions (Tab)")
            }
            .padding(.horizontal, 16)
            .frame(height: 52)
            Divider()
            if rows.isEmpty {
                emptyState
            } else {
                HStack(spacing: 0) {
                    list(rows, selected: selected)
                        .frame(width: 300)
                    Divider()
                    switch selected {
                    case .port(let entry): portDetail(entry)
                    case .agent(let session): agentDetail(session)
                    case nil: EmptyView()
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
        // Looking at anything else takes back a first press of kill.
        .onChange(of: selected?.id) { _, id in
            if model.armedID != id { model.armedID = nil }
        }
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
                Image(systemName: searching ? "magnifyingglass" : (model.mode == .agents ? "terminal" : "network.slash"))
                    .font(.system(size: 30, weight: .light))
                    .foregroundStyle(.tertiary)
                Text(searching ? "No matches" : emptyTitle)
                    .font(.headline)
                if searching {
                    Text("Try another search.").font(.callout).foregroundStyle(.secondary)
                } else if model.mode == .servers {
                    Text("Press Tab for every port in use, and again for agent sessions.").font(.callout).foregroundStyle(.secondary)
                } else if model.mode == .agents {
                    Text("Claude Code, Codex and Antigravity sessions show up here while they run.")
                        .font(.callout).foregroundStyle(.secondary)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var emptyTitle: String {
        switch model.mode {
        case .servers: return "No dev servers running"
        case .all: return "Nothing is listening"
        case .agents: return "No agent sessions running"
        }
    }

    private func list(_ rows: [PortsRow], selected: PortsRow?) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 1) {
                    ForEach(rows) { row in
                        let stopping = model.stopping.contains(row.id)
                        HStack(spacing: 9) {
                            switch row {
                            case .port(let entry):
                                dot(stopping ? .orange : .green)
                                // The port never wraps or shortens; the name keeps its room next; the folder gives way first.
                                Text(verbatim: ":\(entry.port)")
                                    .font(.system(size: 13, weight: .semibold, design: .monospaced))
                                    .lineLimit(1)
                                    .fixedSize()
                                Text(entry.name)
                                    .font(.system(size: 13))
                                    .lineLimit(1)
                                    .truncationMode(.tail)
                                    .layoutPriority(1)
                                Spacer(minLength: 4)
                                trailing(entry.folderName, shrinks: true)
                            case .agent(let session):
                                dot(stopping ? .orange : (session.isBusy ? .green : Color.secondary.opacity(0.6)))
                                Text(session.title)
                                    .font(.system(size: 13))
                                    .lineLimit(1)
                                    .truncationMode(.tail)
                                Spacer(minLength: 4)
                                trailing(session.agent, shrinks: false)
                            }
                        }
                        .padding(.horizontal, 8)
                        .frame(height: 34)
                        .opacity(stopping ? 0.45 : 1)
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(Color.primary.opacity(row.id == selected?.id ? 0.12 : 0))
                        )
                        .id(row.id)
                        .contentShape(Rectangle())
                        .gesture(TapGesture(count: 2).onEnded { onSelect(row.id); onOpen() })
                        .simultaneousGesture(TapGesture().onEnded { onSelect(row.id) })
                    }
                }
                .padding(8)
            }
            .onChange(of: model.selectedID) { _, id in
                if let id { proxy.scrollTo(id) }
            }
        }
    }

    private func dot(_ color: Color) -> some View {
        Circle().fill(color).frame(width: 7, height: 7).frame(width: 14)
    }

    /// The quiet label at the end of a row. One that `shrinks` is cut short before anything else in the row is.
    @ViewBuilder private func trailing(_ text: String?, shrinks: Bool) -> some View {
        if let text {
            Text(text)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.tail)
                .fixedSize(horizontal: !shrinks, vertical: false)
                .layoutPriority(shrinks ? -1 : 0)
        }
    }

    private func portDetail(_ entry: PortEntry) -> some View {
        let stopping = model.stopping.contains(entry.id)
        var facts: [(String, String)] = [("Process", "\((entry.executable as NSString).lastPathComponent) (PID \(entry.pid))")]
        if let host = entry.hostLabel { facts.append(("Running in", host)) }
        if let folder = entry.folder { facts.append(("Folder", (folder as NSString).abbreviatingWithTildeInPath)) }
        if let started = entry.started { facts.append(("Started", started.formatted(.relative(presentation: .numeric)))) }
        return detail(facts: facts) {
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
                stopButton("Kill", row: .port(entry), stopping: stopping)
            }
            .buttonStyle(.glass)
            .controlSize(.small)
            warningLabel(.port(entry))
            if entry.exposed {
                Label("Other devices on your network can reach this port.", systemImage: "wifi")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
            }
            commandBox(entry.command)
        }
    }

    private func agentDetail(_ session: AgentSession) -> some View {
        let stopping = model.stopping.contains(session.id)
        var facts: [(String, String)] = []
        if let host = session.hostName, !session.isApp { facts.append(("Running in", host)) }
        if let folder = session.folder { facts.append(("Folder", (folder as NSString).abbreviatingWithTildeInPath)) }
        if let branch = session.branch { facts.append(("Branch", branch)) }
        if !session.ports.isEmpty { facts.append(("Servers", session.ports.map { ":\($0)" }.joined(separator: "  "))) }
        if let started = session.started { facts.append(("Started", started.formatted(.relative(presentation: .numeric)))) }
        if let active = session.lastActive { facts.append((session.isApp ? "Last thread" : "Last active", active.formatted(.relative(presentation: .numeric)))) }
        return detail(facts: facts) {
            VStack(alignment: .leading, spacing: 4) {
                Text(session.title)
                    .font(.system(size: 18, weight: .semibold))
                    .lineLimit(2)
                HStack(spacing: 6) {
                    Text(session.isApp ? "\(session.agent) desktop app" : session.agent)
                    if let status = session.status {
                        Text("·")
                        Circle().fill(session.isBusy ? Color.green : Color.secondary.opacity(0.6)).frame(width: 6, height: 6)
                        Text(status)
                    }
                }
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
            }
            HStack(spacing: 8) {
                if let host = session.hostName {
                    Button(action: onShow) { Label("Show \(host)", systemImage: "macwindow") }
                }
                Spacer(minLength: 0)
                stopButton(session.isApp ? "Quit" : "Kill", row: .agent(session), stopping: stopping)
            }
            .buttonStyle(.glass)
            .controlSize(.small)
            warningLabel(.agent(session))
            if !(session.resumeCommand ?? session.command).isEmpty { commandBox(session.resumeCommand ?? session.command) }
        }
    }

    /// The right side: a header and buttons on top, then rows of facts.
    private func detail<Header: View>(facts: [(String, String)], @ViewBuilder header: () -> Header) -> some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 10, content: header)
                .padding(14)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            Divider()
            VStack(spacing: 0) {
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

    private func stopButton(_ title: String, row: PortsRow, stopping: Bool) -> some View {
        let armed = model.armedID == row.id
        return Button(role: .destructive, action: onStop) {
            Label(stopping ? "Stopping…" : (armed ? "\(title) Anyway" : title), systemImage: "xmark.octagon")
        }
        .tint(.red)
        .disabled(stopping)
    }

    /// What else killing the row does, shown before it's killed and lit up once kill has been pressed.
    @ViewBuilder private func warningLabel(_ row: PortsRow) -> some View {
        if let warning = model.warning(for: row) {
            let armed = model.armedID == row.id
            HStack(alignment: .firstTextBaseline, spacing: 7) {
                Image(systemName: "exclamationmark.triangle.fill")
                VStack(alignment: .leading, spacing: 2) {
                    Text(warning).fixedSize(horizontal: false, vertical: true)
                    if armed { Text("Press ⌃X again to go ahead.").fontWeight(.semibold) }
                }
            }
            .font(.system(size: 11.5))
            .foregroundStyle(.orange)
            .padding(armed ? 8 : 0)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.orange.opacity(armed ? 0.14 : 0)))
        }
    }

    private func commandBox(_ text: String) -> some View {
        ScrollView {
            Text(text)
                .font(.system(size: 11.5, design: .monospaced))
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(9)
        }
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.primary.opacity(0.06)))
    }

    private func footer(_ selected: PortsRow?) -> some View {
        HStack(spacing: 14) {
            Image(systemName: model.mode == .agents ? "terminal" : "network")
                .foregroundStyle(.secondary)
            Text(model.mode == .agents ? "Agent Sessions" : "Local Ports")
                .foregroundStyle(.secondary)
            Spacer()
            switch selected {
            case .port(let entry):
                KeyHint(label: "Open", keys: ["↩"])
                if let host = entry.hostName { KeyHint(label: "Show \(host)", keys: ["⌘", "↩"]) }
                KeyHint(label: "Copy URL", keys: ["⌘", "⇧", "C"])
                if entry.folder != nil { KeyHint(label: "Folder", keys: ["⌘", "R"]) }
                KeyHint(label: model.armedID == entry.id ? "Kill Anyway" : "Kill", keys: ["⌃", "X"])
            case .agent(let session):
                if let host = session.hostName { KeyHint(label: "Show \(host)", keys: ["↩"]) }
                if session.resumeCommand != nil { KeyHint(label: "Copy Resume", keys: ["⌘", "⇧", "C"]) }
                if session.folder != nil { KeyHint(label: "Folder", keys: ["⌘", "R"]) }
                KeyHint(label: (session.isApp ? "Quit" : "Kill") + (model.armedID == session.id ? " Anyway" : ""), keys: ["⌃", "X"])
            case nil:
                EmptyView()
            }
            KeyHint(label: "Switch View", keys: ["⇥"])
        }
        .font(.system(size: 11.5))
        .lineLimit(1)
        .padding(.horizontal, 14)
        .frame(height: 36)
    }
}
