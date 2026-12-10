import AppKit
import CryptoKit
import Vision

/// One thing that was copied: text, a link, a color, an image or a list of files.
struct ClipEntry: Codable, Identifiable, Equatable {
    enum Kind: String, Codable {
        case text, link, color, image, files

        var label: String {
            switch self {
            case .text: return "Text"
            case .link: return "Link"
            case .color: return "Color"
            case .image: return "Image"
            case .files: return "Files"
            }
        }

        var symbol: String {
            switch self {
            case .text: return "text.alignleft"
            case .link: return "link"
            case .color: return "paintpalette"
            case .image: return "photo"
            case .files: return "doc.on.doc"
            }
        }
    }

    var id = UUID()
    var kind: Kind
    /// The copied string, for text, links and colors.
    var text: String?
    /// File paths, for files.
    var paths: [String]?
    /// PNG file name in the store's Data folder, for images.
    var imageFile: String?
    /// Formatted versions of copied text (RTF, HTML): pasteboard type to file name in the Data folder.
    var rich: [String: String]?
    var width: Int?
    var height: Int?
    var byteCount: Int?
    /// Text read out of an image, so search finds it. Nil until the image has been looked at; empty if it has none.
    var imageText: String?
    /// Identifies the content, so copying the same thing again moves the entry up instead of adding another.
    var hash: String
    var appName: String?
    var appBundleID: String?
    var firstCopied = Date()
    var lastCopied = Date()
    var copyCount = 1
    var pinned = false

    /// One line for the list.
    var title: String {
        switch kind {
        case .text, .link, .color:
            let line = (text ?? "").split(whereSeparator: \.isNewline)
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .first { !$0.isEmpty } ?? ""
            return String(line.prefix(120))
        case .image:
            if let width, let height { return "Image (\(width) × \(height))" }
            return "Image"
        case .files:
            let names = (paths ?? []).map { ($0 as NSString).lastPathComponent }
            if names.count == 1 { return names[0] }
            return "\(names.count) files: " + names.prefix(3).joined(separator: ", ")
        }
    }

    func matches(_ query: String) -> Bool {
        let haystack = [text ?? "", (paths ?? []).joined(separator: "\n"), imageText ?? "", appName ?? "", kind.label]
        return haystack.contains { $0.localizedCaseInsensitiveContains(query) }
    }
}

/// The saved clipboard history, newest first. Text lives in the index; images and formatted text are files.
@MainActor
final class ClipStore: ObservableObject {
    static let shared = ClipStore()
    /// Unpinned entries kept, whatever the retention period.
    static let maxEntries = 1000
    /// Disk the saved images may take before the oldest unpinned ones go.
    static let maxImageBytes = 1_000_000_000

    @Published private(set) var entries: [ClipEntry] = []

    private let rootURL: URL
    private var indexURL: URL { rootURL.appendingPathComponent("history.json") }
    private var dataURL: URL { rootURL.appendingPathComponent("Data", isDirectory: true) }
    private var saveScheduled = false
    private let saveQueue = DispatchQueue(label: "toolbelt.clipboard-save", qos: .utility)

