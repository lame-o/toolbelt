import AppKit
import Carbon
import SwiftUI
import ScreenCaptureKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private(set) static var shared: AppDelegate!

    private var controllers: [UUID: ShelfController] = [:]
    private let statusMenu = StatusMenuController()
    private let shake = ShakeDetector()
    private var settingsWindow: NSWindow?
    private let settingsRouter = SettingsRouter()
    let pie = PieController()
    let clipboard = ClipboardPanelController()
    let snippets = SnippetPanelController()
    let files = FilesPanelController()
    let search = SearchPanelController()
    let ports = PortsPanelController()
    /// The shelf grabbed files and screenshots collect on while it stays open.
    private var pocketShelfID: UUID?

    var openShelfIDs: Set<UUID> { Set(controllers.keys) }

    override init() {
        super.init()
        AppDelegate.shared = self
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        Settings.register()
        installEditMenu()
        ShelfStore.shared.prune(keeping: [])
        statusMenu.install()

        registerShortcuts()
        ScreenshotWatcher.shared.refresh()
        ClipboardWatcher.shared.refresh()
        SnippetExpander.shared.refresh()

        shake.onShake = { [weak self] in self?.newShelf(under: NSEvent.mouseLocation) }
        shake.onNotch = { [weak self] _ in self?.newShelf() }
        shake.start()

        if !Settings.didFirstLaunch {
            Settings.didFirstLaunch = true
            _ = LoginItem.set(true)
        }

        handleTestArguments()
    }

    /// A menu bar app has no menus of its own, and without an Edit menu ⌘V, ⌘C, ⌘X, ⌘A and ⌘Z do nothing
    /// in its text fields. This one is never shown; it's there for the shortcuts.
    private func installEditMenu() {
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        let redo = edit.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "z")
        redo.keyEquivalentModifierMask = [.command, .shift]
        edit.addItem(.separator())
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        let main = NSMenu()
        main.addItem(NSMenuItem()) // the app menu's slot
        let item = NSMenuItem()
        item.submenu = edit
        main.addItem(item)
        NSApp.mainMenu = main
    }

    func applicationWillTerminate(_ notification: Notification) {
        ClipStore.shared.saveNow()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        newShelf()
        return false
    }

    /// Every shelf opens just under the notch; extra shelves step down so they don't stack exactly.
    @discardableResult
    func newShelf() -> ShelfController {
        present(ShelfStore.shared.createShelf())
    }

    /// Opens a shelf with the pointer over its middle, so a file being dragged can be dropped without moving.
    @discardableResult
    func newShelf(under point: NSPoint) -> ShelfController {
        let id = ShelfStore.shared.createShelf()
        let controller = ShelfController(shelfID: id)
        controllers[id] = controller
        let height = controller.panel.frame.height
        controller.showBelow(NSPoint(x: point.x, y: point.y + height / 2 + 6))
        return controller
    }

    private var notchAnchor: NSPoint {
        guard let screen = ShakeDetector.notchScreen else { return NSEvent.mouseLocation }
        let zone = ShakeDetector.notchZone(on: screen)
        let step = CGFloat(max(controllers.count, 0) % 5) * 28
        return NSPoint(x: zone.midX + step, y: zone.minY - step)
    }

    func newShelfFromClipboard() {
        let controller = newShelf()
        if !controller.accept(.general) {
            controller.close()
            NSSound.beep()
        }
    }

    func openShelf(_ id: UUID) {
        if let existing = controllers[id] {
            existing.bringToFront()
        } else {
            present(id)
        }
    }

    @discardableResult
    private func present(_ id: UUID) -> ShelfController {
        let anchor = notchAnchor
        let controller = ShelfController(shelfID: id)
        controllers[id] = controller
        controller.showBelow(anchor)
        return controller
    }

    func shelfDidClose(_ id: UUID) {
        controllers[id] = nil
        ShelfStore.shared.prune(keeping: openShelfIDs)
    }

    /// Only one pop-up (pie, search, clipboard history, snippets, files, ports) is up at a time: opening one closes the rest
    /// first, in the same step, so two never share the screen however fast the shortcuts are pressed.
    func closePopups(except keep: AnyObject) {
        if keep !== pie, pie.isVisible { pie.close() }
        if keep !== clipboard { clipboard.close() }
        if keep !== snippets { snippets.close() }
        if keep !== files { files.close() }
        if keep !== search { search.close() }
        if keep !== ports { ports.close() }
    }

    /// Registers every shortcut from Settings, or just one after it's changed. False if macOS refused one.
    @discardableResult
    func registerShortcuts(only: Settings.Shortcut? = nil) -> Bool {
        var ok = true
        for shortcut in Settings.Shortcut.allCases where only == nil || only == shortcut {
            let name = shortcut.rawValue
            guard let combo = Settings.combo(shortcut) else {
                HotKeyCenter.shared.unregister(name)
                continue
            }
            let registered: Bool
            switch shortcut {
            case .pie:
                registered = HotKeyCenter.shared.register(name, combo, onPress: { [weak self] in self?.pie.hotKeyPressed() },
                                                          onRelease: { [weak self] in self?.pie.hotKeyReleased() })
            case .search:
                registered = HotKeyCenter.shared.register(name, combo, onPress: { [weak self] in self?.search.toggle() })
            case .grabFiles:
                registered = HotKeyCenter.shared.register(name, combo, onPress: { FileClip.grab() })
            case .pasteFiles:
                registered = HotKeyCenter.shared.register(name, combo, onPress: { FileClip.paste() })
            case .newShelf:
                registered = HotKeyCenter.shared.register(name, combo, onPress: { [weak self] in self?.newShelf() })
            case .clipboardShelf:
                registered = HotKeyCenter.shared.register(name, combo, onPress: { [weak self] in self?.newShelfFromClipboard() })
            case .screenshotToClipboard:
                registered = HotKeyCenter.shared.register(name, combo, onPress: { Screenshots.capture(.area, toShelf: false) })
            case .screenshotToShelf:
                registered = HotKeyCenter.shared.register(name, combo, onPress: { Screenshots.capture(.area, toShelf: true) })
            case .clipboardHistory:
                registered = HotKeyCenter.shared.register(name, combo, onPress: { [weak self] in self?.clipboard.toggle() })
            case .snippets:
                registered = HotKeyCenter.shared.register(name, combo, onPress: { [weak self] in self?.snippets.toggle() })
            case .files:
                registered = HotKeyCenter.shared.register(name, combo, onPress: { [weak self] in self?.files.toggle() })
            case .ports:
                registered = HotKeyCenter.shared.register(name, combo, onPress: { [weak self] in self?.ports.toggle() })
            }
            ok = ok && registered
        }
        return ok
    }

    /// Adds files to the screenshot shelf if it's still open, else opens a new one. `moveIntoStore` hands the
    /// files to the shelf (they're deleted with it); otherwise they're referenced where they are.
    func showOnPocketShelf(_ urls: [URL], moveIntoStore: Bool) {
        let controller: ShelfController
        if let id = pocketShelfID, let open = controllers[id] {
            controller = open
            controller.bringToFront()
        } else {
            controller = newShelf()
            pocketShelfID = controller.shelfID
        }
        let items: [ShelfItem] = urls.compactMap { url in
            guard moveIntoStore else { return ShelfItem(url: url, owned: false) }
            let dest = Ingest.uniqueURL(in: ShelfStore.shared.contentDirectory(for: controller.shelfID), name: url.lastPathComponent)
            guard (try? FileManager.default.moveItem(at: url, to: dest)) != nil else { return nil }
            return ShelfItem(url: dest, owned: true)
        }
        ShelfStore.shared.add(items, to: controller.shelfID)
    }

    /// Where "Paste grabbed files" takes files from: the pocket shelf, else the most recently changed open shelf.
    var pasteSourceShelf: ShelfController? {
        if let id = pocketShelfID, let pocket = controllers[id], !pocket.items.isEmpty { return pocket }
        return controllers.values
            .filter { !$0.items.isEmpty }
            .max { (ShelfStore.shared.shelf($0.shelfID)?.updatedAt ?? .distantPast) < (ShelfStore.shared.shelf($1.shelfID)?.updatedAt ?? .distantPast) }
    }

    func showSettings(tab: SettingsTab? = nil) {
        if let tab { settingsRouter.tab = tab }
        if settingsWindow == nil {
            let window = NSWindow(contentViewController: NSHostingController(rootView: SettingsView(router: settingsRouter)))
            window.title = "Toolbelt Settings"
            // Content runs under a clear title bar so the glass sidebar reaches the top, like System Settings.
            window.styleMask = [.titled, .closable, .miniaturizable, .fullSizeContentView]
            window.titlebarAppearsTransparent = true
            window.titleVisibility = .hidden
            window.toolbar = NSToolbar(identifier: "settings")
            window.toolbarStyle = .unified
            window.isReleasedWhenClosed = false
            window.center()
            settingsWindow = window
        }
        NSApp.activate(ignoringOtherApps: true)
        settingsWindow?.makeKeyAndOrderFront(nil)
    }

    /// Opens Settings on the snippet editor, for a new snippet or an existing one.
    func editSnippet(_ snippet: Snippet) {
        showSettings(tab: .snippets)
        settingsRouter.editingSnippet = snippet
    }

    func showAbout() {
        NSApp.activate(ignoringOtherApps: true)
        NSApp.orderFrontStandardAboutPanel(options: [
            .credits: NSAttributedString(string: "Hold ⌥` for the pie. Drag a file up to the notch for a shelf.\nShelf based on Ledge by James Borland (MIT).",
                                         attributes: [.font: NSFont.systemFont(ofSize: 11)]),
        ])
    }

    /// Test flags (launch with `open`, see scripts/snapshots.sh): `--shelf <file>...` opens a shelf holding
    /// those files, `--select` selects its first item, `--drop-target` shows the drop highlight, `--settings`
    /// opens Settings, `--appearance light|dark` forces one. `--stage` puts a plain backdrop behind everything
    /// (so screenshots show nothing personal), `--glow` holds the notch glow, and `--rect-out file` writes the
    /// rect to screenshot as `x,y,w,h` for `screencapture -R`. `--settings-snapshot`/`--glow-snapshot out.png`
    /// render those views straight to a PNG. `--clipboard-history` opens the clipboard history, and
    /// `--clipboard-snapshot out.png` renders it (`--clipboard-query text` types a search first); `--snippets` and `--snippets-snapshot` do the same for the
    /// snippet search, `--files` and `--files-snapshot` do it for the file browser (`--files-select name` picks a file and
    /// `--files-expand` opens its preview up), `--search text` opens the search with that typed (`--search-move 9,-9` presses ↓ nine times then ↑ nine, `--search-snapshot out.png` renders it), `--ports` opens the local ports (`--ports-all` lists every port, `--ports-agents` lists agent sessions and `--ports-agent text` picks one (`--ports-arm` presses kill on it once), `--ports-select 3000` picks a port, `--ports-kill 3000` kills one, `--ports-snapshot out.png` renders it), and `--snippet-expand text` prints a snippet with its placeholders filled in.
    private func handleTestArguments() {
        let args = CommandLine.arguments
        func value(_ flag: String) -> String? {
            guard let i = args.firstIndex(of: flag), i + 1 < args.count else { return nil }
            return args[i + 1]
        }
        if let look = value("--appearance") {
            NSApp.appearance = NSAppearance(named: look == "light" ? .aqua : .darkAqua)
        }
        let staged = args.contains("--stage")
        if staged { showStage() }
        if args.contains("--clipboard") { newShelfFromClipboard() }
        if let i = args.firstIndex(of: "--pie"), let screen = NSScreen.main {
            let highlight = i + 1 < args.count ? Int(args[i + 1]) : nil
            pie.openForTesting(at: NSPoint(x: screen.frame.midX, y: screen.frame.midY), highlight: highlight)
        }
        if args.contains("--settings-pie") { showSettings(tab: .pie) }
        if let text = value("--snippet-expand") {
            let result = SnippetText.expand(text, clipboard: "CLIP{cursor}")
            print("\(result.text)|back=\(result.cursorBack)")
            fflush(stdout)
            NSApp.terminate(nil)
        }
        if args.contains("--files") || value("--files-snapshot") != nil {
            files.open()
            files.setUpForTesting(select: value("--files-select"), expand: args.contains("--files-expand"))
            if let out = value("--files-snapshot") {
                Self.snapshot(after: 2.5, files.contentView, to: URL(fileURLWithPath: out)) { [files] in
                    FileHandle.standardError.write("files window open: \(files.isVisible)\n".data(using: .utf8)!)
                }
            }
        }
        if let text = value("--search") ?? (value("--search-snapshot") != nil ? "" : nil) {
            search.open(query: text)
            if let moves = value("--search-move") { search.moveForTesting(moves.split(separator: ",").compactMap { Int($0) }) }
            if let out = value("--search-snapshot") {
                Self.snapshot(after: 2.5, search.contentView, to: URL(fileURLWithPath: out)) { [search] in FileHandle.standardError.write((search.debugState + "\n").data(using: .utf8)!) }
            }
        }
        if args.contains("--ports") || value("--ports-snapshot") != nil {
            ports.open(mode: args.contains("--ports-agents") ? .agents : args.contains("--ports-all") ? .all : .servers)
            if let port = value("--ports-select").flatMap(Int.init) { ports.selectForTesting(port: port, kill: false) }
            if let port = value("--ports-kill").flatMap(Int.init) { ports.selectForTesting(port: port, kill: true) }
            if let text = value("--ports-agent") { ports.selectForTesting(text: text, kill: false, arm: args.contains("--ports-arm")) }
            if let out = value("--ports-snapshot") {
                Self.snapshot(after: 2, ports.contentView, to: URL(fileURLWithPath: out)) {}
            }
        }
        if args.contains("--snippets") || value("--snippets-snapshot") != nil {
            snippets.open()
            if let out = value("--snippets-snapshot") {
                Self.snapshot(after: 1.2, snippets.contentView, to: URL(fileURLWithPath: out)) {}
            }
        }
        if args.contains("--clipboard-history") || value("--clipboard-snapshot") != nil {
            clipboard.open()
            if let query = value("--clipboard-query") { clipboard.search(query) }
            if let out = value("--clipboard-snapshot") {
                Self.snapshot(after: 1.2, clipboard.contentView, to: URL(fileURLWithPath: out)) { [clipboard] in
                    FileHandle.standardError.write("clipboard first responder: \(clipboard.firstResponderDescription)\n".data(using: .utf8)!)
                }
            }
        }
        if let out = value("--pie-snapshot") {
            let model = PieModel()
            model.slices = PieStore.shared.slices
            model.highlighted = 1
            model.shown = true
            let view = PieView(model: model, onPick: { _ in })
                .background(LinearGradient(colors: [.indigo, .teal], startPoint: .top, endPoint: .bottom))
            let renderer = ImageRenderer(content: view)
            renderer.scale = 2
            if let image = renderer.nsImage, let tiff = image.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff) {
                try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: out))
            }
            NSApp.terminate(nil)
        }
        if let name = value("--settings-tab"), let tab = SettingsTab(rawValue: name) { settingsRouter.tab = tab }
        if args.contains("--settings") || value("--settings-snapshot") != nil {
            showSettings()
            if staged, let window = settingsWindow, let screen = stageWindow?.screen {
                window.level = .statusBar + 2
                window.setFrameOrigin(NSPoint(x: screen.frame.midX - window.frame.width / 2,
                                              y: screen.visibleFrame.midY - window.frame.height / 2))
            }
        }
        if let out = value("--settings-snapshot") {
            Self.snapshot(after: 1.5, settingsWindow?.contentView, to: URL(fileURLWithPath: out)) {}
        }
        if let i = args.firstIndex(of: "--glow-snapshot"), i + 1 < args.count, let screen = ShakeDetector.notchScreen {
            let glow = NotchGlow()
            glow.update(proximity: 1, zone: ShakeDetector.notchZone(on: screen))
            if args.contains("--flare") { glow.flare() }
            Self.snapshot(after: 1.2, glow.contentView, to: URL(fileURLWithPath: args[i + 1])) { _ = glow }
        }
        if args.contains("--glow"), let screen = ShakeDetector.notchScreen {
            let glow = NotchGlow()
            glow.update(proximity: 1, zone: ShakeDetector.notchZone(on: screen))
            glow.flare()
            heldGlow = glow
        }
        if args.contains("--print-notch") {
            let screen = NSScreen.screens[0]
            print("notch zone:", ShakeDetector.notchZone(at: NSPoint(x: screen.frame.midX, y: screen.frame.maxY - 1)) ?? .zero,
                  "screen:", screen.frame, "left:", screen.auxiliaryTopLeftArea ?? .zero, "right:", screen.auxiliaryTopRightArea ?? .zero)
            fflush(stdout)
        }
        var shelf: ShelfController?
        if let index = args.firstIndex(of: "--shelf") {
            let paths = args[(index + 1)...].prefix { !$0.hasPrefix("--") }
            let controller = newShelf()
            ShelfStore.shared.add(paths.map { ShelfItem(url: URL(fileURLWithPath: $0), owned: false) }, to: controller.shelfID)
            if staged {
                // Sit lower than usual so the glow under the notch stays in frame.
                controller.panel.level = .statusBar + 2
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                    let origin = controller.panel.frame.origin
                    controller.panel.setFrameOrigin(NSPoint(x: origin.x, y: origin.y - 90))
                }
            }
            if args.contains("--drop-target") { controller.setDropTarget(true) }
            if args.contains("--select"), let first = controller.items.first {
                controller.selection = [first.id]
                controller.bringToFront()
            }
            shelf = controller
        }
        if let out = value("--shot") {
            // Captures the staged scene with ScreenCaptureKit (needs Screen Recording), then quits.
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.2) { [weak self] in
                guard let self else { return }
                let rect = self.pie.isVisible ? self.pie.frame.insetBy(dx: -60, dy: -60)
                    : self.ports.isVisible ? self.ports.frame.insetBy(dx: -40, dy: -40) : self.captureRect(shelf: shelf)
                guard let rect else { NSApp.terminate(nil); return }
                let top = NSScreen.screens[0].frame.maxY - rect.maxY
                let cgRect = CGRect(x: rect.minX, y: top, width: rect.width, height: rect.height)
                Task { @MainActor in
                    do {
                        let image = try await SCScreenshotManager.captureImage(in: cgRect)
                        let rep = NSBitmapImageRep(cgImage: image)
                        try rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: out))
                    } catch {
                        FileHandle.standardError.write("capture failed: \(error)\n".data(using: .utf8)!)
                        try? "capture failed: \(error)".write(toFile: out + ".err", atomically: true, encoding: .utf8)
                    }
                    NSApp.terminate(nil)
                }
            }
        }
        if let out = value("--rect-out") {
            // After the shelf has settled, write the area worth capturing.
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { [weak self] in
                guard let self, let rect = self.captureRect(shelf: shelf) else { return }
                let top = NSScreen.screens[0].frame.maxY - rect.maxY
                let text = [rect.minX, top, rect.width, rect.height].map { String(Int($0.rounded())) }.joined(separator: ",")
                try? text.write(toFile: out, atomically: true, encoding: .utf8)
            }
        }
    }

    private var stageWindow: NSWindow?
    private var heldGlow: NotchGlow?

    /// A plain backdrop over the notch screen, menu bar included, so screenshots show only Toolbelt.
    private func showStage() {
        guard let screen = ShakeDetector.notchScreen ?? NSScreen.main else { return }
        let menuBar = max(screen.frame.maxY - screen.visibleFrame.maxY, screen.safeAreaInsets.top)
        let window = NSWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.level = .statusBar
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        window.ignoresMouseEvents = true
        window.contentView = NSHostingView(rootView: StageBackdrop(menuBarHeight: menuBar))
        window.setFrame(screen.frame, display: true)
        window.orderFrontRegardless()
        stageWindow = window
    }

    /// The hero framing (notch plus shelf) when the glow is up, else the shelf or Settings with room for the shadow.
    private func captureRect(shelf: ShelfController?) -> NSRect? {
        let margin: CGFloat = 56
        let rect: NSRect?
        if let shelf {
            let frame = shelf.panel.frame
            if heldGlow != nil, let screen = ShakeDetector.notchScreen {
                let midX = ShakeDetector.notchZone(on: screen).midX
                rect = NSRect(x: midX - 450, y: frame.minY - margin, width: 900, height: screen.frame.maxY - frame.minY + margin)
            } else {
                rect = frame.insetBy(dx: -margin, dy: -margin)
            }
        } else {
            rect = settingsWindow?.frame.insetBy(dx: -margin, dy: -margin)
        }
        // Never reach past the backdrop.
        guard let rect, let stage = stageWindow?.frame else { return rect }
        return rect.intersection(stage)
    }

    private static func snapshot(after delay: TimeInterval, _ view: NSView?, to url: URL, keepAlive: @escaping () -> Void) {
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
            keepAlive()
            guard let view, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
            view.cacheDisplay(in: view.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: url)
        }
    }
}

