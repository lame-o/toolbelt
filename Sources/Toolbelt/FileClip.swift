import AppKit
import ApplicationServices
import Carbon

/// Grab files from Finder onto a shelf and the clipboard, then paste them anywhere as real attachments
/// (the same thing dragging them out of a shelf into Slack or Claude would do).
@MainActor
enum FileClip {
    private static let scriptQueue = DispatchQueue(label: "toolbelt.finder-selection")

    /// Takes the files selected in Finder. If Finder isn't in front, takes any files already on the clipboard.
    static func grab() {
        guard NSWorkspace.shared.frontmostApplication?.bundleIdentifier == "com.apple.finder" else {
            let urls = clipboardFiles()
            if urls.isEmpty { NSSound.beep() } else { took(urls) }
            return
        }
        // The first run waits on macOS's "control Finder" prompt, so keep it off the main thread.
        scriptQueue.async {
            let source = """
            tell application "Finder"
                set out to ""
                repeat with f in (get selection as alias list)
                    set out to out & POSIX path of f & linefeed
                end repeat
                return out
            end tell
            """
            var error: NSDictionary?
            let result = NSAppleScript(source: source)?.executeAndReturnError(&error).stringValue
            let paths = (result ?? "").split(separator: "\n").map(String.init)
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    if let error { NSLog("Toolbelt: Finder selection failed: \(error)") }
                    let urls = paths.map { URL(fileURLWithPath: $0) }
                    if urls.isEmpty { NSSound.beep() } else { took(urls) }
                }
            }
        }
    }

    private static func took(_ urls: [URL]) {
        write(urls)
        AppDelegate.shared.showOnPocketShelf(urls, moveIntoStore: false)
    }

    /// Pastes the files on the pocket shelf (or the newest open shelf) into the app in front.
    /// Selected items only, if any are selected.
    static func paste() {
        guard let shelf = AppDelegate.shared.pasteSourceShelf else {
            // No shelf open: paste whatever files are on the clipboard.
            guard !clipboardFiles().isEmpty else { NSSound.beep(); return }
            Keystroke.commandV()
            return
        }
        let targets = (shelf.selectedItems.isEmpty ? shelf.items : shelf.selectedItems).filter(\.exists)
        guard !targets.isEmpty else { NSSound.beep(); return }
        write(targets.map(\.url))
        Keystroke.commandV()
    }

    /// Writes file references the way Finder's Copy does, so apps attach the files rather than their names.
    static func write(_ urls: [URL]) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.writeObjects(urls.map { $0 as NSURL })
        // Older Cocoa and Chromium code paths still read this list of paths.
        pb.setPropertyList(urls.map(\.path), forType: NSPasteboard.PasteboardType("NSFilenamesPboardType"))
    }

    static func clipboardFiles() -> [URL] {
        let options: [NSPasteboard.ReadingOptionKey: Any] = [.urlReadingFileURLsOnly: true]
        return (NSPasteboard.general.readObjects(forClasses: [NSURL.self], options: options) as? [URL]) ?? []
    }
}

/// Sends ⌘V to the app in front. Needs Accessibility; without it, asks once and leaves the clipboard ready
/// so a manual ⌘V still works.
@MainActor
enum Keystroke {
    static func commandV(then: (() -> Void)? = nil) {
        guard AXIsProcessTrusted() else {
            let prompt = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
            _ = AXIsProcessTrustedWithOptions([prompt: true] as CFDictionary)
            return
        }
        // The shortcut's own keys (say ⌥⇧) are probably still held; wait for them so the app sees a clean ⌘V.
        waitForModifiers(deadline: Date().addingTimeInterval(0.6)) {
            let source = CGEventSource(stateID: .hidSystemState)
            let down = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_ANSI_V), keyDown: true)
            let up = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_ANSI_V), keyDown: false)
            down?.flags = .maskCommand
            up?.flags = .maskCommand
            down?.post(tap: .cghidEventTap)
            up?.post(tap: .cghidEventTap)
            then?()
        }
    }

    /// Presses a key on its own, `count` times, whatever modifiers are held.
    static func tap(_ key: Int, count: Int) {
        guard AXIsProcessTrusted(), count > 0 else { return }
        let source = CGEventSource(stateID: .hidSystemState)
        for _ in 0..<count {
            for keyDown in [true, false] {
                let event = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(key), keyDown: keyDown)
                event?.flags = []
                event?.post(tap: .cghidEventTap)
            }
        }
    }

    private static func waitForModifiers(deadline: Date, then send: @escaping () -> Void) {
        let held = NSEvent.modifierFlags.intersection([.option, .shift, .control, .command])
        if held.isEmpty || Date() > deadline {
            send()
        } else {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.03) {
                waitForModifiers(deadline: deadline, then: send)
            }
        }
    }
}