    private init() {
        rootURL = ShelfStore.shared.rootURL.appendingPathComponent("Clipboard", isDirectory: true)
        try? FileManager.default.createDirectory(at: dataURL, withIntermediateDirectories: true)
        // Only this user should be able to read what was copied.
        try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: rootURL.path)
        if let data = try? Data(contentsOf: indexURL) {
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            if let saved = try? decoder.decode([ClipEntry].self, from: data) {
                entries = saved
                removeOrphans()
            } else {
                // Unreadable: set it aside rather than let the next save write an empty history over it.
                let aside = rootURL.appendingPathComponent("history-unreadable-\(Int(Date().timeIntervalSince1970)).json")
                try? FileManager.default.moveItem(at: indexURL, to: aside)
            }
        } else {
            removeOrphans()
        }
        prune()
    }

    func fileURL(_ name: String) -> URL { dataURL.appendingPathComponent(name) }

    /// Deletes saved images and formatted text that no entry points at (left by a quit mid-save).
    private func removeOrphans() {
        let wanted = Set(entries.flatMap { [$0.imageFile].compactMap { $0 } + ($0.rich.map { Array($0.values) } ?? []) })
        for name in (try? FileManager.default.contentsOfDirectory(atPath: dataURL.path)) ?? [] where !wanted.contains(name) {
            try? FileManager.default.removeItem(at: fileURL(name))
        }
    }

    /// Pinned entries first, then the rest, each newest first.
    var ordered: [ClipEntry] {
        entries.filter(\.pinned) + entries.filter { !$0.pinned }
    }

    /// Adds a new entry, or moves the matching one to the top. `files` are written into the Data folder.
    func record(_ entry: ClipEntry, files: [String: Data] = [:]) {
        if let index = entries.firstIndex(where: { $0.hash == entry.hash }) {
            var existing = entries.remove(at: index)
            existing.lastCopied = Date()
            existing.copyCount += 1
            if let name = entry.appName { existing.appName = name; existing.appBundleID = entry.appBundleID }
            entries.insert(existing, at: 0)
        } else {
            for (name, data) in files {
                try? data.write(to: fileURL(name), options: .atomic)
            }
            entries.insert(entry, at: 0)
        }
        prune()
        scheduleSave()
    }

    /// Moves an entry to the top without counting it as copied again (it was pasted from the history).
    func touch(_ id: UUID) {
        guard let index = entries.firstIndex(where: { $0.id == id }) else { return }
        var entry = entries.remove(at: index)
        entry.lastCopied = Date()
        entries.insert(entry, at: 0)
        scheduleSave()
    }

    func setImageText(_ text: String, for id: UUID) {
        guard let index = entries.firstIndex(where: { $0.id == id }) else { return }
        entries[index].imageText = text
        scheduleSave()
    }

    /// Reads the text in every saved image that hasn't been looked at yet (ones saved before this existed).
    func readUnreadImages() {
        for entry in entries where entry.kind == .image && entry.imageText == nil {
            guard let name = entry.imageFile else { continue }
            ImageTextReader.read(fileURL(name), for: entry.id)
        }
    }

    func togglePin(_ id: UUID) {
        guard let index = entries.firstIndex(where: { $0.id == id }) else { return }
        entries[index].pinned.toggle()
        scheduleSave()
    }

    func delete(_ id: UUID) {
        guard let index = entries.firstIndex(where: { $0.id == id }) else { return }
        removeFiles(of: entries.remove(at: index))
        scheduleSave()
    }

    func clear(keepPinned: Bool) {
        let gone = entries.filter { !(keepPinned && $0.pinned) }
        entries.removeAll { !(keepPinned && $0.pinned) }
        gone.forEach(removeFiles)
        scheduleSave()
    }

    /// Drops unpinned entries past the retention period or the entry cap.
    func prune() {
        var keep: [ClipEntry] = []
        var gone: [ClipEntry] = []
        let cutoff = Settings.clipboardRetentionDays > 0
            ? Date().addingTimeInterval(-Double(Settings.clipboardRetentionDays) * 86_400) : .distantPast
        var unpinned = 0
        var imageBytes = 0
        for entry in entries {
            let bytes = entry.kind == .image ? (entry.byteCount ?? 0) : 0
            if entry.pinned {
                imageBytes += bytes
                keep.append(entry)
            } else if entry.lastCopied >= cutoff, unpinned < Self.maxEntries, imageBytes + bytes <= Self.maxImageBytes {
                unpinned += 1
                imageBytes += bytes
                keep.append(entry)
            } else {
                gone.append(entry)
            }
        }
        guard !gone.isEmpty else { return }
        entries = keep
        gone.forEach(removeFiles)
        scheduleSave()
    }

    private func removeFiles(of entry: ClipEntry) {
        let names = [entry.imageFile].compactMap { $0 } + (entry.rich.map { Array($0.values) } ?? [])
        for name in names { try? FileManager.default.removeItem(at: fileURL(name)) }
    }

    /// Several changes in a row (a prune after an add) become one write.
    private func scheduleSave() {
        guard !saveScheduled else { return }
        saveScheduled = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
            guard let self else { return }
            self.saveScheduled = false
            // A long history is a lot to encode, so that happens off the main thread, one save at a time.
            let entries = self.entries
            let url = self.indexURL
            self.saveQueue.async { Self.write(entries, to: url) }
        }
    }

    /// Saves before returning. For quitting.
    func saveNow() {
        let entries = self.entries
        let url = indexURL
        saveQueue.sync { Self.write(entries, to: url) }
    }

    nonisolated private static func write(_ entries: [ClipEntry], to url: URL) {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(entries) else { return }
        try? data.write(to: url, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    // MARK: Back onto the clipboard

    /// Puts an entry back on the clipboard. `plain` drops text formatting. False if there was nothing to put there.
    @discardableResult
    func copyToClipboard(_ entry: ClipEntry, plain: Bool = false) -> Bool {
        ClipboardWatcher.shared.flush()
        let pb = NSPasteboard.general
        switch entry.kind {
        case .text, .link, .color:
            pb.clearContents()
            if !plain {
                for (type, name) in entry.rich ?? [:] {
                    if let data = try? Data(contentsOf: fileURL(name)) {
                        pb.setData(data, forType: NSPasteboard.PasteboardType(type))
                    }
                }
            }
            pb.setString(entry.text ?? "", forType: .string)
        case .image:
            guard let name = entry.imageFile, let data = try? Data(contentsOf: fileURL(name)) else { NSSound.beep(); return false }
            pb.clearContents()
            pb.setData(data, forType: .png)
            if let tiff = NSImage(data: data)?.tiffRepresentation { pb.setData(tiff, forType: .tiff) }
        case .files:
            let urls = (entry.paths ?? []).map { URL(fileURLWithPath: $0) }.filter { FileManager.default.fileExists(atPath: $0.path) }
            guard !urls.isEmpty else { NSSound.beep(); return false }
            FileClip.write(urls)
        }
        // This is the history's own write, not a new copy.
        ClipboardWatcher.shared.skipCurrentChange()
        touch(entry.id)
        return true
    }
}

/// Watches the clipboard and records what's copied. macOS has no notification for clipboard changes, so this
/// compares the pasteboard's change count twice a second, which costs next to nothing.
@MainActor
final class ClipboardWatcher {
    static let shared = ClipboardWatcher()

    /// Password managers and the like mark what they copy with these (see nspasteboard.org); never recorded.
    private static let privateTypes: Set<String> = [
        "org.nspasteboard.ConcealedType", "org.nspasteboard.TransientType", "org.nspasteboard.AutoGeneratedType",
        "com.agilebits.onepassword", "de.petermaurer.TransientPasteboardType", "Pasteboard generator type",
        // Copied on another device: reading it would wait on the network, so it's left alone.
        "com.apple.is-remote-clipboard",
    ]
    private static let richTypes: [NSPasteboard.PasteboardType] = [.rtf, .html]
    private static let maxTextBytes = 1_000_000
    private static let maxRichBytes = 2_000_000
    private static let maxImageBytes = 40_000_000

    private var timer: Timer?
    private var lastChange = NSPasteboard.general.changeCount
    private let work = DispatchQueue(label: "toolbelt.clipboard-history", qos: .utility)

    /// Starts or stops watching to match Settings.
    func refresh() {
        if Settings.clipboardHistoryEnabled {
            guard timer == nil else { return }
            lastChange = NSPasteboard.general.changeCount
            ClipStore.shared.readUnreadImages()
            let timer = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.check() }
            }
            timer.tolerance = 0.25
            RunLoop.main.add(timer, forMode: .common)
            self.timer = timer
        } else {
            timer?.invalidate()
            timer = nil
        }
    }

    /// Call right after writing to the clipboard to keep that write out of the history.
    func skipCurrentChange() {
        lastChange = NSPasteboard.general.changeCount
    }

    /// Records anything copied since the last look. Call before writing to the clipboard, so that copy isn't lost.
    func flush() {
        if timer != nil { check() }
    }

    private func check() {
        let pb = NSPasteboard.general
        guard pb.changeCount != lastChange else { return }
        lastChange = pb.changeCount
        capture(pb)
    }

    private func capture(_ pb: NSPasteboard) {
        let types = pb.types ?? []
        guard !types.contains(where: { Self.privateTypes.contains($0.rawValue) }) else { return }

        let front = NSWorkspace.shared.frontmostApplication
        let appName = front?.localizedName
        let appBundleID = front?.bundleIdentifier

        let fileURLs = (pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]) ?? []
        if !fileURLs.isEmpty {
            let paths = fileURLs.map(\.path)
            ClipStore.shared.record(ClipEntry(kind: .files, paths: paths, hash: Self.hash("files", Data(paths.joined(separator: "\n").utf8)),
                                              appName: appName, appBundleID: appBundleID))
            return
        }

        if let string = pb.string(forType: .string), !string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            guard string.utf8.count <= Self.maxTextBytes else { return }
            let id = UUID()
            var rich: [String: String] = [:]
            var files: [String: Data] = [:]
            for type in Self.richTypes {
                guard let data = pb.data(forType: type), data.count <= Self.maxRichBytes else { continue }
                let name = "\(id.uuidString).\(type == .rtf ? "rtf" : "html")"
                rich[type.rawValue] = name
                files[name] = data
            }
            ClipStore.shared.record(ClipEntry(id: id, kind: Self.kind(of: string), text: string, rich: rich.isEmpty ? nil : rich,
                                              byteCount: string.utf8.count, hash: Self.hash("text", Data(string.utf8)),
                                              appName: appName, appBundleID: appBundleID), files: files)
            return
        }

        guard let type = [NSPasteboard.PasteboardType.png, .tiff].first(where: { types.contains($0) }),
              let raw = pb.data(forType: type), raw.count <= Self.maxImageBytes else { return }
        // Converting a large screenshot to PNG takes a moment, so do it off the main thread.
        work.async {
            guard let rep = NSBitmapImageRep(data: raw) else { return }
            let png = type == .png ? raw : (rep.representation(using: .png, properties: [:]) ?? raw)
            let id = UUID()
            let name = id.uuidString + ".png"
            let entry = ClipEntry(id: id, kind: .image, imageFile: name, width: rep.pixelsWide, height: rep.pixelsHigh,
                                  byteCount: png.count, hash: Self.hash("image", raw), appName: appName, appBundleID: appBundleID)
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    ClipStore.shared.record(entry, files: [name: png])
                    ImageTextReader.read(ClipStore.shared.fileURL(name), for: id)
                }
            }
        }
    }

    nonisolated private static func hash(_ prefix: String, _ data: Data) -> String {
        prefix + ":" + SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    /// Text that's a single web address is a link; a hex code like #1A2B3C is a color.
    static func kind(of string: String) -> ClipEntry.Kind {
        let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
        if ClipColor.parse(trimmed) != nil { return .color }
        if !trimmed.contains(where: \.isWhitespace), let url = URL(string: trimmed),
           let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme), url.host != nil {
            return .link
        }
        return .text
    }
}

