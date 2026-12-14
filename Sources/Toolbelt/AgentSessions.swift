import AppKit
import Darwin

// Coding agent sessions: the Claude Code, Codex and Antigravity sessions running on this Mac, in a terminal or in
// their desktop apps, for the Agent Sessions view of the local ports window.

/// One running coding agent: a session in a terminal, or a desktop app that holds its sessions inside itself.
struct AgentSession: Identifiable, Equatable {
    /// The agent's own process, or the app's when `isApp`.
    let pid: Int32
    /// "Claude Code", "Codex" or "Antigravity".
    var agent: String
    /// What the session is called, or the project folder when it has no name.
    var title: String
    /// "Busy", "Idle" and the like, when the agent says.
    var status: String?
    var folder: String?
    /// The git branch checked out in the folder.
    var branch: String?
    var started: Date?
    var lastActive: Date?
    /// The app whose window it's in.
    var hostName: String?
    var hostPID: Int32?
    var hostBundleID: String?
    var tty: String?
    /// A command that picks the session back up after it's closed.
    var resumeCommand: String?
    var command: String
    /// True for a desktop app, where quitting the app is the only way to stop it.
    var isApp: Bool
    /// The ports its dev servers are listening on.
    var ports: [Int] = []

    var id: String { "agent:\(pid)" }
    var folderName: String? { folder.map { ($0 as NSString).lastPathComponent } }
    var isBusy: Bool { status?.lowercased() == "busy" }

    func matches(_ query: String) -> Bool {
        [agent, title, status ?? "", folder ?? "", branch ?? "", hostName ?? "", ports.map(String.init).joined(separator: " ")]
            .contains { $0.localizedCaseInsensitiveContains(query) }
    }
}

/// The app a process runs inside, found by walking up through whatever started it.
struct ProcessHost {
    var name: String?
    var pid: Int32?
    var bundleID: String?
    /// The terminal device, like `/dev/ttys003`.
    var tty: String?
    /// The coding agent that started the process, if one did.
    var agent: String?
    var agentPID: Int32?
}

extension ProcessFacts {
    /// Which coding agent a program is, going by its path.
    static func agent(_ path: String) -> String? {
        let name = (path as NSString).lastPathComponent.lowercased()
        if name == "claude" || path.contains("/claude/versions/") { return "Claude Code" }
        if name == "codex" { return "Codex" }
        if name == "agy" { return "Antigravity" }
        return nil
    }

    /// Walks up from a process: its shell, perhaps a coding agent, then the app whose window it's in.
    static func host(of pid: Int32) -> ProcessHost {
        var host = ProcessHost()
        var current = pid
        var seen: Set<Int32> = []
        while current > 1, seen.insert(current).inserted {
            if host.tty == nil, let info = info(current) { host.tty = terminal(info) }
            if current != pid, host.agent == nil, let agent = agent(path(current)) {
                host.agent = agent
                host.agentPID = current
            }
            if let app = NSRunningApplication(processIdentifier: current), app.activationPolicy == .regular {
                host.name = app.localizedName
                host.pid = current
                host.bundleID = app.bundleIdentifier
                break
            }
            guard let parent = parent(current) else { break }
            current = parent
        }
        return host
    }

    static func allPIDs() -> [Int32] {
        let count = proc_listallpids(nil, 0)
        guard count > 0 else { return [] }
        var pids = [Int32](repeating: 0, count: Int(count) + 64)
        let filled = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<Int32>.size))
        return pids.prefix(max(0, Int(filled))).filter { $0 > 0 }
    }
}

enum AgentScanner {
    private static let codexApp = "com.openai.codex"
    private static let antigravityApp = "com.google.antigravity"

