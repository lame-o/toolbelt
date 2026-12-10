import AppKit
import Carbon

/// A key plus Carbon modifier flags, stored in UserDefaults as "keyCode:modifiers".
struct KeyCombo: Equatable {
    var keyCode: Int
    var modifiers: Int

    init(keyCode: Int, modifiers: Int) {
        self.keyCode = keyCode
        self.modifiers = modifiers
    }

    init?(string: String) {
        let parts = string.split(separator: ":").compactMap { Int($0) }
        guard parts.count == 2 else { return nil }
        self.init(keyCode: parts[0], modifiers: parts[1])
    }

    var string: String { "\(keyCode):\(modifiers)" }

    init?(event: NSEvent) {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        var mods = 0
        if flags.contains(.command) { mods |= cmdKey }
        if flags.contains(.option) { mods |= optionKey }
        if flags.contains(.control) { mods |= controlKey }
        if flags.contains(.shift) { mods |= shiftKey }
        // A shortcut needs a modifier, except the function keys.
        let functionKeys: Set<Int> = [kVK_F1, kVK_F2, kVK_F3, kVK_F4, kVK_F5, kVK_F6, kVK_F7, kVK_F8, kVK_F9, kVK_F10,
                                      kVK_F11, kVK_F12, kVK_F13, kVK_F14, kVK_F15, kVK_F16, kVK_F17, kVK_F18, kVK_F19, kVK_F20]
        let isFunctionKey = functionKeys.contains(Int(event.keyCode))
        guard mods != 0 || isFunctionKey else { return nil }
        self.init(keyCode: Int(event.keyCode), modifiers: mods)
    }

    var display: String {
        var s = ""
        if modifiers & controlKey != 0 { s += "⌃" }
        if modifiers & optionKey != 0 { s += "⌥" }
        if modifiers & shiftKey != 0 { s += "⇧" }
        if modifiers & cmdKey != 0 { s += "⌘" }
        return s + Self.keyName(keyCode)
    }

    static func keyName(_ code: Int) -> String {
        let special: [Int: String] = [
            kVK_Space: "Space", kVK_Return: "↩", kVK_Tab: "⇥", kVK_Escape: "⎋", kVK_Delete: "⌫",
            kVK_LeftArrow: "←", kVK_RightArrow: "→", kVK_UpArrow: "↑", kVK_DownArrow: "↓",
            kVK_F1: "F1", kVK_F2: "F2", kVK_F3: "F3", kVK_F4: "F4", kVK_F5: "F5", kVK_F6: "F6",
            kVK_F7: "F7", kVK_F8: "F8", kVK_F9: "F9", kVK_F10: "F10", kVK_F11: "F11", kVK_F12: "F12",
            kVK_F13: "F13", kVK_F14: "F14", kVK_F15: "F15", kVK_F16: "F16", kVK_F17: "F17", kVK_F18: "F18", kVK_F19: "F19",
        ]
        if let name = special[code] { return name }
        // Ask the current keyboard layout what the key types.
        guard let source = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue(),
              let raw = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return "?" }
        let data = Unmanaged<CFData>.fromOpaque(raw).takeUnretainedValue() as Data
        var dead: UInt32 = 0
        var chars = [UniChar](repeating: 0, count: 4)
        var length = 0
        let status = data.withUnsafeBytes { buffer -> OSStatus in
            let layout = buffer.bindMemory(to: UCKeyboardLayout.self).baseAddress!
            return UCKeyTranslate(layout, UInt16(code), UInt16(kUCKeyActionDisplay), 0, UInt32(LMGetKbdType()),
                                  OptionBits(kUCKeyTranslateNoDeadKeysBit), &dead, 4, &length, &chars)
        }
        guard status == noErr, length > 0 else { return "?" }
        return String(utf16CodeUnits: chars, count: length).uppercased()
    }
}

/// System-wide keyboard shortcuts via Carbon hot keys (no Accessibility permission needed).
/// Each shortcut has a name so it can be rebound; release handlers make press-and-hold work.
@MainActor
final class HotKeyCenter {
    static let shared = HotKeyCenter()

    private struct Entry {
        var combo: KeyCombo
        var ref: EventHotKeyRef?
        var onPress: () -> Void
        var onRelease: (() -> Void)?
    }

    private var entries: [UInt32: Entry] = [:]
    private var idsByName: [String: UInt32] = [:]
    private var nextID: UInt32 = 1
    private var installed = false

    /// Registers (or re-registers) the shortcut called `name`. Returns false if macOS refused it.
    @discardableResult
    func register(_ name: String, _ combo: KeyCombo, onPress: @escaping () -> Void, onRelease: (() -> Void)? = nil) -> Bool {
        installIfNeeded()
        unregister(name)
        let id = nextID
        nextID += 1
        var ref: EventHotKeyRef?
        let hotKeyID = EventHotKeyID(signature: OSType(0x544F_4F4C), id: id) // 'TOOL'
        let status = RegisterEventHotKey(UInt32(combo.keyCode), UInt32(combo.modifiers), hotKeyID, GetApplicationEventTarget(), 0, &ref)
        guard status == noErr, let ref else {
            NSLog("Toolbelt: couldn't register hot key \(combo.display) (\(status))")
            return false
        }
        entries[id] = Entry(combo: combo, ref: ref, onPress: onPress, onRelease: onRelease)
        idsByName[name] = id
        return true
    }

    func unregister(_ name: String) {
        guard let id = idsByName.removeValue(forKey: name), let entry = entries.removeValue(forKey: id) else { return }
        if let ref = entry.ref { UnregisterEventHotKey(ref) }
    }

    /// Lets a shortcut recorder capture keys that are currently bound.
    func suspendAll(_ suspended: Bool) {
        for (id, var entry) in entries {
            if suspended, let ref = entry.ref {
                UnregisterEventHotKey(ref)
                entry.ref = nil
            } else if !suspended, entry.ref == nil {
                var ref: EventHotKeyRef?
                let hotKeyID = EventHotKeyID(signature: OSType(0x544F_4F4C), id: id)
                RegisterEventHotKey(UInt32(entry.combo.keyCode), UInt32(entry.combo.modifiers), hotKeyID, GetApplicationEventTarget(), 0, &ref)
                entry.ref = ref
            }
            entries[id] = entry
        }
    }

    /// When each shortcut that is still held down last fired.
    private var heldSince: [UInt32: Date] = [:]

    fileprivate func fire(_ id: UInt32, pressed: Bool) {
        guard let entry = entries[id] else { return }
        guard pressed else {
            heldSince[id] = nil
            entry.onRelease?()
            return
        }
        // A held key repeats. Only the first press counts until the key comes back up, so holding a shortcut
        // can't flip a window open and shut. The time limit is there in case a release never arrives.
        let now = Date()
        if let last = heldSince[id], now.timeIntervalSince(last) < 2.5 {
            heldSince[id] = now
            return
        }
        heldSince[id] = now
        entry.onPress()
    }

    private func installIfNeeded() {
        guard !installed else { return }
        installed = true
        var specs = [
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed)),
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyReleased)),
        ]
        InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
            var hotKeyID = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                              nil, MemoryLayout<EventHotKeyID>.size, nil, &hotKeyID)
            let id = hotKeyID.id
            let pressed = GetEventKind(event) == UInt32(kEventHotKeyPressed)
            DispatchQueue.main.async { HotKeyCenter.shared.fire(id, pressed: pressed) }
            return noErr
        }, 2, &specs, nil, nil)
    }
}