enum ClipColor {
    /// Reads #RGB, #RRGGBB or #RRGGBBAA.
    static func parse(_ string: String) -> NSColor? {
        guard string.hasPrefix("#") else { return nil }
        var hex = String(string.dropFirst())
        guard [3, 6, 8].contains(hex.count), hex.allSatisfy(\.isHexDigit) else { return nil }
        if hex.count == 3 { hex = hex.map { "\($0)\($0)" }.joined() }
        guard let value = UInt64(hex, radix: 16) else { return nil }
        let hasAlpha = hex.count == 8
        let r = CGFloat((value >> (hasAlpha ? 24 : 16)) & 0xFF) / 255
        let g = CGFloat((value >> (hasAlpha ? 16 : 8)) & 0xFF) / 255
        let b = CGFloat((value >> (hasAlpha ? 8 : 0)) & 0xFF) / 255
        let a = hasAlpha ? CGFloat(value & 0xFF) / 255 : 1
        return NSColor(srgbRed: r, green: g, blue: b, alpha: a)
    }
}

/// Reads the text in a saved image with the Vision framework, on this Mac, so the history can be searched by it.
enum ImageTextReader {
    /// One image at a time, in the background.
    private static let queue = DispatchQueue(label: "toolbelt.image-text", qos: .utility)

    @MainActor
    static func read(_ url: URL, for id: UUID) {
        queue.async {
            let text = recognize(url)
            DispatchQueue.main.async {
                MainActor.assumeIsolated { ClipStore.shared.setImageText(text, for: id) }
            }
        }
    }

    /// Reads the text in any image file and hands it back on the main thread.
    static func read(_ url: URL, completion: @escaping @MainActor (String) -> Void) {
        queue.async {
            let text = recognize(url)
            DispatchQueue.main.async {
                MainActor.assumeIsolated { completion(text) }
            }
        }
    }

    private static func recognize(_ url: URL) -> String {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        guard (try? VNImageRequestHandler(url: url).perform([request])) != nil else { return "" }
        return (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
    }
}