    /// Every coding agent running now, busy ones first. `ports` is the current port scan, used to say which
    /// servers each session started. Call it off the main thread.
    static func scan(ports: [PortEntry]) -> [AgentSession] {
        var sessions: [AgentSession] = []
        for pid in ProcessFacts.allPIDs() {
            let path = ProcessFacts.path(pid)
            guard let agent = ProcessFacts.agent(path) else { continue }
            let host = ProcessFacts.host(of: pid)
            // A helper the agent started for itself isn't a session of its own.
            if host.agent == agent { continue }
            // Nor are the engines a desktop app runs behind its window: the app gets one row below.
            if host.tty == nil, [codexApp, antigravityApp].contains(host.bundleID ?? "") { continue }

            let arguments = ProcessFacts.arguments(pid)
            let info = ProcessFacts.info(pid)
            var session = AgentSession(pid: pid, agent: agent, title: "",
                                       folder: ProcessFacts.workingFolder(pid).flatMap { $0 == "/" ? nil : $0 },
                                       started: info.map(ProcessFacts.started),
                                       hostName: host.name, hostPID: host.pid, hostBundleID: host.bundleID, tty: host.tty,
                                       command: arguments.isEmpty ? path : arguments.joined(separator: " "), isApp: false)
            if agent == "Claude Code" { addClaudeRecord(to: &session) }
            if session.title.isEmpty { session.title = session.folderName ?? agent }
            session.branch = session.folder.flatMap(branch)
            session.ports = ports.filter { $0.agentPID == pid }.map(\.port)
            sessions.append(session)
        }

        for app in NSWorkspace.shared.runningApplications {
            guard let bundleID = app.bundleIdentifier, app.activationPolicy == .regular else { continue }
            let pid = app.processIdentifier
            var session = AgentSession(pid: pid, agent: "", title: "", started: app.launchDate,
                                       hostName: app.localizedName, hostPID: pid, hostBundleID: bundleID,
                                       command: app.bundleURL?.path ?? "", isApp: true)
            switch bundleID {
            case codexApp:
                session.agent = "Codex"
                // The app keeps every thread inside itself, so the row is the app, named after the thread used last.
                let threads = codexThreads()
                session.title = threads.first?.name ?? "Codex app"
                session.lastActive = threads.first?.updated
                session.command = threads.isEmpty ? "" : "Recent threads\n" + threads.prefix(6).map { "• " + $0.name }.joined(separator: "\n")
            case antigravityApp:
                session.agent = "Antigravity"
                session.title = "Antigravity app"
                session.command = ""
            default:
                continue
            }
            session.ports = ports.filter { $0.hostPID == pid && $0.agentPID == nil && $0.isDevServer }.map(\.port)
            sessions.append(session)
        }

        return sessions.sorted {
            if $0.isBusy != $1.isBusy { return $0.isBusy }
            return ($0.lastActive ?? $0.started ?? .distantPast) > ($1.lastActive ?? $1.started ?? .distantPast)
        }
    }

    /// Claude Code keeps a small record of each live session: its name, whether it's busy, and its ID.
    private static func addClaudeRecord(to session: inout AgentSession) {
        let url = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude/sessions/\(session.pid).json")
        guard let data = try? Data(contentsOf: url),
              let record = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return }
        if let name = record["name"] as? String, !name.isEmpty { session.title = name }
        if let status = record["status"] as? String, !status.isEmpty { session.status = status.prefix(1).uppercased() + status.dropFirst() }
        if let folder = record["cwd"] as? String, !folder.isEmpty { session.folder = folder }
        if let updated = record["updatedAt"] as? Double { session.lastActive = Date(timeIntervalSince1970: updated / 1000) }
        if let id = record["sessionId"] as? String, !id.isEmpty { session.resumeCommand = "claude --resume \(id)" }
    }

    /// The Codex app's threads, the one used last first, from the index it keeps of them.
    private static func codexThreads() -> [(name: String, updated: Date?)] {
        let url = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".codex/session_index.jsonl")
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return [] }
        var threads: [(name: String, stamp: String)] = []
        for line in text.split(separator: "\n") {
            guard let record = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
                  let name = record["thread_name"] as? String, !name.isEmpty,
                  let stamp = record["updated_at"] as? String else { continue }
            threads.append((name, stamp))
        }
        let precise = ISO8601DateFormatter()
        precise.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        // The stamps are ISO dates, which sort as text.
        return threads.sorted { $0.stamp > $1.stamp }.map {
            ($0.name, precise.date(from: $0.stamp) ?? ISO8601DateFormatter().date(from: $0.stamp))
        }
    }

    /// The branch checked out in the repository a folder belongs to.
    private static func branch(_ folder: String) -> String? {
        var url = URL(fileURLWithPath: folder, isDirectory: true)
        for _ in 0..<12 {
            let git = url.appendingPathComponent(".git")
            var isDirectory: ObjCBool = false
            if FileManager.default.fileExists(atPath: git.path, isDirectory: &isDirectory) {
                var head = git.appendingPathComponent("HEAD")
                // In a worktree, .git is a file that points at the real folder.
                if !isDirectory.boolValue, let pointer = try? String(contentsOf: git, encoding: .utf8),
                   let path = pointer.split(separator: "\n").first?.dropFirst("gitdir: ".count) {
                    head = URL(fileURLWithPath: String(path), relativeTo: url).appendingPathComponent("HEAD")
                }
                guard let text = try? String(contentsOf: head, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines) else { return nil }
                let prefix = "ref: refs/heads/"
                return text.hasPrefix(prefix) ? String(text.dropFirst(prefix.count)) : String(text.prefix(7))
            }
            let parent = url.deletingLastPathComponent()
            if parent.path == url.path { break }
            url = parent
        }
        return nil
    }

    /// Stops a session: asks a terminal session to quit and forces it if it lingers, or quits a desktop app.
    static func stop(_ session: AgentSession) {
        if session.isApp {
            NSRunningApplication(processIdentifier: session.pid)?.terminate()
            return
        }
        kill(session.pid, SIGTERM)
        DispatchQueue.global().asyncAfter(deadline: .now() + 1.5) {
            // Process numbers get reused, so make sure it's still the same one.
            guard let info = ProcessFacts.info(session.pid), ProcessFacts.started(info) == session.started else { return }
            kill(session.pid, SIGKILL)
        }
    }
}