/// Backdrop for screenshots: a dark wallpaper-like gradient (light in light mode) under a menu bar strip.
struct StageBackdrop: View {
    let menuBarHeight: CGFloat
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let dark = scheme == .dark
        ZStack(alignment: .top) {
            LinearGradient(colors: dark ? [Color(red: 0.09, green: 0.08, blue: 0.2), Color(red: 0.13, green: 0.23, blue: 0.42)]
                                        : [Color(red: 0.92, green: 0.88, blue: 0.96), Color(red: 0.76, green: 0.84, blue: 0.94)],
                           startPoint: .top, endPoint: .bottom)
            GeometryReader { proxy in
                let size = proxy.size
                ZStack {
                    Circle().fill(dark ? Color(red: 0.47, green: 0.27, blue: 0.78) : Color(red: 1, green: 0.6, blue: 0.5))
                        .frame(width: size.width * 0.35).position(x: size.width * 0.36, y: size.height * 0.62)
                    Circle().fill(dark ? Color(red: 0.16, green: 0.55, blue: 0.86) : Color(red: 0.47, green: 0.74, blue: 1))
                        .frame(width: size.width * 0.3).position(x: size.width * 0.66, y: size.height * 0.3)
                }
                .blur(radius: 120)
                .opacity(0.7)
            }
            Rectangle().fill(dark ? Color(white: 0.05) : Color(white: 0.93)).frame(height: menuBarHeight)
        }
        .ignoresSafeArea()
    }
}
