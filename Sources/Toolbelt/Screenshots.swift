import AppKit
import UniformTypeIdentifiers

/// Screenshots that go straight to the clipboard (and optionally a shelf), plus a watcher that does the
/// same for screenshots taken with the system shortcuts (⌘⇧3, ⌘⇧4, ⌘⇧5).
@MainActor
enum Screenshots {
    enum Mode { case area, window }

    /// Runs the system's interactive capture. Esc cancels as usual.
    static func capture(_ mode: Mode, toShelf: Bool) {
        var args = ["-i"]
        if mode == .window { args.append("-W") }
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("Screenshot \(stamp()).png")
        // Always write a file so the clipboard gets PNG data, which every chat box accepts.
        args.append(file.path)

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        process.arguments = args
        process.terminationHandler = { _ in
            DispatchQueue.main.async {
                // No file means the capture was cancelled.
                guard FileManager.default.fileExists(atPath: file.path) else { return }
                copyImage(at: file)
                if toShelf {
                    AppDelegate.shared.showOnScreenshotShelf([file], moveIntoStore: true)
                } else {
                    try? FileManager.default.removeItem(at: file)
                }
            }
        }
        do { try process.run() } catch { NSSound.beep() }
    }

    static func latestToClipboardAndShelf() {
        guard let latest = newestScreenshots(since: .distantPast).first else { NSSound.beep(); return }
        copyImage(at: latest)
        AppDelegate.shared.showOnScreenshotShelf([latest], moveIntoStore: false)
    }

    /// Puts the image on the clipboard as PNG and TIFF, the same way the system's "copy" capture does.
    static func copyImage(at url: URL) {
        guard let image = NSImage(contentsOf: url) else { return }
        let item = NSPasteboardItem()
        if url.pathExtension.lowercased() == "png", let data = try? Data(contentsOf: url) {
            item.setData(data, forType: .png)
        } else if let tiff = image.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
                  let png = rep.representation(using: .png, properties: [:]) {
            item.setData(png, forType: .png)
        }
        if let tiff = image.tiffRepresentation { item.setData(tiff, forType: .tiff) }
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.writeObjects([item])
    }

    /// Where the system saves screenshots (Screenshot app > Options > Save to), Desktop by default.
    static var folder: URL {
        let saved = CFPreferencesCopyAppValue("location" as CFString, "com.apple.screencapture" as CFString) as? String
        if let saved, !saved.isEmpty {
            return URL(fileURLWithPath: (saved as NSString).expandingTildeInPath, isDirectory: true)
        }
        return FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Desktop", isDirectory: true)
    }

    private static var namePrefix: String {
        (CFPreferencesCopyAppValue("name" as CFString, "com.apple.screencapture" as CFString) as? String) ?? "Screenshot"
    }

    /// Screenshot images in the save folder created after `date`, newest first.
    static func newestScreenshots(since date: Date) -> [URL] {
        let keys: [URLResourceKey] = [.creationDateKey, .contentTypeKey]
        guard let urls = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: keys,
                                                                      options: [.skipsHiddenFiles]) else { return [] }
        let prefix = namePrefix
        let dated: [(URL, Date)] = urls.compactMap { url in
            guard url.lastPathComponent.hasPrefix(prefix),
                  let values = try? url.resourceValues(forKeys: Set(keys)),
                  let type = values.contentType, type.conforms(to: .image),
                  let created = values.creationDate, created > date else { return nil }
            return (url, created)
        }
        return dated.sorted { $0.1 > $1.1 }.map(\.0)
    }

    private static func stamp() -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd 'at' HH.mm.ss"
        return formatter.string(from: Date())
    }
}

/// Watches the screenshot folder with a kqueue source (no polling) while either option is on.
@MainActor
final class ScreenshotWatcher {
    static let shared = ScreenshotWatcher()

    private var source: DispatchSourceFileSystemObject?
    private var watchedPath: String?
    private var lastSeen = Date()
    private var pending: DispatchWorkItem?

    /// Starts, stops or re-points the watcher to match Settings.
    func refresh() {
        let wanted = Settings.copyNewScreenshots || Settings.shelfNewScreenshots
        let path = Screenshots.folder.path
        if !wanted {
            stop()
            return
        }
        guard source == nil || watchedPath != path else { return }
        stop()
        watchedPath = path
        // The first open of ~/Desktop can wait on macOS's folder-access prompt, so keep it off the main thread.
        DispatchQueue.global(qos: .utility).async {
            let fd = open(path, O_EVTONLY)
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self.startSource(fd: fd, path: path) }
            }
        }
    }

    private func startSource(fd: Int32, path: String) {
        guard fd >= 0 else { NSLog("Toolbelt: can't watch \(path)"); return }
        // Settings may have changed while the folder was opening.
        guard watchedPath == path, source == nil else { close(fd); return }
        let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: [.write, .rename], queue: .main)
        source.setEventHandler { [weak self] in
            MainActor.assumeIsolated { self?.folderChanged() }
        }
        source.setCancelHandler { close(fd) }
        source.resume()
        self.source = source
        watchedPath = path
        lastSeen = Date()
    }

    private func stop() {
        source?.cancel()
        source = nil
        watchedPath = nil
    }

    private func folderChanged() {
        // The system writes a temp file and renames it; wait for that to settle.
        pending?.cancel()
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated { self?.scan() }
        }
        pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: work)
    }

    private func scan() {
        let fresh = Screenshots.newestScreenshots(since: lastSeen)
        guard let newest = fresh.first else { return }
        if let created = try? newest.resourceValues(forKeys: [.creationDateKey]).creationDate {
            lastSeen = created
        }
        if Settings.copyNewScreenshots { Screenshots.copyImage(at: newest) }
        if Settings.shelfNewScreenshots { AppDelegate.shared.showOnScreenshotShelf(fresh.reversed(), moveIntoStore: false) }
    }
}
