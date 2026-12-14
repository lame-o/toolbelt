import AppKit

@MainActor
final class StatusMenuController: NSObject, NSMenuDelegate {
    private var statusItem: NSStatusItem?
    private let menu = NSMenu()

    private let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .short
        formatter.timeStyle = .short
        formatter.doesRelativeDateFormatting = true
        return formatter
    }()

    func install() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = Self.pocketIcon
        menu.delegate = self
        item.menu = menu
        statusItem = item
    }

    // A cursor and folder tucked into a pocket. AppKit tints the template for the menu bar.
    private static let pocketIcon: NSImage = {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: true) { _ in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            context.saveGState()
            defer { context.restoreGState() }
            context.setFillColor(NSColor.black.cgColor)
            context.setStrokeColor(NSColor.black.cgColor)
            context.setLineJoin(.round)
            context.setLineWidth(0.75)

            context.addLines(between: [
                CGPoint(x: 1.75, y: 1), CGPoint(x: 7.75, y: 5), CGPoint(x: 5.5, y: 5.5),
                CGPoint(x: 6.6, y: 8), CGPoint(x: 4.9, y: 7.75), CGPoint(x: 4, y: 6.1),
                CGPoint(x: 2.25, y: 7.25)
            ])
            context.closePath()
            context.addLines(between: [
                CGPoint(x: 9.25, y: 8), CGPoint(x: 10.25, y: 1.75), CGPoint(x: 12.75, y: 2.1),
                CGPoint(x: 13.5, y: 3.25), CGPoint(x: 16.5, y: 3.75), CGPoint(x: 16, y: 7.25)
            ])
            context.closePath()
            context.drawPath(using: .fillStroke)

            context.move(to: CGPoint(x: 1, y: 8.75))
            context.addQuadCurve(to: CGPoint(x: 17, y: 8.75), control: CGPoint(x: 9, y: 10.75))
            context.addArc(tangent1End: CGPoint(x: 17, y: 17), tangent2End: CGPoint(x: 9, y: 17), radius: 3.5)
            context.addArc(tangent1End: CGPoint(x: 1, y: 17), tangent2End: CGPoint(x: 1, y: 9), radius: 3.5)
            context.fillPath()

            // Cut the Option symbol out of the pocket.
            context.setBlendMode(.clear)
            context.setLineWidth(1.4)
            context.addLines(between: [
                CGPoint(x: 5, y: 11.75), CGPoint(x: 7.5, y: 11.75),
                CGPoint(x: 10, y: 15), CGPoint(x: 12.5, y: 15)
            ])
            context.move(to: CGPoint(x: 10, y: 11.75))
            context.addLine(to: CGPoint(x: 13, y: 11.75))
            context.strokePath()
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "Toolbelt"
        return image
    }()

    func menuNeedsUpdate(_ menu: NSMenu) {
        rebuild()
    }

    private func rebuild() {
        menu.removeAllItems()
        let app = AppDelegate.shared!

        func titled(_ title: String, _ shortcut: Settings.Shortcut) -> String {
            guard let combo = Settings.combo(shortcut) else { return title }
            return "\(title)   \(combo.display)"
        }
        menu.addItem(ClosureMenuItem(titled("Search", .search), symbol: "magnifyingglass") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { app.search.open() }
        })
        menu.addItem(.separator())
        menu.addItem(ClosureMenuItem(titled("New Shelf", .newShelf), symbol: "tray.and.arrow.down") { app.newShelf() })
        menu.addItem(ClosureMenuItem(titled("New Shelf from Clipboard", .clipboardShelf), symbol: "doc.on.clipboard") { app.newShelfFromClipboard() })
        menu.addItem(ClosureMenuItem(titled("Grab Files from Finder", .grabFiles), symbol: "hand.raised") { FileClip.grab() })
        menu.addItem(ClosureMenuItem(titled("Clipboard History", .clipboardHistory), symbol: "clipboard") {
            // Let the menu finish closing so the app in front is the one a paste goes to.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { app.clipboard.open() }
        })
        menu.addItem(ClosureMenuItem(titled("Search Snippets", .snippets), symbol: "text.quote") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { app.snippets.open() }
        })
        menu.addItem(ClosureMenuItem(titled("Browse Files", .files), symbol: "folder") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { app.files.open() }
        })
        menu.addItem(ClosureMenuItem(titled("Local Ports", .ports), symbol: "network") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { app.ports.open() }
        })
        menu.addItem(ClosureMenuItem("Agent Sessions", symbol: "terminal") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { app.ports.open(mode: .agents) }
        })
        menu.addItem(.separator())
        menu.addItem(ClosureMenuItem(titled("Screenshot to Clipboard", .screenshotToClipboard), symbol: "camera.viewfinder") {
            // Let the menu finish closing before the crosshair appears.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { Screenshots.capture(.area, toShelf: false) }
        })
        menu.addItem(ClosureMenuItem(titled("Screenshot to Shelf", .screenshotToShelf), symbol: "photo.badge.plus") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { Screenshots.capture(.area, toShelf: true) }
        })
        menu.addItem(ClosureMenuItem("Latest Screenshot", symbol: "clock.arrow.circlepath") { Screenshots.latestToClipboardAndShelf() })
        menu.addItem(ClosureMenuItem("Edit Pie…", symbol: "circle.grid.cross") { app.showSettings(tab: .pie) })
        menu.addItem(.separator())

        let history = ShelfStore.shared.history
        menu.addItem(NSMenuItem.sectionHeader(title: "Recent Shelves"))
        if history.isEmpty {
            let empty = NSMenuItem(title: "No shelves yet", action: nil, keyEquivalent: "")
            empty.isEnabled = false
            menu.addItem(empty)
        } else {
            for shelf in history.prefix(5) { menu.addItem(shelfMenuItem(shelf)) }
        }

        let all = NSMenuItem(title: "All Shelves", action: nil, keyEquivalent: "")
        all.image = NSImage(systemSymbolName: "square.stack", accessibilityDescription: nil)
        let allMenu = NSMenu()
        for shelf in history { allMenu.addItem(shelfMenuItem(shelf)) }
        allMenu.addItem(.separator())
        allMenu.addItem(ClosureMenuItem("Clear History…", symbol: "trash") { [weak self] in self?.confirmClearHistory() })
        all.submenu = allMenu
        all.isEnabled = !history.isEmpty
        menu.addItem(all)

        menu.addItem(.separator())
        menu.addItem(ClosureMenuItem("Settings…", symbol: "gearshape", key: ",") { app.showSettings() })
        menu.addItem(ClosureMenuItem("About Toolbelt", symbol: "info.circle") { app.showAbout() })
        menu.addItem(.separator())
        menu.addItem(ClosureMenuItem("Quit Toolbelt", symbol: "power", key: "q") { NSApp.terminate(nil) })
    }

    private func shelfMenuItem(_ shelf: Shelf) -> NSMenuItem {
        let id = shelf.id
        let item = ClosureMenuItem(shelf.menuTitle) { AppDelegate.shared.openShelf(id) }
        item.subtitle = dateFormatter.string(from: shelf.updatedAt)
        if let first = shelf.items.first, let icon = Thumbnails.shared.image(for: first.url).copy() as? NSImage {
            icon.size = NSSize(width: 28, height: 28)
            item.image = icon
        } else {
            item.image = NSImage(systemSymbolName: "tray", accessibilityDescription: nil)
        }
        return item
    }

    private func confirmClearHistory() {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "Clear all recent shelves?"
        alert.informativeText = "Shelves that are open stay. Your original files aren't touched, but text, images and zips saved by Toolbelt are deleted."
        alert.addButton(withTitle: "Clear History")
        alert.addButton(withTitle: "Cancel")
        if alert.runModal() == .alertFirstButtonReturn {
            ShelfStore.shared.clearHistory(keeping: AppDelegate.shared.openShelfIDs)
        }
    }
}
